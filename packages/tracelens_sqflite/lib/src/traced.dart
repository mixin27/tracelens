import 'dart:typed_data';

// The public `getVersion()`/`setVersion()` extensions in sqflite_common cast
// the receiver to `SqfliteDatabaseExecutor`. The decorators implement it and
// forward to the wrapped executor so those calls keep working.
// ignore: implementation_imports
import 'package:sqflite_common/src/database.dart'
    show SqfliteDatabase, SqfliteDatabaseExecutor;
// ignore: implementation_imports
import 'package:sqflite_common/src/transaction.dart' show SqfliteTransaction;
import 'package:sqflite_common/sqlite_api.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

import 'derived_sql.dart';

/// Entry points for the sqflite adapter.
abstract final class TraceLensSqflite {
  /// Wraps [factory] so every database it opens is recorded in [lens].
  ///
  /// The host keeps choosing the real factory (mobile `sqflite` or
  /// `sqflite_common_ffi`). [database] is a fixed alias such as `main`, never
  /// a path. Opening time (including migration callbacks) is recorded as one
  /// `db.open` span; callbacks receive the unwrapped database, so
  /// `OpenDatabaseOptions` are passed through unchanged.
  static DatabaseFactory wrapFactory(
    DatabaseFactory factory,
    TraceLens lens, {
    String database = 'main',
    SqlSanitizer? sanitizer,
  }) {
    if (factory is _TracedFactory && factory._rec.lens == lens) return factory;
    return _TracedFactory(
      factory,
      SqlRecorder(
        lens,
        adapter: 'sqflite',
        database: database,
        sanitizer: sanitizer,
      ),
    );
  }

  /// Wraps an already open [db]. Wrapping twice with the same lens returns
  /// the existing wrapper.
  static Database wrapDatabase(
    Database db,
    TraceLens lens, {
    String database = 'main',
    SqlSanitizer? sanitizer,
  }) {
    if (db is _TracedDatabase && db._rec.lens == lens) return db;
    return _TracedDatabase(
      db,
      SqlRecorder(
        lens,
        adapter: 'sqflite',
        database: database,
        sanitizer: sanitizer,
      ),
    );
  }
}

final class _TracedFactory implements DatabaseFactory {
  _TracedFactory(this._inner, this._rec);
  final DatabaseFactory _inner;
  final SqlRecorder _rec;

  @override
  Future<Database> openDatabase(
    String path, {
    OpenDatabaseOptions? options,
  }) async {
    final db = await _rec.open(
      () => _inner.openDatabase(path, options: options),
      attrs: {
        if (options?.version != null) 'version': options!.version,
        if (options?.readOnly == true) 'readOnly': true,
      },
    );
    return db is _TracedDatabase ? db : _TracedDatabase(db, _rec);
  }

  @override
  Future<bool> databaseExists(String path) => _inner.databaseExists(path);

  @override
  Future<void> deleteDatabase(String path) => _inner.deleteDatabase(path);

  @override
  Future<String> getDatabasesPath() => _inner.getDatabasesPath();

  @override
  Future<void> setDatabasesPath(String path) => _inner.setDatabasesPath(path);

  @override
  Future<Uint8List> readDatabaseBytes(String path) =>
      _inner.readDatabaseBytes(path);

  @override
  Future<void> writeDatabaseBytes(String path, Uint8List bytes) =>
      _inner.writeDatabaseBytes(path, bytes);
}

