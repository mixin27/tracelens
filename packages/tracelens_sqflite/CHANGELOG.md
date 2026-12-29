## 1.0.0

First release. sqflite adapter for tracelens, built on `sqflite_common`, so it
works with mobile `sqflite` and with `sqflite_common_ffi` on the Dart VM.

- `TraceLensSqflite.wrapFactory` and `wrapDatabase` record opening a database,
  statements, transactions, batches and cursors. Results, exceptions and
  rollback are unchanged.
- `sqfliteExplain` lets `PlanProbe` read query plans through your database.
