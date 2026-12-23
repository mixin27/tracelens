import 'package:drift/drift.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

/// Records Drift statements, transactions and batches in a [TraceLens].
///
/// ```dart
/// final lens = TraceLens.local();
/// final db = AppDatabase(
///   NativeDatabase.createInBackground(file)
///       .interceptWith(TraceLensDriftInterceptor(lens, database: 'main')),
/// );
/// ```
///
/// Timing boundary: the interceptor runs on the **calling** isolate, so with a
/// background executor each duration includes isolate transport as well as
/// SQLite work and row materialization.
///
/// Results, errors and transaction behavior are passed through unchanged.
/// When the lens is disabled every call delegates directly.
class TraceLensDriftInterceptor extends QueryInterceptor {
  /// Creates an interceptor. [database] is a fixed alias such as `main`,
  /// never a file path.
  TraceLensDriftInterceptor(
    TraceLens lens, {
    String database = 'main',
    SqlSanitizer? sanitizer,
  }) : _rec = SqlRecorder(
         lens,
         adapter: 'drift',
         database: database,
         sanitizer: sanitizer,
       );

  final SqlRecorder _rec;

  // Transaction spans, keyed by the raw transaction executor that Drift
  // passes back to every hook running inside that transaction.
  final Expando<SpanToken> _transactions = Expando('tracelens.transaction');

  SpanToken? _parentFor(QueryExecutor executor) => _transactions[executor];

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    final inner = super.beginTransaction(parent);
    if (_rec.isEnabled) {
      final outer = _parentFor(parent);
      final token = _rec.beginTransaction(parent: outer, nested: outer != null);
      if (token != null) _transactions[inner] = token;
    }
    return inner;
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) =>
      _finishTransaction(inner, committed: true, op: () => inner.send());

  @override
  Future<void> rollbackTransaction(TransactionExecutor inner) =>
      _finishTransaction(inner, committed: false, op: () => inner.rollback());

  Future<void> _finishTransaction(
    TransactionExecutor inner, {
    required bool committed,
    required Future<void> Function() op,
  }) async {
    final token = _transactions[inner];
    if (token == null) return op();
    _transactions[inner] = null;
    try {
      await op();
      _rec.endTransaction(token, committed: committed);
    } catch (e) {
      _rec.endTransaction(token, committed: false, error: e);
      rethrow;
    }
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    if (!_rec.isEnabled) return super.runBatched(executor, statements);
    return _rec.batch(
      statements.arguments.length,
      () => super.runBatched(executor, statements),
      parent: _parentFor(executor),
    );
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (!_rec.isEnabled) return super.runCustom(executor, statement, args);
    return _rec.call(
      statement,
      () => super.runCustom(executor, statement, args),
      parent: _parentFor(executor),
      argCount: args.length,
    );
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (!_rec.isEnabled) return super.runInsert(executor, statement, args);
    // The result is a row ID, not an affected-row count, so it is not recorded.
    return _rec.call(
      statement,
      () => super.runInsert(executor, statement, args),
      parent: _parentFor(executor),
      argCount: args.length,
    );
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (!_rec.isEnabled) return super.runUpdate(executor, statement, args);
    return _rec.call(
      statement,
      () => super.runUpdate(executor, statement, args),
      parent: _parentFor(executor),
      argCount: args.length,
      affectedRows: (n) => n,
    );
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (!_rec.isEnabled) return super.runDelete(executor, statement, args);
    return _rec.call(
      statement,
      () => super.runDelete(executor, statement, args),
      parent: _parentFor(executor),
      argCount: args.length,
      affectedRows: (n) => n,
    );
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (!_rec.isEnabled) return super.runSelect(executor, statement, args);
    return _rec.call(
      statement,
      () => super.runSelect(executor, statement, args),
      parent: _parentFor(executor),
      argCount: args.length,
      returnedRows: (rows) => rows.length,
    );
  }
}
