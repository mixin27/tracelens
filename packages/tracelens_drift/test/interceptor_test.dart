import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

const canary = 'CANARYzq7';

/// Minimal database without generated tables.
class TestDb extends GeneratedDatabase {
  TestDb(super.executor);
  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];
  @override
  int get schemaVersion => 1;
}

TraceLens _lens() => TraceLens.localForTesting(
  config: const LocalConfig(exposeVmService: false),
  productBuild: false,
);

/// The same workload, run against any executor. Returns observable results.
Future<Map<String, Object?>> workload(TestDb db) async {
  await db.customStatement(
    'CREATE TABLE issue(id INTEGER PRIMARY KEY, team INTEGER NOT NULL, '
    'closed INTEGER NOT NULL, updated INTEGER NOT NULL, title TEXT NOT NULL)',
  );
  await db.transaction(() async {
    for (var i = 1; i <= 120; i++) {
      await db.customInsert(
        'INSERT INTO issue VALUES (?, ?, ?, ?, ?)',
        variables: [
          Variable(i),
          Variable(i % 4),
          Variable(i % 5 == 0 ? 1 : 0),
          Variable(i ~/ 10),
          Variable('Item $i'),
        ],
      );
    }
    await db.transaction(() async {
      await db.customUpdate(
        'UPDATE issue SET closed = 1 WHERE team = ?',
        variables: [Variable(3)],
      );
    });
  });
  final page = await db
      .customSelect(
        'SELECT id, title FROM issue WHERE team = ? AND closed = 0 '
        'ORDER BY updated DESC, id DESC LIMIT 10',
        variables: [Variable(2)],
      )
      .get();
  await db.batch((b) {
    for (var i = 1; i <= 3; i++) {
      b.customStatement('UPDATE issue SET updated = updated + 1 WHERE id = ?', [
        i,
      ]);
    }
  });
  Object? error;
  try {
    await db.transaction(() async {
      await db.customInsert("INSERT INTO issue VALUES (9999, 1, 0, 1, 'x')");
      await db.customStatement('SELECT * FROM missing_table');
    });
  } catch (e) {
    error = e;
  }
  final count = await db
      .customSelect('SELECT count(*) AS c FROM issue')
      .getSingle();
  return {
    'pageIds': [for (final r in page) r.read<int>('id')],
    'count': count.read<int>('c'),
    'errorType': error.runtimeType.toString(),
  };
}

