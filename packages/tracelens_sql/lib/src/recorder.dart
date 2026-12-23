import 'package:tracelens/tracelens.dart';

import 'sanitizer.dart';

/// Event kind for one database statement.
const String dbCallKind = 'db.call';

/// Event kind for a transaction, from begin to commit or rollback.
const String dbTransactionKind = 'db.transaction';

/// Event kind for a batch of statements executed together.
const String dbBatchKind = 'db.batch';

/// Dictionary that holds sanitized SQL shapes.
const String sqlShapeDictionary = 'sql.shape';

/// Records database events for one connection. Used by driver adapters.
///
/// SQL is sanitized immediately and only the shape ID is kept. Bind values,
/// rows and error messages are never passed to the lens.
final class SqlRecorder {
  /// Creates a recorder. [adapter] and [database] must be code constants such
  /// as `drift` and `main` (never a file path).
  SqlRecorder(
    this.lens, {
    required String adapter,
    required String database,
    SqlSanitizer? sanitizer,
  }) : adapter = isSafeLabel(adapter) ? adapter : invalidLabel,
       database = isSafeLabel(database) ? database : invalidLabel,
       _sanitizer = sanitizer ?? SqlSanitizer();

  /// The lens that receives events.
  final TraceLens lens;

  /// Adapter label, e.g. `drift`.
  final String adapter;

  /// Database alias, e.g. `main`.
  final String database;

  final SqlSanitizer _sanitizer;

  /// Whether anything is recorded. Adapters should skip work when false.
  bool get isEnabled => lens.isEnabled;

  /// Starts a statement. Returns null when disabled.
  SpanToken? beginCall(String sql, {SpanToken? parent, int? argCount}) {
    if (!lens.isEnabled) return null;
    final shape = _sanitizer.sanitize(sql);
    final id = shape.text == null
        ? null
        : lens.intern(sqlShapeDictionary, shape.text!, prefix: 'q');
    return lens.begin(
      dbCallKind,
      group: id ?? 'op:${shape.operation.name}',
      parent: parent,
      attrs: {
        'adapter': adapter,
        'database': database,
        'operation': shape.operation.name,
        'shape': ?id,
        if (shape.isOpaque) 'opaque': shape.opaqueReason ?? 'unknown',
        if (shape.truncated) 'shapeTruncated': true,
        if (shape.multiStatement) 'multiStatement': true,
        'normalizer': normalizerVersion,
        'argCount': ?argCount,
      },
    );
  }

  /// Finishes a statement.
  ///
  /// [returnedRows] is the materialized result length; [affectedRows] the
  /// update/delete count. Leave them null when unknown. Insert row IDs are not
  /// affected counts.
  void endCall(
    SpanToken? token, {
    Object? error,
    int? returnedRows,
    int? affectedRows,
  }) {
    lens.end(
      token,
      outcome: error == null ? Outcome.ok : Outcome.error,
      error: error,
      attrs: {'returnedRows': ?returnedRows, 'affectedRows': ?affectedRows},
    );
  }

  /// Times [op] as one statement and returns its result unchanged.
  Future<T> call<T>(
    String sql,
    Future<T> Function() op, {
    SpanToken? parent,
    int? argCount,
    int? Function(T result)? returnedRows,
    int? Function(T result)? affectedRows,
  }) async {
    if (!lens.isEnabled) return op();
    final token = beginCall(sql, parent: parent, argCount: argCount);
    try {
      final result = await op();
      endCall(
        token,
        returnedRows: returnedRows?.call(result),
        affectedRows: affectedRows?.call(result),
      );
      return result;
    } catch (e) {
      endCall(token, error: e);
      rethrow;
    }
  }

  /// Starts a transaction span. [nested] marks a savepoint inside another
  /// transaction.
  SpanToken? beginTransaction({SpanToken? parent, bool nested = false}) {
    if (!lens.isEnabled) return null;
    return lens.begin(
      dbTransactionKind,
      group: nested ? 'nested' : 'top',
      parent: parent,
      attrs: {'adapter': adapter, 'database': database, 'nested': nested},
    );
  }

  /// Finishes a transaction span. A rollback is recorded with
  /// `committed: false`; it is only an error when [error] is given.
  void endTransaction(
    SpanToken? token, {
    required bool committed,
    Object? error,
  }) {
    lens.end(
      token,
      outcome: error == null ? Outcome.ok : Outcome.error,
      error: error,
      attrs: {'committed': committed},
    );
  }

  /// Times [op] as a batch of [statementCount] statements. Individual
  /// statement times are not invented by dividing the total.
  Future<T> batch<T>(
    int statementCount,
    Future<T> Function() op, {
    SpanToken? parent,
  }) async {
    if (!lens.isEnabled) return op();
    final token = lens.begin(
      dbBatchKind,
      group: 'batch',
      parent: parent,
      attrs: {
        'adapter': adapter,
        'database': database,
        'statements': statementCount,
      },
    );
    try {
      final result = await op();
      lens.end(token);
      return result;
    } catch (e) {
      lens.end(token, outcome: Outcome.error, error: e);
      rethrow;
    }
  }
}
