# DevTools extension

Designed for a developer who has five minutes to isolate a problem. The
default view sorts by workload impact, every finding links to its evidence,
and there is no single opaque "performance score".

## Packaging

- Source lives in `tools/devtools_extension` (a Flutter web app built with
  `devtools_extensions` 0.6, created with `flutter create --platforms=web`).
- `tool/build_devtools_extension.sh` builds it into
  `packages/tracelens/extension/devtools/build` and runs
  `devtools_extensions validate`. `config.yaml` sits next to `build`
  (`requiresConnection: false`, so imports work offline). There is **one
  tab**, no matter how many adapters are installed.
- The build (~44 MB, about 15 MB compressed, mostly CanvasKit) is generated:
  it is ignored by git and included in the published core package through
  the root `.pubignore`. CI builds and validates it on every run.
- Discovery was checked live with Drift and tracelens adapters installed
  (DevTools lists `package:tracelens` next to Drift's own extension).

## Live protocol (VM bridge, protocol 2)

| Method | Returns |
|---|---|
| `ext.tracelens.hello` | Protocol range, tool version, sessions in the isolate |
| `ext.tracelens.read` | Up to 200 events / 128 KiB after `afterSeq`, `more`, `gap`, `generation` |
| `ext.tracelens.state` | The session in `.tracelens.json` form **without events**, plus `firstSeq`/`lastSeq`/`generation` |
| `ext.tracelens.summary` | Summary rows and dictionaries (used by tools that do not need events) |

The panel polls every second: new events by `afterSeq`, then `state`. It
assembles the document and validates it with `SessionSnapshot.fromJson`,
the same path as an imported file, so live and imported views cannot
diverge. It keeps at most 20,000 events and counts what it dropped, and it
reports events the app evicted before they were read. A changed
`generation` (`clear()`/`stop()`) restarts the mirror.

## 1.0 views

Status after M4: Findings, Queries, Query detail (with captured plans),
Timeline and Import are implemented. Findings come from the same `analyzeSql`
as `tracelens findings`.


| View | Workflow |
|---|---|
| Queries | Switch between grouped shapes and individual calls. Sort, search, filter, freeze, and jump to the parent trace. Make clear the difference between a frozen view and stopped capture |
| Query detail | Sanitized shape, timing boundary, rows, distribution, plan (if probed), related traces, findings. Explain why a field is unavailable |
| Timeline | Trace, span, DB-call and stream lanes. Shows gaps and overlap. Uses separate lanes for unrelated clocks |
| Findings | Q01–Q04, ranked by observed impact, each with evidence, confidence, limitations and a suggested experiment |
| Import | Load a `.tracelens.json` file when no live connection is available |

States to design for: empty, unsupported, loading, paused, lost data,
incompatible version, disconnected, corrupt file. Tables are virtualized, with
keyboard navigation, light/dark themes and text equivalents for charts. There
is **no data editor and no SQL console.**

## Plan probe (M4)

The **application** registers a named, trusted read query and asks for
`EXPLAIN QUERY PLAN` on the same executor, outside timed work. The panel can
read plans that were already captured, but it **never sends SQL to the app**.
Multi-statement input, PRAGMAs, writes and schema changes are rejected. Plans
are labeled with when and where they were captured, because schema, statistics
or bindings can change.

## 1.0 rules

| ID | Evidence | Suggested experiment |
|---|---|---|
| Q01 | Call exceeds a latency budget or dominates total time | Compare plan, result volume and mapping separately. Separate cold open from warm reads |
| Q02 | Same shape repeated under one parent (possible N+1) | Test a grouped query or join. Suppress expected loops. Never claim the arguments were equal |
| Q03 | Large result with few consumers, or repeated unbounded reads | Test projection and keyset paging. Exempt intentional exports |
| Q04 | Repeated scan or temp B-tree sort in a matching plan | Test a relevant index and check write cost. A plan alone is informational |

Every rule has a stable ID, a version, evidence event IDs, measured impact,
confidence, limitations and a recheck step. Each rule has positive, negative
and incomplete-data fixtures.