/// Shared statement recording for databases and transactions.
abstract base class _TracedExecutor
    implements DatabaseExecutor, SqfliteDatabaseExecutor {
  _TracedExecutor(this._rec);

  final SqlRecorder _rec;

  DatabaseExecutor get _inner;

  /// Parent for statements: the transaction span inside a transaction.
  SpanToken? get _parent;

  @override
  SqfliteDatabase get db => (_inner as SqfliteDatabaseExecutor).db;

  @override
  SqfliteTransaction? get txn => (_inner as SqfliteDatabaseExecutor).txn;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) => _rec.call(
    sql,
    () => _inner.execute(sql, arguments),
    parent: _parent,
    argCount: arguments?.length,
  );

  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) => _rec.call(
    sql,
    () => _inner.rawInsert(sql, arguments),
    parent: _parent,
    argCount: arguments?.length,
  );

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    if (!_rec.isEnabled) {
      return _inner.insert(
        table,
        values,
        nullColumnHack: nullColumnHack,
        conflictAlgorithm: conflictAlgorithm,
      );
    }
    return _rec.call(
      deriveInsert(
        table,
        values,
        nullColumnHack: nullColumnHack,
        conflictAlgorithm: conflictAlgorithm,
      ),
      () => _inner.insert(
        table,
        values,
        nullColumnHack: nullColumnHack,
        conflictAlgorithm: conflictAlgorithm,
      ),
      parent: _parent,
      argCount: values.length,
      derived: true,
    );
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) {
    Future<List<Map<String, Object?>>> run() => _inner.query(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
    if (!_rec.isEnabled) return run();
    return _rec.call(
      deriveQuery(
        table,
        distinct: distinct,
        columns: columns,
        where: where,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset,
      ),
      run,
      parent: _parent,
      argCount: whereArgs?.length,
      derived: true,
      returnedRows: (rows) => rows.length,
    );
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) => _rec.call(
    sql,
    () => _inner.rawQuery(sql, arguments),
    parent: _parent,
    argCount: arguments?.length,
    returnedRows: (rows) => rows.length,
  );

  @override
  Future<QueryCursor> rawQueryCursor(
    String sql,
    List<Object?>? arguments, {
    int? bufferSize,
  }) => _openCursor(
    sql,
    () => _inner.rawQueryCursor(sql, arguments, bufferSize: bufferSize),
    argCount: arguments?.length,
    derived: false,
  );

  @override
  Future<QueryCursor> queryCursor(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
    int? bufferSize,
  }) {
    Future<QueryCursor> open() => _inner.queryCursor(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
      bufferSize: bufferSize,
    );
    if (!_rec.isEnabled) return open();
    return _openCursor(
      deriveQuery(
        table,
        distinct: distinct,
        columns: columns,
        where: where,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset,
      ),
      open,
      argCount: whereArgs?.length,
      derived: true,
    );
  }

  Future<QueryCursor> _openCursor(
    String sql,
    Future<QueryCursor> Function() open, {
    required int? argCount,
    required bool derived,
  }) async {
    if (!_rec.isEnabled || _rec.isNested) return open();
    final token = _rec.beginCursor(
      sql,
      parent: _parent,
      argCount: argCount,
      derived: derived,
    );
    final QueryCursor cursor;
    try {
      cursor = await _rec.runOwned(open);
    } catch (e) {
      _rec.endCursor(token, consumedRows: 0, fetchUs: 0, fetches: 0, error: e);
      rethrow;
    }
    return _TracedCursor(cursor, _rec, token);
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) => _rec.call(
    sql,
    () => _inner.rawUpdate(sql, arguments),
    parent: _parent,
    argCount: arguments?.length,
    affectedRows: (n) => n,
  );

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    Future<int> run() => _inner.update(
      table,
      values,
      where: where,
      whereArgs: whereArgs,
      conflictAlgorithm: conflictAlgorithm,
    );
    if (!_rec.isEnabled) return run();
    return _rec.call(
      deriveUpdate(
        table,
        values,
        where: where,
        conflictAlgorithm: conflictAlgorithm,
      ),
      run,
      parent: _parent,
      argCount: values.length + (whereArgs?.length ?? 0),
      derived: true,
      affectedRows: (n) => n,
    );
  }

  @override
  Future<int> rawDelete(String sql, [List<Object?>? arguments]) => _rec.call(
    sql,
    () => _inner.rawDelete(sql, arguments),
    parent: _parent,
    argCount: arguments?.length,
    affectedRows: (n) => n,
  );

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) {
    Future<int> run() =>
        _inner.delete(table, where: where, whereArgs: whereArgs);
    if (!_rec.isEnabled) return run();
    return _rec.call(
      deriveDelete(table, where: where),
      run,
      parent: _parent,
      argCount: whereArgs?.length,
      derived: true,
      affectedRows: (n) => n,
    );
  }

  @override
  Batch batch() => _TracedBatch(_inner.batch(), _rec, () => _parent);
}

final class _TracedDatabase extends _TracedExecutor implements Database {
  _TracedDatabase(this._db, super._rec);

  final Database _db;

  @override
  DatabaseExecutor get _inner => _db;

  @override
  SpanToken? get _parent => null; // current zone span

  @override
  Database get database => this;

  @override
  String get path => _db.path;

  @override
  bool get isOpen => _db.isOpen;

  @override
  Future<void> close() => _db.close();

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) => _transaction(
    (inner) => _db.transaction(inner, exclusive: exclusive),
    action,
    attrs: {if (exclusive == true) 'exclusive': true},
  );

  @override
  Future<T> readTransaction<T>(Future<T> Function(Transaction txn) action) =>
      _transaction(_db.readTransaction, action, attrs: {'readOnly': true});

  Future<T> _transaction<T>(
    Future<T> Function(Future<T> Function(Transaction)) run,
    Future<T> Function(Transaction txn) action, {
    Map<String, Object?>? attrs,
  }) async {
    if (!_rec.isEnabled) return run(action);
    final token = _rec.beginTransaction(attrs: attrs);
    if (token == null) return run(action);
    try {
      // Inside the transaction the action must use the wrapped transaction:
      // calling the parent database there would deadlock.
      final result = await run(
        (txn) => action(_TracedTransaction(txn, this, _rec, token)),
      );
      _rec.endTransaction(token, committed: true);
      return result;
    } catch (e) {
      // sqflite rolls back when the action throws.
      _rec.endTransaction(token, committed: false, error: e);
      rethrow;
    }
  }

  @override
  @Deprecated('Dev only')
  Future<T> devInvokeMethod<T>(String method, [Object? arguments]) =>
      // ignore: deprecated_member_use
      _db.devInvokeMethod<T>(method, arguments);

  @override
  @Deprecated('Dev only')
  Future<T> devInvokeSqlMethod<T>(
    String method,
    String sql, [
    List<Object?>? arguments,
  ]) =>
      // ignore: deprecated_member_use
      _db.devInvokeSqlMethod<T>(method, sql, arguments);
}

