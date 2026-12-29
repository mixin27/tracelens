## 1.0.0

First release. Drift adapter for tracelens.

- `TraceLensDriftInterceptor` records each statement, transaction (including
  nested savepoints) and batch. Results, errors and transaction behavior are
  unchanged.
- `watchTraced` follows watch streams: each listener and each emitted result.
- `driftExplain` lets `PlanProbe` read query plans through your database.
