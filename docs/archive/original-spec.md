# DBLens · Project specification

**Discussion draft 0.1 · 22 December 2026 · For maintainers, Claude Code and Codex**

DBLens is a working name. This is the single project brief for design review and implementation. No package name, release date, SDK range or performance claim is final. Keep decisions, milestone status and verification evidence in this file as work progresses. The repository will also need standard package documentation, tests and examples when implemented.

## 1. Product decisions

**Confirmed scope.** Build a database-focused, full application performance profiler for Flutter and standalone Dart. Support Drift and direct low-level sqflite as equal first-class integrations. Include query analysis, reactive streams, application traces, Flutter frames, optional BLoC, session comparison, CI and opt-in monitoring in shipped applications. Android, iOS and standalone Dart VM are required for 1.0. Flutter desktop and web follow in stages. A Flutter web app that renders the DevTools panel is part of 1.0.

**How to review.** Read sections 2–5 for architecture and privacy, section 8 for the user experience and section 11 for the implementation prompt. Review the proposed defaults before commissioning development.

**Proposed defaults for discussion.** Local processing, no hosted service, deterministic findings and a single DevTools tab. Shipped applications expose bounded, aggregate metrics to an application-owned sink. No network transport ships in the core. Start with public APIs and Dart packages. A native plugin is a separate decision if an experiment justifies deeper SQLite measurements.

**Primary question.** When a user waits for a screen, a service handles a request or a batch job runs slowly, how much time is spent waiting for database calls, processing results, repeatedly fetching data and rendering? A developer must be able to follow one operation, see what the tool measured, test a change and compare equivalent runs.

| Developer | First useful workflow | Success signal |
|---|---|---|
| Flutter + Drift | Trace a search, edit one row, inspect watched query reruns and UI processing | Distinguish SQL requests, stream emissions and frames |
| Flutter + sqflite | Inspect a feed load, cursor read and write batch | Find repeated calls without changing transaction behavior |
| Standalone Dart | Profile a server handler or import job with Drift or sqflite_common_ffi | Export a session and run CI without a Flutter installation |
| Maintainer of a shipped app | Enable counters for an approved cohort, then turn them off | Quantify regressions with no row content or remote inspection |

Generalize all names and APIs. A POS catalog, issue tracker, chat feed and batch importer are test cases. Keep business rules in examples. Exclude SQL editing, automatic migrations, remote control of devices, arbitrary SQL consoles, a cloud backend, AI uploads and mandatory state-management dependencies from 1.0.

## 2. What query cost means

Name the interception boundary on every timing. At the caller, measure from immediately before delegation until the result or error reaches the adapter. Depending on placement this may include waiting, channel or isolate transport, SQLite work and row materialization. The difference between two nested spans is unattributed time unless the missing phase was measured.

| Signal | First source | Limit or interpretation |
|---|---|---|
| Count, failures, elapsed µs | Timed adapter invocation | Includes driver overhead. Preserve synchronous errors and asynchronous failures |
| Returned, affected or consumed rows | Materialized result length, update/delete result or cursor consumer | Unknown is null. Insert IDs are not affected counts. Returned rows are not visited rows |
| Frequency, total time, tail latency | Group by workload, adapter, database alias and query shape | Sum of durations is workload, potentially larger than wall time |
| Scan, search, index, temporary sort | Separate request for a SQLite query plan | Strategy only. No universal numeric cost or actual row visits |
| Mapping, repository, request and state processing | Named application spans or explicit decorators | No inference from adapter timing alone |
| Watch activity | Stream wrapper plus separately captured statements | One subscription, one emission and one execution are different events |
| Build and raster times | Flutter FrameTiming | Time overlap is evidence to investigate, never proof of causation |
| VM steps, scan steps, native execution or lock wait | Future verified driver-specific instrumentation | Hide or mark unsupported until a real statement or driver hook exists |

**Example of attribution.** A 100 ms action has overlapping database calls at [10, 60) and [30, 70) ms. Show 90 ms summed call duration, 60 ms with at least one database call in flight and 40 ms outside those calls. Do not call the 40 ms CPU time, or the 60 ms blocked UI time. Compute exclusive duration by subtracting the union of direct children clipped to their parent. Suppress exact breakdowns when context, clocks or events are incomplete.

## 3. Repository and dependency boundaries

