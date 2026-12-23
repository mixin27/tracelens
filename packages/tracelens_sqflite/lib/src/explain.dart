import 'package:sqflite_common/sqlite_api.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

/// An [ExplainRunner] for [PlanProbe] that runs `EXPLAIN QUERY PLAN` on
/// [db], the app's own (traced or plain) sqflite database.
///
/// Do not capture plans from inside a transaction callback: sqflite would
/// wait for the transaction to finish.
ExplainRunner sqfliteExplain(DatabaseExecutor db) => (sql, args) async {
  final rows = await db.rawQuery(sql, args);
  return [
    for (final r in rows)
      (r['id'] as int, r['parent'] as int, r['detail'] as String),
  ];
};
