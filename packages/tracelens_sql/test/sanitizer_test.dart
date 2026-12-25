import 'package:test/test.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

void main() {
  final s = SqlSanitizer();
  String? shape(String sql) => s.sanitize(sql).text;

  group('shapes', () {
    test('replaces literals and parameters, keeps structure', () {
      expect(
        shape(
          "select id, title from issue where team = 2 and title = 'x' "
          'order by updated desc limit 50',
        ),
        'SELECT id, title FROM issue WHERE team = ? AND title = ? '
        'ORDER BY updated DESC LIMIT ?',
      );
      expect(
        shape(r'SELECT * FROM t WHERE a = ?1 AND b = :b AND c = @c AND d = $d'),
        'SELECT * FROM t WHERE a = ? AND b = ? AND c = ? AND d = ?',
      );
    });

    test('numbers of every form', () {
      expect(
        shape('SELECT 1, 1.5, .5, 1e10, 2E-3, 0x1F, 1_000 FROM t'),
        'SELECT ?, ?, ?, ?, ?, ?, ? FROM t',
      );
    });

    test('blobs and escaped strings', () {
      expect(
        shape("INSERT INTO t VALUES (X'DEADBEEF', 'it''s')"),
        'INSERT INTO t VALUES (?+)',
      );
    });

    test('coalesces whitespace and comments', () {
      expect(
        shape('SELECT  a\n\t-- comment\n FROM /* x */ t'),
        'SELECT a FROM t',
      );
    });

    test('coalesces list arity and repeated VALUES rows', () {
      expect(
        shape('SELECT * FROM t WHERE id IN (1, 2, 3)'),
        shape('SELECT * FROM t WHERE id IN (?)'),
      );
      expect(
        shape('INSERT INTO t (a, b) VALUES (?, ?), (?, ?), (?, ?)'),
        'INSERT INTO t(a, b) VALUES (?+)',
      );
    });

    test('keeps different projections, joins and predicates apart', () {
      final a = shape('SELECT a FROM t WHERE x = 1');
      expect(a, isNot(shape('SELECT b FROM t WHERE x = 1')));
      expect(a, isNot(shape('SELECT a FROM t WHERE y = 1')));
      expect(
        a,
        isNot(shape('SELECT a FROM t JOIN u ON u.id = t.u WHERE x = 1')),
      );
    });

    test('keeps Drift-style quoted identifiers', () {
      expect(
        shape(
          'SELECT "issue"."id", "title" FROM "issue" WHERE "issue"."team" = ?',
        ),
        'SELECT "issue"."id", "title" FROM "issue" WHERE "issue"."team" = ?',
      );
      expect(shape('SELECT `a`, [b] FROM t'), 'SELECT "a", "b" FROM t');
    });
  });

  group('operations', () {
    final cases = {
      'SELECT 1': SqlOperation.select,
      'insert into t values (1)': SqlOperation.insert,
      'REPLACE INTO t VALUES (1)': SqlOperation.insert,
      'UPDATE t SET a = 1': SqlOperation.update,
      'DELETE FROM t': SqlOperation.delete,
      'CREATE TABLE t (a INTEGER)': SqlOperation.schema,
      'BEGIN': SqlOperation.transaction,
      'SAVEPOINT s1': SqlOperation.transaction,
      'PRAGMA user_version': SqlOperation.pragma,
      'EXPLAIN QUERY PLAN SELECT 1': SqlOperation.explain,
      'WITH x AS (SELECT 1) DELETE FROM t WHERE a IN x': SqlOperation.delete,
      'WITH x AS (SELECT 1) SELECT * FROM x': SqlOperation.select,
      'VACUUM': SqlOperation.maintenance,
    };
    cases.forEach((sql, op) {
      test(sql, () => expect(s.sanitize(sql).operation, op));
    });
  });

  group('opaque when unsure', () {
    test('unterminated string keeps only the operation', () {
      final r = s.sanitize("SELECT * FROM t WHERE a = 'unterminated");
      expect(r.isOpaque, isTrue);
      expect(r.opaqueReason, 'unterminated-string');
      expect(r.operation, SqlOperation.select);
    });

    test('non-ASCII outside literals is opaque', () {
      expect(s.sanitize('SELECT naïve FROM t').isOpaque, isTrue);
    });

    test('input over the length limit is not parsed', () {
      final r = SqlSanitizer(maxInputLength: 10).sanitize('UPDATE t SET a = 1');
      expect(r.opaqueReason, 'too-long');
      expect(r.operation, SqlOperation.update);
    });

    test('too many tokens', () {
      final r = SqlSanitizer(maxTokens: 3).sanitize('SELECT a, b FROM t');
      expect(r.opaqueReason, 'too-many-tokens');
    });

    test('long shapes are truncated', () {
      final cols = List.generate(200, (i) => 'column_$i').join(', ');
      final r = SqlSanitizer(
        maxShapeLength: 100,
      ).sanitize('SELECT $cols FROM t');
      expect(r.truncated, isTrue);
      expect(r.text!.length, lessThanOrEqualTo(102));
    });

    test('multiple statements are flagged', () {
      expect(s.sanitize('SELECT 1; SELECT 2').multiStatement, isTrue);
      expect(s.sanitize('SELECT 1;').multiStatement, isFalse);
    });
  });

  group('allowlist', () {
    test('only allowlisted quoted identifiers are kept', () {
      final strict = SqlSanitizer(identifierAllowlist: {'issue', 'ID'});
      expect(
        strict.sanitize('SELECT "id", "secret" FROM "issue"').text,
        'SELECT "id", ? FROM "issue"',
      );
    });
  });

  test('only SQL identical to its own shape is remembered', () {
    final s = SqlSanitizer();
    const clean = 'SELECT title FROM issue WHERE id = ?';
    final inputs = [
      clean,
      clean, // second call is served from memory, same result
      "SELECT title FROM issue WHERE name = 'CANARY-cache'",
      'SELECT title FROM issue WHERE id = 4242',
      'SELECT title FROM issue WHERE id IN (?, ?, ?)',
      'select title from issue where id = ?',
      'SELECT title  FROM issue WHERE id = ?',
      'SELECT title FROM issue -- CANARY-comment\nWHERE id = ?',
    ];
    final shapes = [for (final q in inputs) s.sanitize(q).text];
    expect(shapes[0], clean);
    expect(shapes[1], clean);
    expect(s.cachedShapeTexts, [clean]);
    for (final key in s.cachedShapeTexts) {
      expect(s.sanitize(key).text, key);
      expect(key, isNot(contains('CANARY')));
      expect(key, isNot(contains('4242')));
    }
    // Results are the same with and without memory.
    final fresh = [for (final q in inputs) SqlSanitizer().sanitize(q).text];
    expect(shapes, fresh);
  });
}