Use a pure Dart pub workspace, no Melos. Keep Flutter-only tooling behind a package boundary. The whole mixed workspace may require Flutter to resolve. Test published-style Dart consumers in an isolated directory outside the workspace with only the Dart SDK. Select current compatible stable dependencies during the first investigation and run both minimum and latest resolution in CI. Dart workspaces require at least Dart 3.6. This is a floor for the workspace, not a promise of compatibility with every SDK above it.

| Proposed directory | Depends on | Responsibilities |
|---|---|---|
| `packages/dblens` | Dart SDK and minimal portable dependencies | Public API, capture policy, monotonic timing, bounded buffers, DTOs, protocol, VM bridge behind explicit install. Owns extension assets once |
| `packages/dblens_drift` | dblens, drift | Interceptor, transaction lifecycle and optional watch wrapper |
| `packages/dblens_sqflite` | dblens, sqflite_common | Factory, database, transaction, batch and cursor decorators. Host chooses mobile sqflite or FFI |
| `packages/dblens_flutter` | dblens, Flutter | Build-mode policy, frame collection, lifecycle and timeline integration |
| `packages/dblens_bloc` | dblens, bloc | Optional observer composition and explicit handler spans. No Flutter dependency |
| `packages/dblens_analysis` | portable DTOs from dblens, SQL parser if validated | Aggregation, plan decoding, findings, comparison and CI budget evaluation. Must compile for web and VM |
| `packages/dblens_cli` | analysis, Dart IO | Validate, summarize and compare exported sessions without a live service |
| `tools/devtools_app` | Flutter web, devtools_extensions, analysis | Private extension source, operation timeline, tables, findings and local import |
| `examples`, `benchmarks`, `tool` | Host-specific | Demo apps, fixtures, benchmark runner, workspace scripts and release checks |

These are logical boundaries. Create them only when a milestone needs them. Keep protocol types free of dart:io, dart:ui and Flutter. Use conditional imports for VM-only implementations. Build a minimal analysis consumer with a web compiler before committing to the shared package boundary. Split a separate protocol package only if measurable coupling requires it. No runtime import of the analyzer, DevTools UI or CLI. Ship the validated web build under `packages/dblens/extension/devtools/build` with `config.yaml` adjacent to the build directory. Test extension discovery with multiple adapters installed and with the base package as a direct dependency. Do not duplicate the tab.

### Capture and analysis path

```mermaid
flowchart TD
  A[Driver adapters] --> C[Capture policy]
  B[Application and frame hooks] --> C
  C --> D[Local bounded events]
  C --> E[Release counters]
  D --> F[VM service pages]
  D --> G[Local session export]
  F --> H[DevTools]
  G --> H
  G --> I[Dart CLI]
  H --> J[Shared analysis rules]
  I --> J
  E --> K[Host metrics sink]
```

Perform only timing, safe classification, small counters and bounded recording on the caller path. Run expensive analysis off the app's UI isolate, normally in DevTools or CLI. Never send a result object, a driver handle or a raw SQL string to an analyzer for later redaction.

## 4. Capture contracts and public API

The following contracts are proposals to prototype. Validate actual driver signatures before implementing. Favor instance-scoped monitors injected at application composition. Multiple connections can share a monitor. Each isolate owns its recorder. No global database factory replacement, extra database connection or automatic observer installation.

```dart
// Proposed local development API. Use only in a diagnostics entry point.
final lens = DbLens.local(config: LocalConfig.bounded());
final executor = existingExecutor.interceptWith(
  DbLensDriftInterceptor(lens, database: 'main'),
);
final factory = DbLensSqflite.wrapFactory(existingFactory, lens);

final items = await lens.trace('feed.load', () async {
  final rows = await repository.fetchPage();
  return lens.traceSync('feed.map', () => rows.map(toItem).toList());
});
```

Add `lens.observeStream('feed.watch', stream)` for lifecycle and emissions, `lens.snapshot()` for a safe local export, and idempotent `stop()`, `clear()` and `dispose()`. Expose explicit context tokens for work that crosses isolate or task boundaries. Preserve results, exception identity, original stack and transaction semantics. A monitoring failure must never retry or replace the application operation.

For Clean Architecture, decorate a repository or use case in the composition root, or inject an application-defined tracer with a no-op implementation. Database packages never import the app's domain. A UI action can end at first usable frame via an explicit marker tied to the rendered state. Distinguish this from the end of the asynchronous fetch. The generic API must also represent background jobs that have no screen.

