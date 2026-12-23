// M0 probe: Drift QueryInterceptor on a background executor.
// Questions:
//  1. Which interceptor hooks fire for select/insert/update/delete/custom/batch/txn?
//  2. Does the interceptor run on the calling isolate when using createInBackground?
//  3. Do zone values set by the caller survive into the interceptor (trace context)?
//  4. Are errors, results and rollback semantics preserved?
//  5. What does a nested transaction look like to the interceptor?
// Synthetic data only.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

final _traceKey = Object();

class ProbeDb extends GeneratedDatabase {
  ProbeDb(super.executor);
  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];
  @override
  int get schemaVersion => 1;
}

class Rec {
  Rec(this.hook, this.us, this.isolate, this.trace, this.outcome, {this.rows});
  final String hook;
  final int us;
  final String isolate;
  final Object? trace;
  final String outcome;
  final int? rows;
  @override
  String toString() =>
      '${hook.padRight(10)} ${us.toString().padLeft(7)}us iso=$isolate trace=$trace $outcome'
      '${rows == null ? '' : ' rows=$rows'}';
}

class ProbeInterceptor extends QueryInterceptor {
  final records = <Rec>[];

  Future<T> _run<T>(
    String hook,
    Future<T> Function() op, {
    int? Function(T)? rows,
  }) async {
    final trace = Zone.current[_traceKey];
    final iso = Isolate.current.debugName ?? '?';
    final sw = Stopwatch()..start();
    try {
      final r = await op();
      records.add(
        Rec(
          hook,
          sw.elapsedMicroseconds,
          iso,
          trace,
          'ok',
          rows: rows?.call(r),
        ),
      );
      return r;
    } catch (e) {
      records.add(
        Rec(hook, sw.elapsedMicroseconds, iso, trace, 'error:${e.runtimeType}'),
      );
      rethrow;
    }
  }

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    records.add(
      Rec(
        'begin',
        0,
        Isolate.current.debugName ?? '?',
        Zone.current[_traceKey],
        'ok',
      ),
    );
    return super.beginTransaction(parent);
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) =>
      _run('commit', () => inner.send());
  @override
  Future<void> rollbackTransaction(TransactionExecutor inner) =>
      _run('rollback', () => inner.rollback());
  @override
  Future<void> runBatched(QueryExecutor e, BatchedStatements s) =>
      _run('batch', () => e.runBatched(s));
  @override
  Future<int> runInsert(QueryExecutor e, String s, List<Object?> a) =>
      _run('insert', () => e.runInsert(s, a));
  @override
  Future<int> runUpdate(QueryExecutor e, String s, List<Object?> a) =>
      _run('update', () => e.runUpdate(s, a), rows: (r) => r);
  @override
  Future<int> runDelete(QueryExecutor e, String s, List<Object?> a) =>
      _run('delete', () => e.runDelete(s, a), rows: (r) => r);
  @override
  Future<void> runCustom(QueryExecutor e, String s, List<Object?> a) =>
      _run('custom', () => e.runCustom(s, a));
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor e,
    String s,
    List<Object?> a,
  ) => _run('select', () => e.runSelect(s, a), rows: (r) => r.length);
}

Future<void> main() async {
  final interceptor = ProbeInterceptor();
  final db = ProbeDb(
    NativeDatabase.createInBackground(_memoryFile()).interceptWith(interceptor),
  );

  await runZoned(zoneValues: {_traceKey: 'feed.load'}, () async {
    await db.customStatement(
      'CREATE TABLE issue(id INTEGER PRIMARY KEY, team INTEGER NOT NULL, '
      'closed INTEGER NOT NULL, updated INTEGER NOT NULL, title TEXT NOT NULL)',
    );
    await db.transaction(() async {
      for (var i = 1; i <= 200; i++) {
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
      // Nested transaction (savepoint).
      await db.transaction(() async {
        await db.customUpdate(
          'UPDATE issue SET closed = 1 WHERE team = ?',
          variables: [Variable(3)],
        );
      });
    });
    final rows = await db
        .customSelect(
          'SELECT id, title FROM issue WHERE team = ? AND closed = 0 '
          'ORDER BY updated DESC, id DESC LIMIT 50',
          variables: [Variable(2)],
        )
        .get();
    print('select returned ${rows.length} rows');

    await db.batch((b) {
      b.customStatement('UPDATE issue SET updated = updated + 1 WHERE id = ?', [
        1,
      ]);
      b.customStatement('UPDATE issue SET updated = updated + 1 WHERE id = ?', [
        2,
      ]);
    });

    await db.customUpdate(
      'DELETE FROM issue WHERE id > ?',
      variables: [Variable(190)],
      updateKind: UpdateKind.delete,
    );
  });

  // Error preservation + rollback.
  Object? caught;
  final before =
      (await db.customSelect('SELECT count(*) c FROM issue').getSingle())
          .read<int>('c');
  try {
    await runZoned(zoneValues: {_traceKey: 'failing.write'}, () async {
      await db.transaction(() async {
        await db.customInsert(
          'INSERT INTO issue VALUES (9999, 1, 0, 1, ?)',
          variables: [Variable('x')],
        );
        await db.customStatement('INSERT INTO nope VALUES (1)');
      });
    });
  } catch (e) {
    caught = e;
  }
  final after =
      (await db.customSelect('SELECT count(*) c FROM issue').getSingle())
          .read<int>('c');
  print(
    'error type preserved: ${caught.runtimeType}; '
    'rolled back: ${before == after} ($before -> $after)',
  );

  // EXPLAIN QUERY PLAN through the same executor (app-owned plan probe).
  final plan = await db
      .customSelect(
        'EXPLAIN QUERY PLAN SELECT id FROM issue WHERE team = 2 '
        'AND closed = 0 ORDER BY updated DESC, id DESC LIMIT 50',
      )
      .get();
  print('plan columns: ${plan.first.data.keys.toList()}');
  for (final r in plan) {
    print(
      '  plan: id=${r.data['id']} parent=${r.data['parent']} ${r.data['detail']}',
    );
  }

  await db.close();
  print('\ncalling isolate: ${Isolate.current.debugName}');
  print('--- interceptor records (${interceptor.records.length}) ---');
  final counts = <String, int>{};
  for (final r in interceptor.records) {
    counts[r.hook] = (counts[r.hook] ?? 0) + 1;
  }
  print('counts by hook: $counts');
  for (final r in interceptor.records.where((r) => r.hook != 'insert')) {
    print(r);
  }
  final isolates = interceptor.records.map((r) => r.isolate).toSet();
  final traced = interceptor.records.where((r) => r.trace != null).length;
  print('isolates seen in interceptor: $isolates');
  print(
    'records with zone trace context: $traced/${interceptor.records.length}',
  );
}

// A background isolate needs a file, not an in-memory database.
File _memoryFile() => File(
  '${Directory.systemTemp.createTempSync('tracelens_probe').path}/probe.db',
);