void main() {
  test(
    'parity: results, errors and rollback match the plain executor',
    () async {
      final plain = TestDb(NativeDatabase.memory());
      final expected = await workload(plain);
      await plain.close();

      final lens = _lens();
      final traced = TestDb(
        NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
      );
      final actual = await workload(traced);
      await traced.close();

      expect(actual, expected);
      expect(actual['count'], 120); // failing transaction rolled back
    },
  );

  test('records calls, transactions, batches and links them', () async {
    final lens = _lens();
    final db = TestDb(
      NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
    );
    await lens.trace('import.run', () => workload(db));
    await db.close();

    final snap = lens.snapshot();
    final events = snap.events;
    final root = events.firstWhere((e) => e.name == 'import.run');
    final txs = events.where((e) => e.kind == dbTransactionKind).toList();
    // Outer, nested, the batch's own transaction, and the failing one.
    expect(txs.length, greaterThanOrEqualTo(3));
    final nested = txs.firstWhere((e) => e.attrs['nested'] == true);
    final outer = events.firstWhere((e) => e.span == nested.parent);
    expect(outer.kind, dbTransactionKind);
    expect(outer.parent, root.span);

    // Inserts inside the outer transaction are its children.
    final inserts = events.where(
      (e) => e.kind == dbCallKind && e.attrs['operation'] == 'insert',
    );
    expect(inserts.where((e) => e.parent == outer.span), hasLength(120));

    final update = events.firstWhere(
      (e) => e.kind == dbCallKind && e.parent == nested.span,
    );
    expect(update.attrs['affectedRows'], 30);

    final select = events.firstWhere(
      (e) => e.attrs['operation'] == 'select' && e.attrs['returnedRows'] == 10,
    );
    expect(select.parent, root.span);
    expect(
      snap.dictionaries[sqlShapeDictionary]![select.group],
      'SELECT id, title FROM issue WHERE team = ? AND closed = ? '
      'ORDER BY updated DESC, id DESC LIMIT ?',
    );

    final batch = events.firstWhere((e) => e.kind == dbBatchKind);
    expect(batch.attrs['statements'], 3);

    final failed = events.firstWhere(
      (e) => e.kind == dbCallKind && e.outcome == Outcome.error,
    );
    expect(failed.errorType, isNotEmpty);
    final rolledBack = txs.firstWhere((e) => e.attrs['committed'] == false);
    expect(rolledBack.outcome, Outcome.ok);

    // Parameterized and literal inserts normalize to one shape.
    expect(inserts.map((e) => e.group).toSet(), hasLength(1));
  });

  test('background executor: caller-side timing keeps trace context', () async {
    final dir = Directory.systemTemp.createTempSync('tracelens_drift');
    addTearDown(() => dir.deleteSync(recursive: true));
    final lens = _lens();
    final db = TestDb(
      NativeDatabase.createInBackground(
        File('${dir.path}/bg.db'),
      ).interceptWith(TraceLensDriftInterceptor(lens, database: 'bg')),
    );
    await lens.trace('bg.run', () async {
      await db.customStatement('CREATE TABLE t(a INTEGER)');
      await db.customInsert(
        'INSERT INTO t VALUES (?)',
        variables: [Variable(1)],
      );
      await db.customSelect('SELECT a FROM t').get();
    });
    await db.close();
    final events = lens.snapshot().events;
    final root = events.firstWhere((e) => e.name == 'bg.run');
    final calls = events.where((e) => e.kind == dbCallKind).toList();
    expect(calls, hasLength(3));
    for (final c in calls) {
      expect(c.parent, root.span);
      expect(c.attrs['database'], 'bg');
    }
  });

  test(
    'no canary from SQL text or error messages reaches the export',
    () async {
      final lens = _lens();
      final db = TestDb(
        NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
      );
      await workload(db);
      await db.customSelect("SELECT '$canary' AS v").get();
      // An error whose message is the canary (raised by a trigger).
      await db.customStatement('CREATE TABLE guarded(a INTEGER)');
      await db.customStatement(
        'CREATE TRIGGER guard BEFORE INSERT ON guarded '
        "BEGIN SELECT RAISE(ABORT, '$canary'); END",
      );
      Object? error;
      try {
        await db.customInsert('INSERT INTO guarded VALUES (1)');
      } catch (e) {
        error = e;
      }
      expect(error.toString(), contains(canary)); // the app still sees it
      await db.close();
      final out = jsonEncode(lens.snapshot().toJson());
      expect(out, isNot(contains(canary)));
      expect(out, isNot(contains('Item ')));
    },
  );

  test('disabled lens records nothing and changes nothing', () async {
    final lens = TraceLens.localForTesting(productBuild: true);
    final db = TestDb(
      NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
    );
    final result = await workload(db);
    await db.close();
    expect(result['count'], 120);
    expect(lens.snapshot().events, isEmpty);
  });

  test('plan probe captures a plan without recording the EXPLAIN', () async {
    final lens = _lens();
    final db = TestDb(
      NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
    );
    await db.customStatement(
      'CREATE TABLE issue(id INTEGER PRIMARY KEY, team INTEGER NOT NULL, '
      'updated INTEGER NOT NULL)',
    );
    const sql = 'SELECT id FROM issue WHERE team = ? ORDER BY updated';
    final probe = PlanProbe(lens, explain: driftExplain(db))
      ..register('issues.by_team', sql);
    await db.customSelect(sql, variables: [Variable(canary)]).get();
    final calls = lens.snapshot().events.where((e) => e.kind == dbCallKind);
    expect(
      await probe.capture('issues.by_team', [canary]),
      PlanCaptureStatus.captured,
    );
    await db.close();

    final snap = lens.snapshot();
    expect(
      snap.events.where((e) => e.kind == dbCallKind),
      hasLength(calls.length),
    );
    final plan = plansIn(snap.dictionaries)[calls.last.attrs['shape']]!;
    expect(plan.fullyParsed, isTrue);
    expect(plan.fullScans.single.table, 'issue');
    expect(plan.tempBTrees, hasLength(1));
    expect(jsonEncode(snap.toJson()), isNot(contains(canary)));
  });
}
