import 'dart:async';

import 'package:tracelens/tracelens.dart';

import 'sanitizer.dart';

/// Event kind for one database statement.
const String dbCallKind = 'db.call';

/// Event kind for a transaction, from begin to commit or rollback.
const String dbTransactionKind = 'db.transaction';

/// Event kind for a batch of statements executed together.
const String dbBatchKind = 'db.batch';

/// Event kind for a cursor, from open to close.
const String dbCursorKind = 'db.cursor';

/// Event kind for opening a database (including migrations it runs).
const String dbOpenKind = 'db.open';

/// Dictionary that holds sanitized SQL shapes.
const String sqlShapeDictionary = 'sql.shape';

/// Zone key marking that an adapter for a given lens is already recording the
/// current database operation (e.g. Drift running on top of sqflite).
final Object _adapterZoneKey = Object();

/// Open adapter-owned transactions per lens, keyed by `database` then
/// `adapter`. Used to skip transaction-control statements (BEGIN/COMMIT...)
/// that an outer adapter sends to an inner one outside its zone.
final Expando<Map<String, Map<String, int>>> _openTransactions = Expando();

/// Records database events for one connection. Used by driver adapters.
///
/// SQL is sanitized immediately and only the shape ID is kept. Bind values,
/// rows and error messages are never passed to the lens.
/// Runs [op] so that tracelens adapters on [lens] do not record it (they see
/// it as nested). Package-internal: used by the plan probe.
Future<T> runUnrecorded<T>(TraceLens lens, Future<T> Function() op) =>
    runZoned(op, zoneValues: {_adapterZoneKey: lens});

/// Whether the current zone is inside an operation an adapter on [lens] is
/// recording (for example a transaction callback). Package-internal.
bool insideRecordedOperation(TraceLens lens) =>
    Zone.current[_adapterZoneKey] == lens;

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

  /// Whether another adapter for the same lens is already recording the
  /// current operation. Nested adapters delegate without recording, so a
  /// statement is never counted twice.
  bool get isNested => Zone.current[_adapterZoneKey] == lens;

  Map<String, int> get _open =>
      (_openTransactions[lens] ??= {})[database] ??= {};

  /// Whether a different adapter on the same lens and database alias has a
  /// transaction open (e.g. Drift over sqflite).
  bool get _outerTransactionOpen =>
      _open.entries.any((e) => e.key != adapter && e.value > 0);

  /// Runs [op] marked as recorded by this lens (see [isNested]).
  Future<T> _owned<T>(Future<T> Function() op) =>
      runZoned(op, zoneValues: {_adapterZoneKey: lens});

  /// Starts a statement. Returns null when disabled or nested.
  ///
  /// Prefer [call], which also marks the operation so nested adapters skip it.
  ///
  /// Set [derived] when [sql] was rebuilt from a structured call (e.g. sqflite
  /// `insert(table, values)`) rather than being the driver's exact statement.
  SpanToken? beginCall(
    String sql, {
    SpanToken? parent,
    int? argCount,
    bool derived = false,
    String kind = dbCallKind,
  }) {
    if (!lens.isEnabled || isNested) return null;
    final shape = _sanitizer.sanitize(sql);
    // The outer adapter already records this transaction.
    if (shape.operation == SqlOperation.transaction && _outerTransactionOpen) {
      return null;
    }
    final id = shape.text == null
        ? null
        : lens.intern(sqlShapeDictionary, shape.text!, prefix: 'q');
    return lens.begin(
      kind,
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
        if (derived) 'derived': true,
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

  /// Runs [op] (e.g. a cursor read) marked as owned by this lens, without
  /// recording a statement, so nested adapters do not record it either.
  Future<T> runOwned<T>(Future<T> Function() op) =>
      lens.isEnabled && !isNested ? _owned(op) : op();

  /// Times [op] as one statement and returns its result unchanged.
  Future<T> call<T>(
    String sql,
    Future<T> Function() op, {
    SpanToken? parent,
    int? argCount,
    bool derived = false,
    int? Function(T result)? returnedRows,
    int? Function(T result)? affectedRows,
  }) async {
    if (!lens.isEnabled || isNested) return op();
    final token = beginCall(
      sql,
      parent: parent,
      argCount: argCount,
      derived: derived,
    );
    try {
      final result = await _owned(op);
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
  SpanToken? beginTransaction({
    SpanToken? parent,
    bool nested = false,
    Map<String, Object?>? attrs,
  }) {
    if (!lens.isEnabled || isNested) return null;
    _open[adapter] = (_open[adapter] ?? 0) + 1;
    return lens.begin(
      dbTransactionKind,
      group: nested ? 'nested' : 'top',
      parent: parent,
      attrs: {
        'adapter': adapter,
        'database': database,
        'nested': nested,
        ...?attrs,
      },
    );
  }

  /// Finishes a transaction span. A rollback is recorded with
  /// `committed: false`; it is only an error when [error] is given.
  void endTransaction(
    SpanToken? token, {
    required bool committed,
    Object? error,
  }) {
    if (token == null) return;
    final open = _open;
    final n = (open[adapter] ?? 1) - 1;
    if (n <= 0) {
      open.remove(adapter);
    } else {
      open[adapter] = n;
    }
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
    Map<String, Object?>? attrs,
  }) async {
    if (!lens.isEnabled || isNested) return op();
    final token = lens.begin(
      dbBatchKind,
      group: 'batch',
      parent: parent,
      attrs: {
        'adapter': adapter,
        'database': database,
        'statements': statementCount,
        ...?attrs,
      },
    );
    try {
      final result = await _owned(op);
      lens.end(token);
      return result;
    } catch (e) {
      lens.end(token, outcome: Outcome.error, error: e);
      rethrow;
    }
  }

  /// Starts a cursor span for [sql]. End it with [endCursor] when the cursor
  /// is closed. Cursor lifetime and time spent waiting in fetches are
  /// recorded separately.
  SpanToken? beginCursor(
    String sql, {
    SpanToken? parent,
    int? argCount,
    bool derived = false,
  }) => beginCall(
    sql,
    parent: parent,
    argCount: argCount,
    derived: derived,
    kind: dbCursorKind,
  );

  /// Finishes a cursor span.
  void endCursor(
    SpanToken? token, {
    required int consumedRows,
    required int fetchUs,
    required int fetches,
    Object? error,
  }) {
    lens.end(
      token,
      outcome: error == null ? Outcome.ok : Outcome.error,
      error: error,
      attrs: {
        'consumedRows': consumedRows,
        'fetchUs': fetchUs,
        'fetches': fetches,
      },
    );
  }

  /// Times opening a database, including any migration callbacks it runs.
  Future<T> open<T>(
    Future<T> Function() op, {
    Map<String, Object?>? attrs,
  }) async {
    if (!lens.isEnabled || isNested) return op();
    final token = lens.begin(
      dbOpenKind,
      group: 'open',
      attrs: {'adapter': adapter, 'database': database, ...?attrs},
    );
    try {
      final result = await _owned(op);
      lens.end(token);
      return result;
    } catch (e) {
      lens.end(token, outcome: Outcome.error, error: e);
      rethrow;
    }
  }
}
