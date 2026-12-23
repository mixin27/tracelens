import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_sql/tracelens_sql.dart';
import 'package:tracelens_sqflite/tracelens_sqflite.dart';

TraceLens _lens() => TraceLens.localForTesting(
  config: const LocalConfig(exposeVmService: false),
  productBuild: false,
);

/// One scenario run against a database, returning everything observable to
/// the app (results and error types) so traced and untraced runs can be
/// compared.
Future<List<Object?>> _scenario(Database db) async {
  final out = <Object?>[];
  Future<void> capture(Future<Object?> Function() f) async {
    try {
      out.add(await f());
    } catch (e) {
      out.add('error:${e.runtimeType}');
    }
  }

  await db.execute(
    'CREATE TABLE issue (id INTEGER PRIMARY KEY, title TEXT NOT NULL, '
    'state TEXT NOT NULL)',
  );
  await capture(() => db.getVersion());
  await capture(() => db.setVersion(3).then((_) => db.getVersion()));
  await capture(
    () => db.insert('issue', {'id': 1, 'title': 'a', 'state': 'open'}),
  );
  await capture(
    () => db.rawInsert(
      'INSERT INTO issue (id, title, state) VALUES (?, ?, ?)',
      [2, 'b', 'closed'],
    ),
  );
  // Constraint error: same type with and without the adapter.
  await capture(
    () => db.insert('issue', {'id': 1, 'title': 'dup', 'state': 'open'}),
  );
  await capture(
    () => db.query('issue', where: 'state = ?', whereArgs: ['open']),
  );
  await capture(
    () => db.update(
      'issue',
      {'state': 'closed'},
      where: 'id = ?',
      whereArgs: [1],
    ),
  );
  await capture(() => db.rawQuery('SELECT count(*) AS n FROM issue'));
  // Committed transaction.
  await capture(
    () => db.transaction((txn) async {
      await txn.insert('issue', {'id': 3, 'title': 'c', 'state': 'open'});
      return txn.rawQuery('SELECT id FROM issue ORDER BY id');
    }),
  );
  // Rolled-back transaction: the row must not survive.
  await capture(
    () => db.transaction((txn) async {
      await txn.insert('issue', {'id': 4, 'title': 'd', 'state': 'open'});
      throw StateError('abort');
    }),
  );
  await capture(() => db.rawQuery('SELECT id FROM issue ORDER BY id'));
  // Batch with continueOnError keeps partial results.
  await capture(() async {
    final b = db.batch()
      ..insert('issue', {'id': 5, 'title': 'e', 'state': 'open'})
      ..insert('issue', {'id': 5, 'title': 'dup', 'state': 'open'})
      ..rawQuery('SELECT count(*) AS n FROM issue');
    final r = await b.commit(continueOnError: true);
    return r.map((e) => e is Exception ? 'exception' : e).toList();
  });
  // Failing batch without continueOnError rolls back entirely.
  await capture(() async {
    final b = db.batch()
      ..insert('issue', {'id': 6, 'title': 'f', 'state': 'open'})
      ..insert('issue', {'id': 6, 'title': 'dup', 'state': 'open'});
    return b.commit();
  });
  await capture(() async {
    final b = db.batch()
      ..insert('issue', {'id': 7, 'title': 'g', 'state': 'x'});
    return b.commit(noResult: true);
  });
  // Cursor read in full.
  await capture(() async {
    final c = await db.rawQueryCursor('SELECT id FROM issue ORDER BY id', null);
    final ids = <Object?>[];
    while (await c.moveNext()) {
      ids.add(c.current['id']);
    }
    await c.close();
    return ids;
  });
  await capture(() => db.delete('issue', where: 'id > ?', whereArgs: [2]));
  await capture(() => db.rawQuery('SELECT * FROM missing_table'));
  return out;
}