**Context propagation.** For local traces use zone values for async descendants in the same isolate, without introducing a new error zone. Capture parent context at invocation. Never parent work by temporal proximity. Across isolates, pass a small serializable token only when the application owns the channel. Otherwise show unlinked work. Use links for long-lived streams and fan-out instead of attaching every future emission to the first request. Test concurrent requests, nested traces, cancellations, thrown errors, late results and app shutdown.

## 5. Collection modes and privacy

| Mode | Data recorded | Available output |
|---|---|---|
| Off, default | No events, parser, timer, service registration or connection | Direct delegation |
| Local debug | Bounded sanitized events, optional developer labels and named spans | DevTools and explicit session export |
| Local profile | Low-overhead timings and selected spans, opt-in deep inspection | DevTools where verified, local snapshot fallback |
| CI | Deterministic instrumented fixture runs with scenario metadata | Versioned session file, summaries and exit status |
| Shipped metrics, opt-in | Fixed operation categories, counters, bounded histograms and error categories | Application-owned aggregate sink only |

**Release policy.** Require both explicit build inclusion, e.g. `--dart-define=DBLENS_METRICS=true`, and a host runtime enablement decision. Default both to false. Flutter release must refuse local collection, VM endpoints, deep tracing, plan inspection and raw event export even with a mistaken runtime setting. Check this in the lowest supported initialization path, including adapters used without the Flutter integration. For standalone Dart, use separate diagnostics and shipping entry points and explicit build flags. Verify compiled AOT behavior. Never rely solely on asserts or availability of a VM service. Treat disabling collection and removal of package code by tree shaking as separate claims. Prove that a plain Dart application running with a VM service can enable local capture deliberately without depending on Flutter build flags. Fail closed for ambiguous configurations.

```dart
// Proposed API for a shipped host. No SQL text or per-query records.
final lens = DbLens.metrics(
  included: const bool.fromEnvironment('DBLENS_METRICS'),
  enabled: hostPolicy.allowsMetrics,
  sink: hostAggregateSink,
);
```

- Begin with aggregate operation classes such as read, write, transaction, batch and unknown. Optional static workload IDs must come from a finite build-time registry. Reject arbitrary user- or tenant-derived labels. No per-statement SQL fingerprints in release by default.
- Suggested first limits per isolate are 64 metric groups plus overflow, fixed latency buckets, 60-second windows and one pending aggregate snapshot. With no receiver, drop the snapshot and count losses. No default persistence, networking, IDs or background worker. Let the host choose local display or a reviewed telemetry exporter.
- Flush outside the driver path. A throwing, slow or never-completing sink cannot delay app calls or create a backlog. Suppress self-instrumentation when the sink uses the monitored database. Allow one in-flight delivery. Fail closed on timeout and never accumulate repeated unresolved deliveries.
- On runtime disable, stop timers, discard pending windows and invalidate in-flight capture generations. Discard late completions. Already delivered data cannot be recalled. The host owns consent, retention and deletion. Include a kill-switch example and test the switch with concurrent calls.
- In all modes exclude bind values, row contents, credentials, database paths, error text and stack arguments. Map errors to coarse codes. Use a fixed alias for each database. Structured telemetry only. Never call `toString()` on application data. Keep release and local DTOs separate so a local field cannot leak through the export serializer.
- In local mode use a conservative SQLite-aware tokenizer to strip comments and replace strings, numbers, blobs and parameters before retaining a shape. Treat unknown syntax and potentially sensitive quoted identifiers as opaque unless a schema allowlist permits them. Bound input before parsing. If safety is uncertain emit operation-only data. Hashing unsanitized SQL does not constitute redaction. Avoid storing raw SQL as a cache key. Domain labels must also be safe constants.
- Maintain canary tests covering literals, quoted names, comments, Unicode, exception text, paths, binds, result rows, custom labels and exporter errors. Inspect the actual buffer, timeline arguments, VM messages, artifacts, metrics sink and logs. Leaking a canary blocks a release.

## 6. Driver contracts and failure cases

### Drift

