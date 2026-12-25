---
title: Query plans
description: Capture EXPLAIN QUERY PLAN for your own read queries, safely, with PlanProbe.
---

Rule [Q04](/rules/q04/) needs a query plan. tracelens never runs SQL your app
did not choose, and tools can never send SQL to your app. Instead, the app
registers its own read queries and captures their plans itself.

```dart
import 'package:tracelens_sql/tracelens_sql.dart';
import 'package:tracelens_drift/tracelens_drift.dart'; // driftExplain
// or: import 'package:tracelens_sqflite/tracelens_sqflite.dart'; // sqfliteExplain

final probe = PlanProbe(lens, explain: driftExplain(db))
  ..register('feed.first_page', firstPageSql)
  ..register('feed.labels', labelsSql);

// Later, outside the timed work: after the screen loaded, or from a debug action.
final status = await probe.capture('feed.first_page', [teamId]);
```

`capture` returns a `PlanCaptureStatus` such as `captured`, `disabled` or
`unknownName`. It never throws for driver errors.

## What is allowed

- `register` accepts a **single recognizable `SELECT`** (or `WITH … SELECT`).
  Writes, schema changes, PRAGMAs, multiple statements and opaque SQL throw.
- `capture` runs `EXPLAIN QUERY PLAN` once on the app's own connection. The
  original statement is never run a second time, and adapters on the same
  lens do not record the `EXPLAIN`.
- Arguments are used for that call only and never stored.
- Captures inside a recorded operation are refused (`reentrant`). Do not
  capture inside a transaction callback: sqflite would wait for the
  transaction to finish.

## What is stored

Only sanitized plan nodes: id, parent and detail, with literals replaced by
`?`, at most 64 nodes and 4096 characters. The plan is stored under the SQL
shape of the query, next to its measured calls, with its provenance: probe
name, session time and optional SQLite version.

Known SQLite patterns (`SCAN`, `SEARCH`, `USE TEMP B-TREE`, subqueries,
compound queries) are classified. Unknown details are kept as text, and rules
that read plans skip that plan instead of guessing.

## Plans can go stale

A captured plan and a measured call can differ: schema, statistics and
bindings change. The DevTools tab and the rules say so, and Q04 only counts
calls with no schema change between the call and the capture.