final class _TracedTransaction extends _TracedExecutor implements Transaction {
  _TracedTransaction(this._txn, this._database, super._rec, this._token);

  final Transaction _txn;
  final _TracedDatabase _database;
  final SpanToken _token;

  @override
  DatabaseExecutor get _inner => _txn;

  @override
  SpanToken? get _parent => _token;

  @override
  Database get database => _database;
}

final class _TracedBatch implements Batch {
  _TracedBatch(this._inner, this._rec, this._parent);

  final Batch _inner;
  final SqlRecorder _rec;
  final SpanToken? Function() _parent;

  @override
  int get length => _inner.length;

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) => _rec.batch(
    _inner.length,
    () => _inner.commit(
      exclusive: exclusive,
      noResult: noResult,
      continueOnError: continueOnError,
    ),
    parent: _parent(),
    attrs: {
      'mode': 'commit',
      if (noResult == true) 'noResult': true,
      if (continueOnError == true) 'continueOnError': true,
    },
  );

  @override
  Future<List<Object?>> apply({bool? noResult, bool? continueOnError}) =>
      _rec.batch(
        _inner.length,
        () =>
            _inner.apply(noResult: noResult, continueOnError: continueOnError),
        parent: _parent(),
        attrs: {
          'mode': 'apply',
          if (noResult == true) 'noResult': true,
          if (continueOnError == true) 'continueOnError': true,
        },
      );

  // Enqueueing is synchronous and cheap; only commit/apply are timed.
  @override
  void rawInsert(String sql, [List<Object?>? arguments]) =>
      _inner.rawInsert(sql, arguments);

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) => _inner.insert(
    table,
    values,
    nullColumnHack: nullColumnHack,
    conflictAlgorithm: conflictAlgorithm,
  );

  @override
  void rawUpdate(String sql, [List<Object?>? arguments]) =>
      _inner.rawUpdate(sql, arguments);

  @override
  void update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) => _inner.update(
    table,
    values,
    where: where,
    whereArgs: whereArgs,
    conflictAlgorithm: conflictAlgorithm,
  );

  @override
  void rawDelete(String sql, [List<Object?>? arguments]) =>
      _inner.rawDelete(sql, arguments);

  @override
  void delete(String table, {String? where, List<Object?>? whereArgs}) =>
      _inner.delete(table, where: where, whereArgs: whereArgs);

  @override
  void execute(String sql, [List<Object?>? arguments]) =>
      _inner.execute(sql, arguments);

  @override
  void query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) => _inner.query(
    table,
    distinct: distinct,
    columns: columns,
    where: where,
    whereArgs: whereArgs,
    groupBy: groupBy,
    having: having,
    orderBy: orderBy,
    limit: limit,
    offset: offset,
  );

  @override
  void rawQuery(String sql, [List<Object?>? arguments]) =>
      _inner.rawQuery(sql, arguments);
}

final class _TracedCursor implements QueryCursor {
  _TracedCursor(this._inner, this._rec, this._token);

  final QueryCursor _inner;
  final SqlRecorder _rec;
  final SpanToken? _token;
  final Stopwatch _fetch = Stopwatch();
  int _consumed = 0;
  int _fetches = 0;
  bool _ended = false;

  void _end({Object? error}) {
    if (_ended) return;
    _ended = true;
    _rec.endCursor(
      _token,
      consumedRows: _consumed,
      fetchUs: _fetch.elapsedMicroseconds,
      fetches: _fetches,
      error: error,
    );
  }

  @override
  Map<String, Object?> get current => _inner.current;

  @override
  Future<bool> moveNext() async {
    _fetches++;
    _fetch.start();
    try {
      final more = await _rec.runOwned(_inner.moveNext);
      if (more) _consumed++;
      return more;
    } catch (e) {
      _end(error: e);
      rethrow;
    } finally {
      _fetch.stop();
    }
  }

  @override
  Future<void> close() async {
    try {
      await _rec.runOwned(_inner.close);
    } finally {
      _end();
    }
  }
}