1. Use public `QueryInterceptor` and `interceptWith`. Start at the caller side of a background executor. Distinguish calling isolate from executing isolate. Do not claim that asynchronous calls always execute off the UI isolate.
2. Cover select, insert, update, delete, custom SQL, batches, database open/close and transaction paths supported by the resolved version. Verify interception inside nested transactions and exclusive execution. Record unsupported coverage in the capability handshake. Avoid double recording when a Drift driver internally uses sqflite.
3. For watched queries, observe subscriptions, pause/resume, cancellation, errors, completion, emissions and result lengths when already available. Preserve broadcast semantics and backpressure. Never add a hidden subscription or force evaluation. A shared stream may serve multiple listeners from one execution.
4. Show exact links to query executions only when verified by explicit context or a supported hook. Display temporal associations separately. Drift's table-based invalidation can reschedule a query after writes. Do not invent a specific row trigger or assume every rerun emits a changed result.
5. Test native foreground and background executors, open failures, one and multiple subscribers, rolled-back writes, one transaction updating many rows, two independent connections and a stream canceled during a pending refresh.

### Direct sqflite

1. Wrap the public `sqflite_common` contracts. Cover factory open callbacks, direct database wrapping, structured CRUD, raw SQL, execute, transactions, read transactions where supported, batches and cursor APIs available in the pinned range. Use mobile sqflite on real devices and sqflite_common_ffi for Dart. Never parse printed logs as the primary integration.
2. Forward all arguments and callback order unchanged. Inside a transaction pass the wrapped transaction delegate. Calling the parent database there can deadlock. Preserve single-instance reuse, migrations, close behavior and original rollback errors. Verify handles returned by open callbacks and prevent wrapping twice.
3. Separate batch enqueue, commit/apply duration and outer transaction completion. Record item count. Never divide total time by item count to invent individual statement timings. Preserve `noResult` and `continueOnError` semantics, including partial errors.
4. For cursors, measure open, observed fetch waits, consumed rows and close. Keep cursor lifetime separate from active fetch time. Do not drain a cursor, materialize an iterable, or log rows. Exercise early exit and exceptions.
5. Structured CRUD may expose only method, table and operation shape. Label a derived shape as such. Never claim reconstructed SQL is the exact driver statement or use it for an authoritative execution plan.

### Future integrations

Expose a small public recording contract with typed begin/end tokens, span links, capability flags and safe categories. Prove it with a fake third driver before freezing 1.0. Keep SQLite-specific advice separate from generic metrics. Native sqlite3 hooks, other ORMs and additional state libraries can implement extensions without changing core. Do not open a second connection to guess counters for the original call.

## 7. Local session, VM bridge and export

Use a versioned, compact schema with typed Dart models and JSON at the boundary. Encode IDs as strings for web interoperability. Store integer microseconds relative to a monotonic origin and a clock-domain identifier. Include run metadata such as scenario, SDK, build mode, adapter and SQLite version where known, fixture revision, schema revision, device class and sampling policy. No persistent device ID.

```json
{
  "schema": 1,
  "session": "local-1",
  "isolate": "i1",
  "seq": 41,
  "trace": "t3",
  "span": "s8",
  "parent": "s2",
  "kind": "db.call",
  "offsetUs": 12400,
  "elapsedUs": 8200,
  "adapter": "drift",
  "database": "main",
  "operation": "select",
  "shape": "q17",
  "returnedRows": 50,
  "outcome": "ok"
}
```

- Session-local shape IDs refer to a bounded sanitized dictionary. Compare runs by normalized shape and normalizer version, never by local IDs. Distinguish varying list arity, operations and ordered clauses. Preserve enough structure to distinguish different projections, joins and predicates. Coalesce equivalent whitespace and literals. A shape match alone cannot establish identical bind values.
- Keep one completed operation record per call. Track in-flight work separately with limits. Proposed local limits are 4,096 events or 2 MiB in encoded payload estimates, whichever comes first, 512 shapes and 256 active spans per isolate. Bound each field, dictionary and typed queue separately. Evict oldest events and report sequence gaps, dropped counts, unknown shapes, active overflow and truncated fields. Measure real heap growth separately from payload estimates.
- Maintain bounded aggregates independently of ring eviction. Prefer exact counts and sums for all observed operations. Use declared histogram bounds for approximate quantiles, or exact nearest-rank quantiles for complete small captures. Always show sample size, coverage and method. When a histogram is used, report a bucket interval for a percentile and never a fabricated exact value. Do not use sampled tails to imply exact percentiles. Compute intervals before summing nested calls. Transaction time and child SQL time belong in separate totals.
- Register local-only VM methods once per instrumented isolate. Suggested methods are `ext.dblens.hello`, `ext.dblens.read` and `ext.dblens.summary`. Handshake returns protocol range, session generation, clock domain and capabilities. Page by `afterSeq` with hard limits such as 200 events and 128 KiB per response. Optional coalesced wakeups carry no record payload. No per-query VM messages.
- Reconnect by generation and per-isolate cursor. Suppress duplicates. Surface gaps when overwritten. Handle unsupported protocol majors, missing isolates, restarts, hot reload and disconnect. Use bounded polling with backoff. Do not expose SQL execution, file paths or release toggles through RPC.
- Export a local `.dblens.json` snapshot with header, safe dictionary, events, aggregates, completeness and policy. Validate types, finite ranges, maximum file size, nesting and supported versions before analysis. Treat imported text as untrusted. Never execute embedded SQL or HTML. CLI and panel must agree on the same fixture. File import is the fallback when live discovery is unavailable.

