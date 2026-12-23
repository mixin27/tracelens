# Rules and query plans

tracelens 1.0 ships four SQL rules. They are a pure function of a session
(`analyzeSql` in `package:tracelens_sql`), so `tracelens findings` and the
DevTools **Findings** tab always report the same thing for the same file.

Every finding has:

- a stable rule ID and version
- a key (rule, shape, parent)
- **severity** (impact: how much observed time is involved) and
  **confidence** (quality of the evidence), which are kept separate
- the measured numbers
- up to 20 evidence event numbers (`seq`)
- limitations, an experiment to try, and how to recheck it

Rules that cannot run say why ("skipped"), instead of staying silent.

## Rules (v1)

| ID | Fires when | Not when | Confidence drops when |
|---|---|---|---|
| Q01 | A call is slower than `slowCallUs` (25 ms), or one shape takes ≥ `dominantShare` (50%) of statement time (with at least `minDbTimeUs`, 5 ms, in total) | Calls are fast and spread out | Calls were folded into an overflow group |
| Q02 | The same `SELECT` shape runs ≥ `minRepeats` (10) times under one parent span (possible N+1). Spans with the same name are merged | The parent is in `expectedLoops`; writes; reads with `LIMIT` (treated as pagination); calls without a parent | The SQL was derived (rebuilt from a structured sqflite call) |
| Q03 | A read returns ≥ `largeResultRows` (1000) rows, or a read without `LIMIT` returns ≥ `unboundedRows` (200) rows at least `unboundedRepeats` (3) times | The parent is in `exemptParents` (intentional exports) | Some calls did not report row counts |
| Q04 | A captured plan has a full table scan or a temporary B-tree. Severity is based on the shape's total time; with fewer than `costlyPlanMinCalls` (2) calls or under `costlyPlanShare` (10%) of statement time, it is `info` | The plan uses an index; the plan has nodes tracelens does not recognize (skipped) | Some calls ran after a schema change relative to the plan; events were evicted; the plan was supplied by a user (low) |

Q02 never claims that the calls had equal arguments: arguments are not
captured. "Possible N+1" means the same shape repeated under one parent.

### Configuration

Thresholds are starting points. Pass a JSON file to the CLI:

```bash
tracelens findings run.tracelens.json --config rules.json
```

```json
{
  "slowCallUs": 16000,
  "minRepeats": 20,
  "expectedLoops": ["sync.batch"],
  "exemptParents": ["export.csv"]
}
```

Unknown keys and invalid values are rejected. JSON output includes the
configuration that was used. The panel uses the defaults.

## Plans: the app-owned probe

tracelens never runs SQL that the app did not choose, and tools can never send
SQL to the app. Instead, the app registers its own read queries and captures
their plans itself:

```dart
final probe = PlanProbe(lens, explain: driftExplain(db)) // or sqfliteExplain(db)
  ..register('feed.first_page', firstPageSql);

// Later, outside the timed work (after the screen loaded, a debug action...):
await probe.capture('feed.first_page', [teamId]);
```

- `register` accepts a **single recognizable `SELECT`** (or `WITH … SELECT`).
  Writes, schema changes, PRAGMAs, multi-statement and opaque SQL throw.
- `capture` runs `EXPLAIN QUERY PLAN` once, on the app's own connection.
  The original statement is never run a second time. Adapters on the same
  lens do not record the `EXPLAIN`.
- Arguments are used for that call only and never stored.
- Only sanitized nodes are kept: (id, parent, detail), with literals replaced
  by `?` and identifiers kept, at most 64 nodes and 4096 characters.
- The plan is stored under the query's SQL shape ID (keyed-data dictionary
  `#sql.plan`), next to the measured calls of that shape. Its provenance is
  recorded: probe name, session time, and the optional SQLite version.
- Captures inside a recorded operation are refused (`reentrant`). Driver
  errors return `failed`, without the error text. Do not capture from inside
  a transaction callback: sqflite would wait for the transaction.
- Known SQLite plan patterns (`SCAN`, `SEARCH`, `USE TEMP B-TREE`,
  subqueries, compound queries, …) are classified. Unknown details are kept
  as text, and the rules that read plans skip that plan.

A captured plan and a measured call can differ (schema, statistics, bindings).
The panel and the rules say so, and Q04 counts only calls without a schema
change between the call and the capture.
