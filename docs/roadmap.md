# Roadmap

Maintainer document. Do not link to it from public text (see AGENTS.md).

1.0 is a **lean, development-time profiler** for Dart and Flutter apps that use
Drift or sqflite (see [ADR 0002](adr/0002-lean-1.0-scope.md)). Each milestone
ends with a reviewable change, a runnable example, tests and an evidence entry.

| Milestone | Deliverable | Exit evidence | Status |
|---|---|---|---|
| **M0 Feasibility** | Throwaway probes: Drift `QueryInterceptor` on a background executor; `sqflite_common` logger vs decorator; VM `registerExtension` paging; release-mode guard | Findings in [ADR 0005](adr/0005-m0-findings.md) | Done on Dart VM (macOS); Flutter device checks pending |
| **M1 Skeleton + first trace** | Workspace; core (trace/span API, zone context, ring buffer, export); `tracelens_sql` sanitizer v1; Drift adapter; CLI `validate`/`report`; Dart example without Flutter | CI green; privacy canaries pass; release guard tested | Done ([ADR 0006](adr/0006-m1-implementation.md)); physical devices pending |
| **M2 sqflite + coverage** | sqflite adapter (transactions, batches, cursors); Drift watch-stream observer; isolate context tokens | Driver parity tests: same results, errors and rollbacks with and without adapter | Done locally on Dart VM ([ADR 0007](adr/0007-m2-implementation.md)); mobile `sqflite` on device and `drift_sqflite` app pending |
| **M3 DevTools** | Queries table, query detail, simple timeline, file import | Live on Android/iOS (debug and profile) and Dart VM; import matches CLI output | Dart VM live check and import/CLI parity done ([ADR 0008](adr/0008-m3-devtools-extension.md)); Android emulator live (debug, profile) done in M5; iOS Simulator live (debug) done ([ADR 0011](adr/0011-ios-simulator-validation.md)); iOS profile and physical devices pending (the Simulator cannot run profile builds) |
| **M4 Rules + plans** | App-owned plan probe; rules Q01–Q04; issue-feed fixture | CLI and panel produce identical findings on fixtures | Done on the issue-feed fixture and rule fixtures ([ADR 0009](adr/0009-m4-rules-and-plans.md)) |
| **M5 1.0 hardening** | Overhead benchmarks (target ≤5% median slowdown with local capture), 100k-event / 30-minute soak, docs, `dart pub publish --dry-run` | Every gate has evidence. Publishing is a separate maintainer action | Done ([ADR 0010](adr/0010-m5-hardening.md)): off ≈0; local 2–6 µs/call (≤5% met on the Android emulator, not on desktop micro-workloads); soak passed; dry-runs validate. iOS Simulator checked in debug only ([ADR 0011](adr/0011-ios-simulator-validation.md)); physical devices and iOS profile pending |

## Public text, 2026-12-29

Public text no longer uses milestone IDs or links to this roadmap, the ADRs or
the archived spec. This follows the convention of the headwater repository.

- `tool/check_public_text.dart` scans READMEs, CHANGELOGs, COMPATIBILITY.md,
  pubspec descriptions, site pages and the code in `lib/`, `bin/`,
  `example/` and `examples/`. `docs/` and `probes/` are exempt. It checks its
  own patterns first, and checks that the site's compatibility page matches
  COMPATIBILITY.md. CI runs it in the `latest` job.
- The 1.0.0 CHANGELOGs are now feature lists. pub.dev shows the old text until
  the next release.
- New `COMPATIBILITY.md` and site page say where each package was tested.
  It replaces the README's link to this roadmap.
- CLI exit code 1 is now described as reserved, without naming a future command.
  The code itself is unchanged.

## After 1.0

- Session **compare** and CI regression budgets
- Flutter **frame timing** overlay (`tracelens_flutter`)
- Optional **BLoC** integration
- **Opt-in aggregate metrics for shipped apps** (dual opt-in, host-owned sink;
  design in [archive/original-spec.md](archive/original-spec.md) §5)
- Non-database modules, e.g. `tracelens_http`
- Validation on Flutter desktop and web
- OpenTelemetry exporter, if there is demand

## Reference workload (issue feed)

A synthetic `issue` table with 12,000 rows, queried for the first page of open
team-2 issues ordered by `updated DESC, id DESC`. Before the index, SQLite
reports `SCAN issue` + `USE TEMP B-TREE FOR ORDER BY`. After
`CREATE INDEX issue_feed ON issue(team, closed, updated DESC, id DESC)`, it
reports `SEARCH issue USING INDEX issue_feed`. Keyset pagination returns all
2,400 matching rows across 48 pages. The full SQL is in
[archive/original-spec.md](archive/original-spec.md) §9.