## 8. DevTools and analysis

Design for a developer who has five minutes to isolate a problem. Default to workload impact, with direct navigation from a finding to the recorded evidence. Avoid a single opaque performance score.

| View | Required workflow |
|---|---|
| Overview | Select session, time range, connection, isolate and workload. Show top cumulative calls, slowest tails, failures, row volume, frame overruns and missing data |
| Queries | Switch between grouped shapes and invocations. Sort, search, filter, freeze display, inspect an occurrence and jump to its parent. Distinguish frozen UI from stopped capture |
| Query detail | Show sanitized shape, source, timing boundary, rows, distribution, plan, related traces and possible fixes. Show why a field is unavailable |
| Timeline | Follow request, repository, mapping, statement, stream, handler and frame lanes. Use separate lanes for unrelated clocks. Show gaps and overlapping spans |
| Transactions and streams | Inspect commit/rollback, long writes, cursor consumption, subscriber lifetime, rerun rate and emissions per listener |
| Insights | Rank findings by observed impact, confidence and frequency. Show evidence, alternative explanations, trade-offs, suppression and verification |
| Compare | Load two safe sessions, flag unequal conditions and compare counts, row volume, P50/P95, elapsed action time and slow frames. Include regressions and improvements |

Virtualize long tables, debounce expensive recomputation, support light/dark themes, keyboard navigation and text equivalents for charts. Include empty, unsupported, loading, paused, lost-data, incompatible-version, disconnected and corrupt-file states. No data editor.

### Plan explorer

First support an **app-owned local probe**. Register a named, trusted single read query in the demo or host. Use the same executor and bindings in app memory to request `EXPLAIN QUERY PLAN` separately, outside timed work, when safe. Return only sanitized nodes. Prefer a local application action to trigger it. The panel may retrieve already captured plans. It must never submit SQL to the app. Do not retain arbitrary arguments for later replay.

A captured execution and a separate plan can differ if schema, statistics, bindings or connection change. Label provenance and freshness. Skip plans when the query is opaque, the driver cannot provide the correct context, or a transaction/stream callback would re-enter the driver. Reject multi-statement input, PRAGMAs, writes, schema changes and untrusted imports. Never run the original statement twice. Allow a user-provided sanitized plan for offline exploration, clearly labeled as supplied.

Preserve node ID, parent ID and sanitized detail. Parse known patterns conservatively by SQLite version. For unknown formats render safe text, suppress dependent rules and keep timings. A scan can be optimal for a small table or an ordered index. Suggest a candidate index only when query structure and known schema support it. Compare against existing indexes, collation, predicate selectivity, sort direction, write cost, migration cost and storage before recommending a test.

### Rule catalogue for 1.0

Each finding has a stable ID, version, evidence event IDs, measured impact, confidence, limitations, suggested experiment and a recheck. Confidence measures quality of evidence. Severity measures impact. Thresholds below are example starting points, configurable per workload. Require positive, negative and incomplete-data fixtures for every rule.

