// Privacy canaries: marker values placed everywhere user data could appear
// must never reach a shape, an event, a summary or an export.
// A failure here blocks a release (docs/privacy.md).
import 'dart:convert';

import 'package:test/test.dart';
import 'package:tracelens/src/vm_bridge.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

const canary = 'CANARYzq7';

void main() {
  final statements = <String, String>{
    'string literal': "SELECT * FROM t WHERE name = '$canary'",
    'escaped string': "SELECT * FROM t WHERE name = 'O''$canary'",
    'number literal': 'SELECT * FROM t WHERE id = 987654321987',
    'blob literal': "SELECT * FROM t WHERE b = X'CAFE${canary.length}0'",
    'line comment': 'SELECT a FROM t -- $canary\n',
    'block comment': 'SELECT a /* $canary */ FROM t',
    'double-quoted literal': 'SELECT * FROM t WHERE name = "$canary"',
    'double-quoted LIKE': 'SELECT * FROM t WHERE name LIKE "$canary"',
    'double-quoted in IN list':
        'SELECT * FROM t WHERE name IN ("$canary", "b")',
    'double-quoted VALUES': 'INSERT INTO t VALUES ("$canary")',
    'quoted with spaces': 'SELECT "$canary has spaces" FROM t',
    'unicode literal': "SELECT * FROM t WHERE name = 'é$canary漢'",
    'unicode identifier': 'SELECT $canaryé FROM t',
    'path in literal': "ATTACH '/data/user/0/app/$canary.db' AS x",
    'named param': 'SELECT * FROM t WHERE a = :$canary',
    'unterminated': "SELECT * FROM t WHERE a = '$canary",
  };

  group('sanitizer never emits canaries', () {
    final s = SqlSanitizer();
    statements.forEach((label, sql) {
      test(label, () {
        final r = s.sanitize(sql);
        expect(r.text ?? '', isNot(contains(canary)));
        expect(r.text ?? '', isNot(contains('987654321987')));
      });
    });
  });

  test(
    'recorder, export, summary and VM responses contain no canaries',
    () async {
      final lens = TraceLens.localForTesting(productBuild: false);
      addTearDown(lens.dispose);
      final rec = SqlRecorder(lens, adapter: 'test', database: 'main');

      await lens.trace('canary.run', () async {
        for (final sql in statements.values) {
          await rec.call(
            sql,
            () async => [
              {'name': canary},
            ],
            argCount: 1,
            returnedRows: (r) => r.length,
          );
        }
        // Error text and bind-like values must not leak either.
        try {
          await rec.call<void>(
            'INSERT INTO t VALUES (?)',
            () async => throw StateError('constraint failed: $canary'),
          );
        } on StateError {
          // expected
        }
      });
      // Unsafe developer labels are replaced.
      lens.end(lens.begin('db.call', name: 'user-$canary@example.com'));
      // Unsafe database alias (a path) is replaced.
      final pathRec = SqlRecorder(
        lens,
        adapter: 'test',
        database: '/data/$canary.db',
      );
      await pathRec.call('SELECT 1', () async => 1);

      final outputs = [
        jsonEncode(lens.snapshot().toJson()),
        jsonEncode(SessionSummary.of(lens.snapshot()).toJson()),
        jsonEncode(VmBridge.read(lens, afterSeq: 0)),
        jsonEncode(VmBridge.summary(lens)),
        jsonEncode(VmBridge.hello()),
      ];
      for (final out in outputs) {
        expect(out, isNot(contains(canary)));
        expect(out, isNot(contains('987654321987')));
        expect(out, isNot(contains('/data/')));
      }
    },
  );
}
