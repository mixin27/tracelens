# Architecture

This document describes the design for tracelens 1.0. Parts marked M2+ are
not implemented yet. Verified driver behavior is recorded in
[adr/0005-m0-findings.md](adr/0005-m0-findings.md) and
[adr/0006-m1-implementation.md](adr/0006-m1-implementation.md).

## Goal

When a user waits for a screen, a service handles a request or a batch job
runs slowly, how much time goes to database calls, repeated fetches, result
processing and other application work? A developer must be able to follow one
operation, see exactly what was measured, change something and check again.

## Layers

```mermaid
flowchart TD
  A[Module adapters<br/>tracelens_drift, tracelens_sqflite, later http...] --> C[Core capture<br/>tracelens]
  B[Application spans<br/>trace / traceSync / observeStream] --> C
  C --> D[Bounded per-isolate buffer + aggregates]
  D --> E[VM service extension<br/>read-only, paged]
  D --> F[.tracelens.json export]
  E --> G[DevTools tab]
  F --> G
  F --> H[tracelens CLI]
  G --> I[Shared analysis<br/>tracelens_sql rules, web-safe]
  H --> I
```

- **Core (`tracelens`) is generic.** It knows about traces, spans, events,
  links, outcomes, monotonic time, buffers, the VM bridge and export. It has no
  SQL knowledge.
- **Modules define event kinds.** `tracelens_sql` defines `db.open`,
  `db.call`, `db.transaction`, `db.batch` and `db.cursor`, plus the SQL shape
  sanitizer, the SQLite plan parser (M4) and the SQL rules (M4). Driver
  adapters depend on it. Core itself defines the generic `stream.subscription`,
  `stream.emission` and `stream.error` kinds used by `observeStream`. A future `tracelens_http` would define `http.request` the same way.
- **Analysis is portable.** Rules and aggregation compile for both VM and web,
  so the DevTools extension and the CLI produce identical findings from the same
  session.

## What a timing means

Every duration names its **interception boundary**. An adapter measures from
immediately before it delegates to the driver until the result or error comes
back. Depending on where the adapter sits, this may include queueing, isolate
or platform-channel transport, SQLite work and row materialization. tracelens
never splits that time into phases it did not measure.

| Signal | Source | Interpretation |
|---|---|---|
| Count, failures, elapsed µs | Timed adapter call | Includes driver overhead |
| Returned / affected rows | Result length, update/delete count, cursor consumption | `null` when unknown. Insert IDs are not affected counts. Returned rows are not visited rows |
| Total time, tail latency | Grouped by adapter, database alias and shape | Sum of durations can exceed wall time |
| Scan / index / temp sort | Separate `EXPLAIN QUERY PLAN` probe | Strategy only, with no numeric cost |
| Mapping and other app work | Explicit application spans | Never inferred from adapter timing |

**Overlap example.** In a 100 ms action, two DB calls run over [10, 60) ms and
[30, 70) ms. tracelens reports 90 ms of summed call time, 60 ms with at least
one call in flight and 40 ms outside any call. It does **not** label the 40 ms
as "CPU time" or the 60 ms as "blocked UI". Exclusive time = parent duration
minus the union of its direct children, clipped to the parent. When events are
missing, exact breakdowns are suppressed.

## Public API sketch (proposal)

```dart
// Capture refuses to start in release/product builds.
final lens = TraceLens.local();

final db = AppDatabase(
  NativeDatabase.createInBackground(file)
      .interceptWith(TraceLensDriftInterceptor(lens, database: 'main')),
);

final items = await lens.trace('feed.load', () async {
  final rows = await repository.fetchPage();
  return lens.traceSync('feed.map', () => rows.map(toItem).toList());
});
```

- Monitors are **instance-scoped** and injected at composition. There is no
  global factory replacement, no extra connection and no automatic observer.
- `lens.observeStream(name, stream)` records one `stream.subscription` span
  per listener (listen to cancel/done, with emission and pause counts) and one
  `stream.emission` instant event per data event, with an item count for
  lists. It wraps without subscribing, keeps `isBroadcast`, and returns the
  source unchanged when the lens is off. `lens.instant(kind)` records a
  zero-duration event.
- `lens.snapshot()` produces a safe export. `stop()`, `clear()` and `dispose()`
  are idempotent.
- Results, exception identity, stack traces and transaction semantics are
  preserved. A failure inside tracelens never retries or replaces the
  application's operation.

## Context propagation

- Within an isolate, context flows through **zone values** (no new error zone).
  The parent is captured at invocation and never guessed from timing.
- Across isolates, the application passes a small serializable **context token**
  over a channel it owns. Otherwise the work appears unlinked:

  ```dart
  port.send({'job': job, 'trace': lens.exportContext()?.toJson()});
  // in the worker isolate, with its own lens:
  await workerLens.runWithContext(TraceContext.tryParse(msg['trace']), work);
  ```

  The token holds only the session, trace and span IDs, all safe labels.
  `tryParse` rejects anything else. Spans created under a remote context
  carry session-qualified IDs (`<session>:<id>`) for `trace` and `parent`, so
  a tool can join the two sessions.
- Long-lived streams and fan-out use **links**, not parent/child, so later
  emissions are not attached to the first request.

## Capture modes (1.0)

| Mode | Behavior |
|---|---|
| Off (default) | Direct delegation: no timers, buffers or service registration |
| Local | Bounded sanitized events, named spans, VM bridge, export |
| Release/product build | **Capture refuses to start**, even if enabled at runtime. Checked in core via `dart.vm.product`, so it also applies to adapters used without Flutter |

Opt-in metrics for shipped apps are a post-1.0 design (see
[archive/original-spec.md](archive/original-spec.md) §5).

## Session data and the VM bridge

- Versioned schema, typed Dart models, JSON at the boundary. IDs are strings
  (web-safe). Times are integer µs from a monotonic origin, plus a clock-domain ID.
- One completed record per call. In-flight work is tracked separately, with limits.
- Limits per isolate (kept after the M5 soak, see docs/performance.md): 4,096 events or about 2 MiB,
  512 shapes, 256 active spans. The oldest events are evicted, and gaps and
  drop counts are reported.
- Aggregates (counts, sums, histograms) are kept separately from ring eviction.
  Percentiles from histograms are shown as bucket intervals, never as fake
  exact values.
- VM service methods are registered once per instrumented isolate:
  `ext.tracelens.hello`, `ext.tracelens.read` (paged by `afterSeq`, at most
  200 events or 128 KiB per response), `ext.tracelens.state` (the export
  without events; protocol 2) and `ext.tracelens.summary`. They are
  read-only: no SQL execution, file paths or toggles.
- Export: `.tracelens.json` with a header, the safe shape dictionary, events,
  aggregates, completeness and policy. Imports are validated as untrusted input.

Example event (session-level fields such as `schema`, `session` and `isolate`
are in the export header, not repeated per event):

```json
{
  "seq": 41, "trace": "t3", "span": "s8", "parent": "s2",
  "kind": "db.call", "group": "q17", "offsetUs": 12400, "elapsedUs": 8200,
  "outcome": "ok",
  "attrs": { "adapter": "drift", "database": "main", "operation": "select",
             "shape": "q17", "normalizer": 1, "argCount": 2, "returnedRows": 50 }
}
```

Module-specific fields live under `attrs`, which keeps the core schema generic.