| ID | Evidence | Suggested experiment or suppression |
|---|---|---|
| Q01 | Call exceeds a configured latency budget or dominates cumulative duration | Compare plan, result volume and mapping separately. Separate cold opening from warm reads |
| Q02 | Repeated identical shape under one parent, e.g. 20 calls after a list read | Flag possible N+1. Test grouped retrieval or joins. Suppress expected loops. Never assert equal arguments |
| Q03 | Large result and few observed consumers, or repeated unbounded reads | Test projection and stable keyset pages. Exempt intentional exports |
| Q04 | Repeated costly scan or temporary ordering in a matching plan | Compare a relevant index and verify writes. A plan alone is informational |
| Q05 | Repeated individual writes or a long transaction overlapping other waits | Test bounded batches. Show overlap without claiming a lock |
| Q06 | Expensive search shape or deep offset | Test prefix search, appropriate text search or keyset paging while preserving semantics and locale |
| S01 | Bursts of watched executions or large emissions relative to measured writes | Compare transaction grouping and narrower watched projections. Show uncertainty if links are missing |
| S02 | Concurrent subscriptions or long-lived listeners after an explicit scope end | Check ownership, sharing and cancellation. Exempt intended app-wide listeners |
| A01 | Explicit synchronous mapping/filter span consumes frame budget | Test smaller DTOs or isolate transfer including copying cost |
| A02 | Repeated observed state changes and widget work during one action | Test selectors and narrower rebuilds. No inferred widget cost from state count |
| F01 | Over-budget build or raster phase overlaps recorded activity | Inspect CPU or rendering timeline. Show raster and UI causes separately |
| C01 | Equivalent run crosses a reviewed regression budget | Repeat matched runs and verify result equivalence before failing CI |

### Frames and BLoC

Collect Flutter frame timing via `SchedulerBinding.addTimingsCallback` and remove the callback on disposal. Use actual phase timestamps, never callback arrival time. Derive a frame budget from refresh rate when available, e.g. 16.67 ms at 60 Hz or 8.33 ms at 120 Hz. Record the assumed rate if unknown. Count build and raster overruns individually and deduplicate frames when reporting an overall count. Do not add build and raster durations to infer missed frames.

Use VM timeline timestamps where supported. Verify alignment between the recorder and Flutter frame timestamps with a controlled marker on each target. Report uncertainty and disable cross-clock overlay if not verified. Synthetic timelines must distinguish a long background query with smooth frames, short SQL followed by main-isolate mapping, and a raster-only slowdown.

Compose with the existing BlocObserver and forward supported lifecycle callbacks exactly once. Record event and state categories only from approved labels. Observer event arrival, handler completion and state changes are milestones. For precise handler duration and query parentage, instrument the handler body explicitly. Support Cubit without fabricating events. Cover concurrent, sequential, dropped and restarted events. The generic tracer supports any state library without an adapter.

## 9. Reproducible acceptance workload

**Issue feed, synthetic, no private data.** A local reference check used Python's SQLite 3.55.0 in memory. This is a verified SQL fixture only. No Dart, Flutter, device speed or package overhead was measured.

```sql
CREATE TABLE issue(
  id INTEGER PRIMARY KEY,
  team INTEGER NOT NULL,
  closed INTEGER NOT NULL,
  updated INTEGER NOT NULL,
  title TEXT NOT NULL
);

-- Insert i from 1 through 12000 inclusive in a transaction.
-- Values are (i, i % 4, i % 5 == 0 ? 1 : 0, floor(i / 10), 'Item ' + i).
-- The two lines above describe host code, not SQLite expressions.

SELECT id, updated, title FROM issue
WHERE team = 2 AND closed = 0
ORDER BY updated DESC, id DESC LIMIT 50;

CREATE INDEX issue_feed ON issue(team, closed, updated DESC, id DESC);

-- Subsequent pages use the last pair of the previous page.
SELECT id, updated, title FROM issue
WHERE team = 2 AND closed = 0 AND (updated, id) < (?, ?)
ORDER BY updated DESC, id DESC LIMIT 50;
```

Probe the first-page statement before and after creating the index. In the reference run SQLite reported `SCAN issue` with `USE TEMP B-TREE FOR ORDER BY`, then `SEARCH issue USING INDEX issue_feed`. Both runs returned 2,400 matching records across 48 pages. The 50th record had id 11754 and updated 1175. The concatenated pages matched the complete ordered list exactly, including ties. Keep data fixed during this test. Other SQLite versions can choose different plans, so use captured fixtures for exact parser assertions and compare ordered data on devices. Measure elapsed time separately.

**Additional scenarios.** Run (a) a 7,000-item offline catalog with stock updates, a repeated lookup per item and a paged projection, (b) a chat stream with multiple listeners and a transaction burst, (c) a Dart import job with an intentional rollback, (d) a server-style workload with overlapping async requests and (e) a CPU-heavy mapping operation after a fast query. Include an intentionally healthy control for each. Compare equivalent user-visible results. Do not equate loading one page with fully exporting all rows.

## 10. Verification and release gates

