// Drift on top of sqflite (the `drift_sqflite` setup) with both adapters
// installed on the same lens must record each statement once.
import 'package:drift/backends.dart';
import 'package:drift/drift.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as sq;
import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sql/tracelens_sql.dart';
import 'package:tracelens_sqflite/tracelens_sqflite.dart';

/// Minimal delegate over a sqflite database, shaped like drift_sqflite's.
final class _SqfliteDelegate extends DatabaseDelegate {
  _SqfliteDelegate(this.db);

  final sq.Database db;

  @override
  TransactionDelegate get transactionDelegate => const NoTransactionDelegate();

  @override
  DbVersionDelegate get versionDelegate => const NoVersionDelegate();

  @override
  bool get isOpen => true;

  @override
  Future<void> open(QueryExecutorUser user) async {}

  @override
  Future<QueryResult> runSelect(String statement, List<Object?> args) async =>
      QueryResult.fromRows(await db.rawQuery(statement, args));

  @override
  Future<int> runInsert(String statement, List<Object?> args) =>
      db.rawInsert(statement, args);

  @override
  Future<int> runUpdate(String statement, List<Object?> args) =>
      db.rawUpdate(statement, args);

  @override
  Future<void> runCustom(String statement, List<Object?> args) =>
      db.execute(statement, args);
}

class _Db extends GeneratedDatabase {
  _Db(super.executor);
  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];
  @override
  int get schemaVersion => 1;
}

void main() {
  sq.sqfliteFfiInit();

  test('statements are recorded once, by the outer (Drift) adapter', () async {
    final lens = TraceLens.localForTesting(
      config: const LocalConfig(exposeVmService: false),
      productBuild: false,
    );
    final sqflite = await TraceLensSqflite.wrapFactory(
      sq.databaseFactoryFfiNoIsolate,
      lens,
    ).openDatabase(sq.inMemoryDatabasePath);
    final db = _Db(
      DelegatedDatabase(
        _SqfliteDelegate(sqflite),
      ).interceptWith(TraceLensDriftInterceptor(lens)),
    );
    await db.customStatement('CREATE TABLE t (id INTEGER PRIMARY KEY)');
    await db.transaction(() async {
      await db.customInsert(
        'INSERT INTO t (id) VALUES (?)',
        variables: [Variable(1)],
      );
    });
    final rows = await db.customSelect('SELECT id FROM t').get();
    expect(rows.single.read<int>('id'), 1);
    await db.close();

    final events = lens
        .snapshot()
        .events
        .where((e) => e.kind != dbOpenKind)
        .toList();
    final calls = events.where((e) => e.kind == dbCallKind).toList();
    expect(
      calls.every((e) => e.attrs['adapter'] == 'drift'),
      isTrue,
      reason: calls.map((e) => '${e.attrs['adapter']} ${e.group}').join('\n'),
    );
    final adapters = events.map((e) => e.attrs['adapter']).toSet();
    expect(adapters, {'drift'});
    expect(events.where((e) => e.kind == dbTransactionKind), hasLength(1));
  });
}
