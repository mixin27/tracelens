## 1.0.0

First release. SQL support for tracelens, used by the database adapters.

- `SqlSanitizer` turns SQL into a shape without literals. Raw SQL and bind
  values are never stored.
- `SqlRecorder` records database calls, transactions, batches, cursors and
  opening a database. Calls inside an adapter that is itself wrapped are
  recorded once.
- `QueryPlan` and `PlanProbe` read SQLite query plans with
  `EXPLAIN QUERY PLAN`, run by your app on your database.
- `analyzeSql` and `RuleConfig` find likely problems with rules Q01–Q04: slow
  or dominant queries, N+1 queries, large or unbounded results, and full scans
  or temporary B-trees in plans.
