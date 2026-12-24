/// Benchmark workloads on synthetic issue data, for Drift and sqflite, with
/// three variants: no adapter, adapter with capture off, and local capture.
library;

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart' as s3;
import 'package:sqflite_common/sqlite_api.dart' as sq;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sqflite/tracelens_sqflite.dart';

import 'harness.dart';

/// How the database is instrumented.
enum Variant {
  /// No tracelens code at all.
  baseline,

  /// Adapter and spans installed, lens disabled (`TraceLens.off()`).
  off,

  /// Adapter and spans installed, local capture on (default limits).
  local,
}

/// A workload: name, calls per run, and the statements it runs.
enum Workload {
  /// Issue feed: first page, 50 label lookups, grouped labels, 48 keyset
  /// pages, inside four spans. 100 calls.
  feed(100),

  /// 500 primary-key lookups (short calls). 500 calls.
  point(500),

  /// One transaction with 200 inserts and a delete. 201 calls + txn.
  writes(201);

  const Workload(this.calls);
  final int calls;
}

/// Creates a lens for [variant]. Local capture uses the default limits and
/// no VM service registration (the live panel is measured separately).
TraceLens? lensFor(Variant variant) => switch (variant) {
  Variant.baseline => null,
  Variant.off => TraceLens.off(),
  // localForTesting lets AOT (non-product) runs capture, like Flutter profile
  // builds; a product build would refuse to capture.
  // ignore: invalid_use_of_visible_for_testing_member
  Variant.local => TraceLens.localForTesting(
    config: const LocalConfig(exposeVmService: false),
    productBuild: false,
  ),
};

const _issueCount = 12000;
const _firstPage =
    'SELECT id, updated, title FROM issue WHERE team = 2 AND closed = 0 '
    'ORDER BY updated DESC, id DESC LIMIT 50';
const _nextPage =
    'SELECT id, updated, title FROM issue WHERE team = 2 AND closed = 0 '
    'AND (updated, id) < (?, ?) ORDER BY updated DESC, id DESC LIMIT 50';
const _labels = 'SELECT name FROM issue_label WHERE issue_id = ?';
const _schema = [
  'CREATE TABLE issue(id INTEGER PRIMARY KEY, team INTEGER NOT NULL, '
      'closed INTEGER NOT NULL, updated INTEGER NOT NULL, title TEXT NOT NULL)',
  'CREATE TABLE issue_label(issue_id INTEGER NOT NULL, name TEXT NOT NULL)',
  'CREATE TABLE scratch(id INTEGER PRIMARY KEY, v TEXT NOT NULL)',
  'CREATE INDEX issue_feed ON issue(team, closed, updated DESC, id DESC)',
  'CREATE INDEX label_issue ON issue_label(issue_id)',
];

/// Minimal abstraction over the two drivers, so workloads are identical.
abstract class _Db {
  Future<List<Map<String, Object?>>> select(String sql, [List<Object?> a]);
  Future<void> execute(String sql, [List<Object?> a]);
  Future<T> transaction<T>(Future<T> Function(_Db tx) body);
  Future<void> close();
}

final class _DriftDb extends _Db {
  _DriftDb(this.db, [this.dir]);
  final BenchDb db;
  final Directory? dir;
  @override
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> a = const [],
  ]) async => [
    for (final r
        in await db
            .customSelect(sql, variables: [for (final v in a) Variable(v)])
            .get())
      r.data,
  ];
  @override
  Future<void> execute(String sql, [List<Object?> a = const []]) =>
      db.customStatement(sql, a);
  @override
  Future<T> transaction<T>(Future<T> Function(_Db tx) body) =>
      db.transaction(() => body(this));
  @override
  Future<void> close() async {
    await db.close();
    dir?.deleteSync(recursive: true);
  }
}

final class _SqfliteDb extends _Db {
  _SqfliteDb(this.db, [this.dir]);
  final sq.DatabaseExecutor db;
  final Directory? dir;
  @override
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> a = const [],
  ]) => db.rawQuery(sql, a);
  @override
  Future<void> execute(String sql, [List<Object?> a = const []]) =>
      db.execute(sql, a);
  @override
  Future<T> transaction<T>(Future<T> Function(_Db tx) body) =>
      (db as sq.Database).transaction((txn) => body(_SqfliteDb(txn)));
  @override
  Future<void> close() async {
    await (db as sq.Database).close();
    dir?.deleteSync(recursive: true);
  }
}

/// Database without generated tables (custom SQL only).
class BenchDb extends GeneratedDatabase {
  BenchDb(super.executor);
  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];
  @override
  int get schemaVersion => 1;
}

Future<void> _seed(_Db db) async {
  for (final s in _schema) {
    await db.execute(s);
  }
  await db.transaction((tx) async {
    for (var i = 1; i <= _issueCount; i++) {
      await tx.execute('INSERT INTO issue VALUES (?, ?, ?, ?, ?)', [
        i, i % 4, i % 5 == 0 ? 1 : 0, i ~/ 10, 'Item $i', //
      ]);
      await tx.execute('INSERT INTO issue_label VALUES (?, ?)', [
        i,
        'l${i % 7}',
      ]);
      await tx.execute('INSERT INTO issue_label VALUES (?, ?)', [
        i,
        'l${i % 3}',
      ]);
    }
  });
}

