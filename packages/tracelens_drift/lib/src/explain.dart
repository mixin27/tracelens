import 'package:drift/drift.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

/// An [ExplainRunner] for [PlanProbe] that runs `EXPLAIN QUERY PLAN` on
/// [db], the app's own Drift database (so the same executor, schema and
/// connection as the measured queries).
///
/// Do not capture plans from inside a transaction callback.
ExplainRunner driftExplain(DatabaseConnectionUser db) => (sql, args) async {
  final rows = await db
      .customSelect(sql, variables: [for (final a in args) Variable(a)])
      .get();
  return [
    for (final r in rows)
      (
        r.data['id'] as int,
        r.data['parent'] as int,
        r.data['detail'] as String,
      ),
  ];
};