void main() {
  sqfliteFfiInit();
  final factory = databaseFactoryFfiNoIsolate;

  test('parity: traced and untraced runs observe identical results', () async {
    final plain = await factory.openDatabase(inMemoryDatabasePath);
    final expected = await _scenario(plain);
    await plain.close();

    final lens = _lens();
    final traced = await TraceLensSqflite.wrapFactory(
      factory,
      lens,
    ).openDatabase(inMemoryDatabasePath);
    final actual = await _scenario(traced);
    await traced.close();

    expect(jsonEncode(actual), jsonEncode(expected));
    final kinds = lens.snapshot().events.map((e) => e.kind).toSet();
    expect(
      kinds,
      containsAll([
        dbOpenKind,
        dbCallKind,
        dbTransactionKind,
        dbBatchKind,
        dbCursorKind,
      ]),
    );
  });

  test(
    'statements inside a transaction are linked to it; rollback recorded',
    () async {
      final lens = _lens();
      final db = TraceLensSqflite.wrapDatabase(
        await factory.openDatabase(inMemoryDatabasePath),
        lens,
      );
      await db.execute('CREATE TABLE t (id INTEGER PRIMARY KEY)');
      await db.transaction((txn) async {
        expect(txn.database, same(db));
        await txn.insert('t', {'id': 1});
        await txn.rawQuery('SELECT * FROM t');
      });
      await expectLater(
        db.transaction<void>((txn) async {
          await txn.insert('t', {'id': 2});
          throw StateError('abort');
        }),
        throwsStateError,
      );
      final events = lens.snapshot().events;
      final txns = events.where((e) => e.kind == dbTransactionKind).toList();
      expect(txns.map((e) => e.attrs['committed']), [true, false]);
      expect(txns.last.errorType, 'StateError');
      final inFirst = events.where((e) => e.parent == txns.first.span);
      expect(inFirst, hasLength(2));
      final insert = inFirst.first;
      expect(insert.attrs['derived'], isTrue);
      expect(insert.attrs['argCount'], 1);
      await db.close();
    },
  );

  test('batch records count, mode and options', () async {
    final lens = _lens();
    final db = TraceLensSqflite.wrapDatabase(
      await factory.openDatabase(inMemoryDatabasePath),
      lens,
    );
    await db.execute('CREATE TABLE t (id INTEGER PRIMARY KEY)');
    final b = db.batch();
    for (var i = 0; i < 25; i++) {
      b.insert('t', {'id': i});
    }
    await b.commit(noResult: true, continueOnError: true);
    await db.transaction((txn) async {
      final tb = txn.batch()..insert('t', {'id': 100});
      await tb.apply();
    });
    final batches = lens
        .snapshot()
        .events
        .where((e) => e.kind == dbBatchKind)
        .toList();
    expect(batches.first.attrs['statements'], 25);
    expect(batches.first.attrs['mode'], 'commit');
    expect(batches.first.attrs['noResult'], isTrue);
    expect(batches.first.attrs['continueOnError'], isTrue);
    expect(batches.last.attrs['mode'], 'apply');
    final txn = lens.snapshot().events.firstWhere(
      (e) => e.kind == dbTransactionKind,
    );
    expect(batches.last.parent, txn.span);
    await db.close();
  });

  group('cursor', () {
    late TraceLens lens;
    late Database db;
    setUp(() async {
      lens = _lens();
      db = TraceLensSqflite.wrapDatabase(
        await factory.openDatabase(inMemoryDatabasePath),
        lens,
      );
      await db.execute('CREATE TABLE t (id INTEGER PRIMARY KEY)');
      final b = db.batch();
      for (var i = 0; i < 50; i++) {
        b.insert('t', {'id': i});
      }
      await b.commit(noResult: true);
      lens.clear();
    });
    tearDown(() => db.close());

    test('early exit records consumed rows and fetch time', () async {
      final c = await db.queryCursor('t', orderBy: 'id', bufferSize: 10);
      for (var i = 0; i < 12; i++) {
        expect(await c.moveNext(), isTrue);
      }
      await c.close();
      final e = lens.snapshot().events.single;
      expect(e.kind, dbCursorKind);
      expect(e.outcome, Outcome.ok);
      expect(e.attrs['consumedRows'], 12);
      expect(e.attrs['fetches'], 12);
      expect(e.attrs['fetchUs'], isA<int>());
      expect(e.attrs['derived'], isTrue);
    });

    test('full read counts rows and the final false fetch', () async {
      final c = await db.rawQueryCursor('SELECT id FROM t', null);
      while (await c.moveNext()) {}
      await c.close();
      final e = lens.snapshot().events.single;
      expect(e.attrs['consumedRows'], 50);
      expect(e.attrs['fetches'], 51);
    });

    test('failing open is recorded as error and rethrown unchanged', () async {
      await expectLater(
        db.rawQueryCursor('SELECT * FROM missing_table', null),
        throwsA(isA<DatabaseException>()),
      );
      final e = lens.snapshot().events.single;
      expect(e.kind, dbCursorKind);
      expect(e.outcome, Outcome.error);
    });

    test('closing twice records the cursor once', () async {
      final c = await db.rawQueryCursor('SELECT id FROM t', null);
      await c.close();
      await c.close();
      expect(lens.snapshot().events, hasLength(1));
    });
  });

  test(
    'privacy canary: no literal, value, path or error text is stored',
    () async {
      const canary = 'CANARY_7f3a9c';
      final lens = _lens();
      final db = await TraceLensSqflite.wrapFactory(
        factory,
        lens,
      ).openDatabase(inMemoryDatabasePath);
      await db.execute('CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)');
      await db.insert('t', {'id': 1, 'v': canary});
      await db.rawInsert("INSERT INTO t (id, v) VALUES (2, '$canary')");
      await db.query('t', where: "v = '$canary'");
      await db.query('t', where: 'v = ?', whereArgs: [canary]);
      await db.update('t', {'v': canary}, where: 'id = ?', whereArgs: [1]);
      await db.rawQuery('SELECT * FROM t WHERE v = ?', [canary]);
      final b = db.batch()..rawInsert("INSERT INTO t (v) VALUES ('$canary')");
      await b.commit();
      final c = await db.rawQueryCursor(
        "SELECT v FROM t WHERE v = '$canary'",
        null,
      );
      while (await c.moveNext()) {}
      await c.close();
      try {
        await db.execute("SELECT RAISE(ABORT, '$canary')");
      } on DatabaseException catch (_) {}
      await db.close();

      final dump = jsonEncode(lens.snapshot().toJson());
      expect(dump, isNot(contains(canary)));
      expect(dump, isNot(contains(':memory:')));
    },
  );

  test('wrapping twice with the same lens returns the same wrapper', () async {
    final lens = _lens();
    final f1 = TraceLensSqflite.wrapFactory(factory, lens);
    expect(identical(TraceLensSqflite.wrapFactory(f1, lens), f1), isTrue);
    final db = await f1.openDatabase(inMemoryDatabasePath);
    expect(identical(TraceLensSqflite.wrapDatabase(db, lens), db), isTrue);
    await db.rawQuery('SELECT 1');
    expect(
      lens.snapshot().events.where((e) => e.kind == dbCallKind),
      hasLength(1),
    );
    await db.close();
  });

  test('disabled lens records nothing and behaves the same', () async {
    final lens = TraceLens.off();
    final db = await TraceLensSqflite.wrapFactory(
      factory,
      lens,
    ).openDatabase(inMemoryDatabasePath);
    await db.execute('CREATE TABLE t (id INTEGER PRIMARY KEY)');
    await db.insert('t', {'id': 1});
    expect(await db.query('t'), [
      {'id': 1},
    ]);
    expect(lens.snapshot().events, isEmpty);
    await db.close();
  });

  test('migration callbacks run inside the db.open span', () async {
    final lens = _lens();
    final db = await TraceLensSqflite.wrapFactory(factory, lens).openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, v) => db.execute('CREATE TABLE t (id INTEGER)'),
      ),
    );
    final open = lens.snapshot().events.firstWhere((e) => e.kind == dbOpenKind);
    expect(open.attrs['version'], 2);
    expect(open.outcome, Outcome.ok);
    expect(await db.getVersion(), 2);
    await db.close();
  });

  test('plan probe captures a plan on the traced database', () async {
    final lens = _lens();
    final db = TraceLensSqflite.wrapDatabase(
      await factory.openDatabase(inMemoryDatabasePath),
      lens,
    );
    await db.execute(
      'CREATE TABLE issue_label(issue_id INTEGER NOT NULL, name TEXT NOT NULL)',
    );
    const sql = 'SELECT name FROM issue_label WHERE issue_id = ?';
    final probe = PlanProbe(lens, explain: sqfliteExplain(db))
      ..register('labels.by_issue', sql);
    await db.rawQuery(sql, [7]);
    final before = lens.snapshot().events.length;
    expect(
      await probe.capture('labels.by_issue', [7]),
      PlanCaptureStatus.captured,
    );
    await db.close();
    final snap = lens.snapshot();
    // Only the close event was added; the EXPLAIN was not recorded.
    expect(
      snap.events.skip(before).where((e) => e.kind == dbCallKind),
      isEmpty,
    );
    final shape = snap.events
        .lastWhere((e) => e.kind == dbCallKind)
        .attrs['shape'];
    expect(
      plansIn(snap.dictionaries)[shape]!.fullScans.single.table,
      'issue_label',
    );
  });
}
