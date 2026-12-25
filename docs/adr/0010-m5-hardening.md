# ADR 0010: M5, 1.0 hardening

- **Status:** Accepted (approved by the maintainer on 2026-12-25, with the recommendations below)
- **Date:** 2026-12-24

## What M5 delivered

- **`benchmarks/tracelens_bench`** (unpublished, created with
  `dart create -t console`):
  - `bin/overhead.dart`: paired ABBA benchmark.
    - 5 warm-ups and 30 measured pairs.
    - Reports the median paired difference, IQR and µs per call.
    - A noise row on every workload compares two baselines.
    - Four drivers, three workloads, and the variants baseline, off and
      local.
  - `bin/soak.dart`: sustained churn with a simulated panel, memory samples
    and pass/fail checks (it exits 1 on failure).
  - `tool/profile_hot_path.dart`: a breakdown of the cost per call.
  - Tests cover the harness, every driver × variant × workload once, and a
    20-second soak smoke in CI.
- **Capture cost reductions** (with the same behavior and privacy):
  - Core: labels that passed validation are remembered (at most 4096), and
    end attributes merge into the start map.
  - `tracelens_sql`: `SqlSanitizer` remembers SQL that is identical to its
    own shape (at most 256). Every key in that cache is already a shape
    text, so the privacy rule of no raw SQL as a cache key holds. A test
    checks that SQL with literals or comments is never remembered.
  - Recording one cached statement fell from about 4 µs to about 0.7 µs in
    isolation.
- **Flutter example:**
  - **Load feed** now has the label N+1 and captures plans with
    `PlanProbe`.
  - **Measure overhead** runs the paired method on the device.
- **Docs:**
  - New `docs/performance.md`.
  - README status set to "1.0 candidate"; architecture limits confirmed;
    privacy note on the sanitizer cache; changelogs.
- **CI:** `benchmarks/*/` is in the test loop, plus a soak smoke step.

## Evidence

Environment: Dart 3.14.3, Flutter 3.50.3, macOS 27.2.1, Apple Silicon
(8 cores), Android emulator Pixel 9 Pro API 35 (arm64).

| Gate | Result |
|---|---|
| Capture off ≤1% | **Met within noise.** −1.2% to 6.2% median in AOT, at most 0.7 µs per call; the noise rows spread −3.5% to 5.4% |
| Local capture ≤5% median | **Not met on desktop micro-workloads**: 9–303% (1.7–5.5 µs per call, AOT). **Met on the Android emulator, profile mode**: −0.4%, 1.5%, 3.3% over three runs of 99 calls (about 460 µs per call) |
| 100k-event / 30-minute soak | **Passed, all 10 checks** (AOT, 30 min, 80 ticks/s): 146,002 events, retained events and bytes in bounds at every sample, 512 shapes / 514 groups, overflow counted, RSS 15–32 MiB with no growth, panel reader 144k events + 1 reported gap, export re-imports |
| Live check, Android debug | Findings (Q02, Q04), Queries and Timeline live from the emulator through DevTools 2.61.0 |
| Live check, Android profile | Findings (Q01 ×2, Q04) live after 13k operations, with an eviction notice and incomplete marker shown |
| Release guard | Profile APK has the bridge, release APK has 0 occurrences; the release APK on the emulator shows "off (Local capture is disabled in release/product builds.)"; the clean consumer's AOT exe refuses capture |
| Publish dry-run | All 5 packages validate. Only warning: files modified in git (uncommitted work). `tracelens` is 15 MB compressed because of the DevTools web build |
| Checks | `dart format`, `flutter analyze --fatal-infos`: clean. Tests: core 39, cli 8, drift 7, sqflite 13, sql 81, extension 20, dart example 2, flutter example 1, bench 6. Lowest direct dependencies: analyze and package tests pass. Clean consumer OK. Extension validation OK |

The ≤5% target was not met for in-process SQLite calls that cost a few µs.
The workload was not changed to hide this. Both numbers are published in
`docs/performance.md`, and the claim we make is absolute: 2–6 µs per call.

## Decisions (accepted 2026-12-25)

1. **Absolute-cost framing for 1.0.** Docs claim about 2–6 µs per captured
   call (desktop, AOT or JIT) and show the percentage only next to the call
   cost it was measured against. The ≤5% target is reported as met for
   typical Flutter setups (background isolate, emulator profile run) and not
   met for in-process micro-workloads. Further optimization (the async
   wrapper, sanitizing SQL with literals) is post-1.0 work, not a release
   blocker.
2. **Keep the limits:** 4,096 events, about 2 MiB, 512 groups, 512 shapes
   per isolate. The soak showed them holding with stable memory.
3. **Ship the extension inside `tracelens`** (15 MB compressed, well under
   pub.dev's 100 MB limit). Splitting it into its own package can be
   revisited after 1.0 if size becomes a complaint.
4. **Version 1.0.0** for all five packages. The 1.0 scope (ADR 0002) is a
   development-time profiler; every M5 gate has evidence, and the untested
   targets below are listed in the README and docs instead of holding the
   version back. The API follows semantic versioning from here: breaking
   changes need 2.0. Publishing stays a maintainer action.

## Not tested

- Physical Android and iOS devices; iOS in general, including the live
  panel.
- Frame timings with the panel open.
- Mobile `sqflite` (platform channel) overhead on a device. Only drift_flutter
  was measured on the emulator.
- Windows and Linux hosts (CI runs Linux tests only).