Treat these performance budgets as hypotheses to approve after baseline collection. Keep raw benchmark results out of source control unless synthetic and reviewed. Record device, thermal conditions when available, OS, SDKs, SQLite version, dataset, build mode, scenario and repetitions.

- **Driver parity.** Run the same operation sequence with no adapter, disabled, local and metrics-only capture. Assert equal results, callback order, error behavior, rollback state and side effects. Include reentrant sink failures, dual adapters, concurrent connections, partial batches, hot restart and long sessions.
- **Overhead.** Alternate baseline and monitored runs on the same device. Separate cold start from steady state. Begin with 5 warmups and 30 paired measured runs per scenario. Collect sufficient per-call counts for tails. Report median paired difference, spread and absolute µs alongside percentages. Initial targets for median workload slowdown are ≤1% off, ≤2% metrics and ≤5% normal local capture. Evaluate very short calls using batched operations and a separately calibrated noise floor. Report deep tracing and live-panel overhead separately. Never hide failed targets by changing the workload.
- **Resource limits.** Run at least 100,000 synthetic events and a 30-minute sustained workload with the panel connected, slow and disconnected. Verify bounded retained heap after warmup, no accumulating listeners, correct gap markers, small RPC pages and no backlog when the sink stalls. Measure app size and startup with and without the package.
- **CI comparison.** Use hard assertions for result equivalence, expected count reductions, privacy and schema compatibility. Fail timing budgets only on a controlled runner with matching metadata and sufficient data. An example policy flags P95 when both a 15% rise and a 5 ms increase persist across repeated runs with at least 100 observations per sample. Missing data is inconclusive, never a pass. Document budget exceptions with owner and expiry.
- **Proposed CLI.** `dblens validate run.dblens.json`, `dblens report run.dblens.json --format json` and `dblens compare before.dblens.json after.dblens.json --budget budgets.json`. Define exit 0 for valid/pass, 1 for regression, 2 for invalid input, 3 for insufficient or incompatible evidence. Default to no external calls.
- **Compatibility.** Test Android and iOS on physical phones in profile and release, plus debug integration. Include a lower-end Android phone. Verify standalone Dart VM with both Drift native and sqflite_common_ffi, live service in a development run and no-service export in an explicitly instrumented test run. Check a shipped Dart AOT example for privacy. Publish the actual tested host OS and SDK matrix. Do not infer Flutter desktop support from Dart VM success.
- **Package delivery.** Build the extension, run `devtools_extensions` validation, inspect `dart pub publish --dry-run` output, check dependency constraints and test clean consumers outside the workspace. Resolve license and name availability, document data handling and unsupported combinations, and provide minimal examples and migration notes. Test without network access after dependency installation. Publishing is a separate owner action.

## 11. Agent execution plan

Each milestone starts from the checked-in state and ends with a reviewable change, runnable example, tests and a short evidence entry here. Keep required scope intact when a hook is unavailable. Record the gap and a fallback. Mark physical-device gates pending until actual device results exist.

| Milestone | Deliverable | Evidence required to exit |
|---|---|---|
| M0 · Feasibility | Resolve SDK and adapter ranges. Build disposable development probes for timing, direct sqflite callbacks, background Drift, VM discovery, clock alignment and shipping guards | Record actual versions, commands, observations, unavailable fields, platform gaps and recommended API boundaries. No stable API yet |
| M1 · First complete workflow | One traced feed load through Drift and raw sqflite, bounded capture, safe session, minimal CLI report and one real DevTools queries table | Both drivers produce comparable counts, trace links and real error records. Standalone Dart sample works without Flutter dependency. Protect release from local endpoints now |
| M2 · Driver coverage | Transactions, batches, cursors, nested work, stream lifecycle, safe shape normalization, multi-isolate reconnect | Parity, stress, gaps, privacy and failure-injection tests pass |
| M3 · Cost and advisor | Query details, app-owned plan probes, grouping, SQL rules, comparison and CLI budgets | Issue-feed fixture, negative controls and matching CLI/UI rule output |
| M4 · Full tracing | Flutter frames, application milestones, optional BLoC, stream and transaction views, timeline and remaining rules | Controlled slow SQL, mapping and raster examples yield distinct diagnoses. Unknown clock alignment degrades safely |
| M5 · Shipped monitoring | Bounded metrics DTOs, dual opt-in, host sink, lifecycle, consent withdrawal and release example | Actual release builds pass canary, overhead, no-service and stalled-sink tests |
| M6 · 1.0 review | Platform matrix, benchmarks, examples, accessibility, supported feature list, packaging and docs | Every required gate has evidence. No unverified capability marketed as supported |