Future<T> _span<T>(TraceLens? lens, String name, Future<T> Function() f) =>
    lens == null ? f() : lens.trace(name, f);

Future<void> _feed(_Db db, TraceLens? lens) async {
  final first = await _span(
    lens,
    'feed.first_page',
    () => db.select(_firstPage),
  );
  await _span(lens, 'feed.labels', () async {
    for (final r in first) {
      await db.select(_labels, [r['id']]);
    }
  });
  await _span(lens, 'feed.grouped', () {
    final ids = [for (final r in first) r['id']];
    return db.select(
      'SELECT issue_id, name FROM issue_label WHERE issue_id IN '
      '(${List.filled(ids.length, '?').join(', ')})',
      ids,
    );
  });
  await _span(lens, 'feed.pages', () async {
    var page = first;
    for (var i = 0; i < 48 && page.isNotEmpty; i++) {
      final last = page.last;
      page = await db.select(_nextPage, [last['updated'], last['id']]);
    }
  });
}

Future<void> _point(_Db db, TraceLens? lens) => _span(lens, 'point', () async {
  for (var i = 0; i < 500; i++) {
    await db.select('SELECT title FROM issue WHERE id = ?', [
      1 + (i * 23) % _issueCount,
    ]);
  }
});

Future<void> _writes(_Db db, TraceLens? lens) =>
    _span(lens, 'writes', () async {
      await db.transaction((tx) async {
        for (var i = 1; i <= 200; i++) {
          await tx.execute('INSERT INTO scratch VALUES (?, ?)', [i, 'v$i']);
        }
        await tx.execute('DELETE FROM scratch');
      });
    });

final class _WorkloadRunner implements Runner {
  _WorkloadRunner(this.db, this.lens, this.workload);
  final _Db db;
  final TraceLens? lens;
  final Workload workload;

  @override
  Future<void> run() => switch (workload) {
    Workload.feed => _feed(db, lens),
    Workload.point => _point(db, lens),
    Workload.writes => _writes(db, lens),
  };

  @override
  Future<void> close() async {
    await db.close();
    lens?.dispose();
  }
}

/// Supported drivers.
enum Driver {
  /// Drift, in-memory database on the calling isolate (shortest calls).
  drift,

  /// sqflite FFI without an isolate, on a temporary file.
  sqflite,

  /// Drift with `NativeDatabase.createInBackground` (the usual Flutter setup).
  driftIsolate,

  /// sqflite FFI with its worker isolate (closest to a platform channel).
  sqfliteIsolate,
}

/// Seeds a database file directly with sqlite3 (fast, never measured).
Directory _seedFile() {
  final dir = Directory.systemTemp.createTempSync('tracelens_bench');
  final db = s3.sqlite3.open('${dir.path}/bench.db');
  for (final s in _schema) {
    db.execute(s);
  }
  db.execute('BEGIN');
  final issue = db.prepare('INSERT INTO issue VALUES (?, ?, ?, ?, ?)');
  final label = db.prepare('INSERT INTO issue_label VALUES (?, ?)');
  for (var i = 1; i <= _issueCount; i++) {
    issue.execute([i, i % 4, i % 5 == 0 ? 1 : 0, i ~/ 10, 'Item $i']);
    label.execute([i, 'l${i % 7}']);
    label.execute([i, 'l${i % 3}']);
  }
  db.execute('COMMIT');
  issue.close();
  label.close();
  db.close();
  return dir;
}

/// Opens a seeded in-memory database for [driver] instrumented as [variant].
/// The lens is cleared after seeding, so seeding is never counted.
Future<Runner> openRunner(Driver driver, Variant variant, Workload w) async {
  ffi.sqfliteFfiInit();
  final lens = lensFor(variant);
  final _Db db;
  var seeded = false;
  switch (driver) {
    case Driver.driftIsolate:
      final dir = _seedFile();
      seeded = true;
      final raw = NativeDatabase.createInBackground(
        File('${dir.path}/bench.db'),
      );
      db = _DriftDb(
        BenchDb(
          lens == null
              ? raw
              : raw.interceptWith(TraceLensDriftInterceptor(lens)),
        ),
        dir,
      );
    case Driver.sqfliteIsolate:
      final dir = _seedFile();
      seeded = true;
      final plain = await ffi.databaseFactoryFfi.openDatabase(
        '${dir.path}/bench.db',
      );
      db = _SqfliteDb(
        lens == null ? plain : TraceLensSqflite.wrapDatabase(plain, lens),
        dir,
      );
    case Driver.drift:
      final raw = NativeDatabase.memory();
      db = _DriftDb(
        BenchDb(
          lens == null
              ? raw
              : raw.interceptWith(TraceLensDriftInterceptor(lens)),
        ),
      );
    case Driver.sqflite:
      // One temporary file per runner: sqflite shares ":memory:" between
      // connections opened through the same factory.
      final dir = Directory.systemTemp.createTempSync('tracelens_bench');
      final plain = await ffi.databaseFactoryFfiNoIsolate.openDatabase(
        '${dir.path}/bench.db',
      );
      db = _SqfliteDb(
        lens == null ? plain : TraceLensSqflite.wrapDatabase(plain, lens),
        dir,
      );
  }
  if (!seeded) await _seed(db);
  lens?.clear();
  return _WorkloadRunner(db, lens, w);
}