After 1.0, validate Flutter desktop operating systems independently. For Flutter web, separately investigate browser database drivers, browser profiling and alternate transport. Consider a native statement adapter or OpenTelemetry exporter only after measuring demand and maintenance cost.

### Copy into Claude Code or Codex for the first working session

> Read this entire project specification and the repository instructions. Work on M0 only. Inspect existing files first and preserve unrelated changes. Summarize confirmed scope, assumptions and the riskiest integration points. Verify the current stable Dart, Flutter, Drift, sqflite_common, sqflite, sqflite_common_ffi and DevTools APIs against their official sources and resolved packages. Use a Dart pub workspace without Melos. Implement the smallest runnable probes that answer the M0 questions using synthetic data. Keep tests for successful probes. Do not scaffold all packages, publish artifacts, upload data or use private application databases. Run available checks and record commands, SDK versions, measured results and untested targets in this document. If a device or tool is missing, complete independent checks and mark the gap. Finish with the proposed M1 change set and decisions that need review. Never treat examples in the brief as already implemented APIs.

For later sessions, replace M0 with the next approved milestone and its exit criteria. Ask the agent to run formatting, analysis, unit tests, relevant integration tests and a clean consumer check. Review the diff and the evidence before expanding scope.

### Decisions to review

| Decision | Proposed position | What would change it |
|---|---|---|
| Release detail | Operation category plus optional registered workload ID | Need to diagnose a specific query in the field. Prefer explicit static query IDs over collecting SQL |
| Developer integration | Basic monitoring at database construction. Explicit spans for deep attribution | A public driver hook proves accurate additional automatic attribution |
| Plan retrieval | Local application probe and imported safe plans | A verified driver hook supports an equally safe, reliable plan on the original connection |
| Publishing | Separate, opt-in adapters and one shared extension, open-source distribution proposed | Maintainer preference, package-name availability and license decision |

**Evidence log at draft time.** SQL fixture verified locally. M0 through M6 remain open. No Dart package, Flutter extension or phone benchmark has been built or tested. The initial release estimate should follow M0.

## 12. Primary references

Recheck documentation and source for the versions actually resolved. These links describe platform capabilities. The product policies, API sketches, thresholds and release gates above are design proposals.

- [Dart pub workspaces](https://dart.dev/tools/pub/workspaces) and [publishing packages](https://dart.dev/tools/pub/publishing)
- [Flutter DevTools extension authoring](https://docs.flutter.dev/tools/devtools/custom-tool) and [devtools_extensions](https://pub.dev/packages/devtools_extensions)
- [Dart per-isolate service extensions](https://api.dart.dev/dart-developer/registerExtension.html) and [timeline clock](https://api.dart.dev/dart-developer/Timeline/now.html)
- [Flutter build modes](https://docs.flutter.dev/testing/build-modes), [performance view](https://docs.flutter.dev/tools/devtools/performance), [frame callbacks](https://api.flutter.dev/flutter/scheduler/SchedulerBinding/addTimingsCallback.html) and [timestamp semantics](https://api.flutter.dev/flutter/dart-ui/FrameTiming/timestampInMicroseconds.html)
- [Drift tracing](https://drift.simonbinder.eu/examples/tracing/), [isolates](https://drift.simonbinder.eu/isolates/), [reactive streams](https://drift.simonbinder.eu/dart_api/streams/) and [existing inspector](https://drift.simonbinder.eu/tools/devtools/)
- [sqflite](https://pub.dev/packages/sqflite), [shared API](https://pub.dev/packages/sqflite_common), [database contract](https://pub.dev/documentation/sqflite_common/latest/sqlite_api/Database-class.html) and [batch semantics](https://pub.dev/documentation/sqflite_common/latest/sqlite_api/Batch-class.html)
- [SQLite plan interpretation](https://sqlite.org/eqp.html), [EXPLAIN behavior](https://sqlite.org/lang_explain.html), [statement counters](https://www.sqlite.org/c3ref/c_stmtstatus_counter.html) and [row-value pagination](https://www.sqlite.org/rowvalue.html)
- [BlocObserver API](https://pub.dev/documentation/bloc/latest/bloc/BlocObserver-class.html) and [OWASP logging guidance](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html)

