# Performance

What tracelens costs, how it was measured, and what was not measured. The
numbers come from synthetic data on the machines listed. They are evidence
for the 1.0 decision, not guarantees for your app.

## Summary

- **Capture off** (adapter installed, `TraceLens.off()`): no measurable
  cost. Paired medians stay within the noise floor of the same machine
  (about ±3%; at most 0.05 µs per call in AOT on macOS).
- **Local capture**: about **2–6 µs per database call** on an Apple Silicon
  laptop (JIT or AOT). That much CPU work is added to each call.
  - Calls that already cost hundreds of µs (Flutter's background
    connection on Android) see a few percent: −0.4%, 1.5% and 3.3%
    medians in three profile runs on the emulator, against a 5% target.
  - Extremely short calls (in-memory SQLite on the same isolate, 2–20 µs
    each) see 10–330% slowdowns. This is expected: the overhead is
    absolute, not proportional.
- **Bounded memory**: the event buffer, groups and dictionaries stayed
  within their limits through a 30-minute soak with continuous churn and a
  polling panel. See "Soak".

## Method

- Benchmark: `benchmarks/tracelens_bench/bin/overhead.dart`.
  - Baseline and monitored databases hold the same synthetic data
    (12,000 issues, two labels each).
  - Runs alternate in ABBA order, with 5 warm-ups and then 30 measured
    pairs.
  - It reports the median paired difference, its interquartile range, and
    the absolute difference per call.
  - Each workload also runs against a second baseline, which gives the
    noise floor.
- Workloads:
  - **feed**: first page, 50 indexed lookups, a grouped query, 48 keyset
    pages, inside spans. 100 calls.
  - **point**: 500 primary-key lookups.
  - **writes**: 200 inserts and a delete in one transaction.
- Drivers:
  - Drift in memory, on the calling isolate.
  - sqflite FFI without an isolate, on a temporary file.
  - Drift `createInBackground` (the usual Flutter setup).
  - sqflite FFI with its worker isolate.
- Variants: baseline (no tracelens code), off (adapter with a disabled
  lens), local (default limits, no VM service registration).
- On device: the Flutter example's **Measure overhead** action runs the
  same paired method in the app. It compares drift_flutter's background
  database with and without the interceptor, over 99 indexed calls per run.
  Use profile mode.

Run it yourself:

```bash
cd benchmarks/tracelens_bench
dart run bin/overhead.dart --json overhead.json           # JIT
dart build cli -t bin/overhead.dart && build/cli/*/bundle/bin/overhead   # AOT
```

## Results

### macOS 27.2.1, Apple Silicon (8 cores), Dart 3.14.3, AOT

Median paired slowdown and the median added µs per call, with local
capture:

| Driver | feed | point | writes |
|---|---|---|---|
| Drift, in memory | 33.0% (4.1 µs) | 83.6% (1.7 µs) | 303% (2.4 µs) |
| sqflite FFI, no isolate | 22.4% (5.5 µs) | 16.9% (2.1 µs) | 51.4% (2.7 µs) |
| Drift, background isolate | 12.9% (5.2 µs) | 15.4% (3.5 µs) | 22.2% (3.7 µs) |
| sqflite FFI, isolate | 12.9% (4.5 µs) | 9.1% (1.9 µs) | 28.7% (3.6 µs) |

- Capture off: −1.2% to 6.2% median, at most 0.7 µs per call. Most cells
  sit inside the noise-floor spread.
- JIT results are similar: 2.0–6.3 µs per call.

### Android 15 emulator (Pixel 9 Pro image, arm64), Flutter 3.50.3, profile mode

| Run | Baseline per run | Monitored per run | Median slowdown |
|---|---|---|---|
| 1 | 47.44 ms | 48.44 ms | −0.4% |
| 2 | 45.77 ms | 46.60 ms | 1.5% |
| 3 | 44.57 ms | 45.48 ms | 3.3% |

- Each run is 99 calls, about 460 µs per call through drift_flutter's
  background connection.
- An emulator on a laptop is not a phone. Physical devices are still
  pending.

### iOS Simulator (iPhone 18 Pro Max, iOS 27.0), Flutter 3.50.3, debug mode only

The iOS Simulator runs only debug builds. `flutter run --profile` reports
"Profile mode is not supported", and `flutter build ios --profile|--release
--simulator` refuses with "… mode is not supported for simulators". So
these numbers come from a JIT debug build. They are **indicative only** and
cannot be compared with the profile rows above.

| Run | Baseline per run | Monitored per run | Median slowdown | Added per call |
|---|---|---|---|---|
| 1 | 10.74 ms | 11.66 ms | 16.2% | 14.6 µs |
| 2 | 9.31 ms | 9.65 ms | 18.7% | 15.5 µs |
| 3 | 8.87 ms | 9.82 ms | 9.7% | 8.9 µs |
| 4 | 9.20 ms | 9.64 ms | 7.4% | 6.4 µs |
| 5 | 9.53 ms | 10.33 ms | 5.1% | 6.1 µs |

- Each run is 30 ABBA pairs of 99 calls. On the simulator a call costs
  about 95 µs through drift_flutter's background connection, about five
  times faster than on the Android emulator. So the same absolute cost
  shows up as a larger percentage.
- The cost falls across runs (from about 15 to 6 µs per call) as the JIT
  warms up, and ends close to the desktop range.
- Host: macOS 27.2.1, Apple M1 Pro, Xcode 27.0 (27A266a).
- Profile-mode numbers on iOS need a physical device (still pending).

### Where the time goes (local capture)

Measured with `tool/profile_hot_path.dart`:

- Recording one statement costs about 0.7 µs when its SQL is cached (see
  below).
- Sanitizing costs about 0.8 µs for a 40-character statement, and grows
  with length. This applies to statements that contain literals.
- The rest is the event, its attributes and the asynchronous wrapper
  around the driver call.

Two optimizations landed in M5:

- **Validated labels are remembered** (at most 4096). The regex check used
  to run about ten times per call.
- **SQL that is identical to its own shape is remembered** (at most 256).
  Such SQL has no literals, comments or extra whitespace, so its text
  carries no data: every key in this cache is also a shape text. SQL with
  literals is never cached (see [privacy.md](privacy.md)).

### Live panel

- The panel's in-app cost is one `read` page loop plus one `state` per
  second.
- In the soak smoke at 2,000 events/s, the slowest poll took 27 ms on the
  app isolate: 120k events, pages up to 48 KB, state up to 96 KB.
- At realistic rates it is far smaller. Keep the panel frozen or closed
  while measuring frame timings.

## Soak

`benchmarks/tracelens_bench/bin/soak.dart` produces traced Drift work at a
steady rate:

- reads, a write, a new SQL alias and a new span name on every tick, so
  shapes and groups exceed their limits
- a simulated panel that reads pages and state every second
- memory samples throughout

At the end it checks:

- at least 100k events produced
- retained events ≤ 4,096 and retained bytes ≤ 2 MiB at every sample
- groups ≤ 512 (+ overflow) and shapes ≤ 512
- overflow counted, not silent
- no leaked spans
- RSS growth after the first quarter < 32 MiB
- the reader saw every event or a reported gap
- the export re-imports

### Result: 30 minutes, AOT, macOS (2026-12-24)

`soak --minutes 30 --rate 80`: **all 10 checks passed**.

| Measure | Value |
|---|---|
| Events produced | 146,002 (139,904 evicted and counted) |
| Retained at the end | 4,096 events, 1.03 MB (limit about 2 MiB) |
| Groups / shapes | 514 (512 + overflow groups) / 512 |
| Overflow counted | 29,904 group overflows, 14,946 dictionary refusals |
| Active-span overflow | 0 |
| RSS | 15.3–32.0 MiB across 60 samples; 25.2 MiB at the end, 5.1 MiB below the first-quarter reading |
| Panel reader | 144,000 events read, 1 reported gap; pages up to 21.6 KB, state up to 96 KB; slowest poll 25.9 ms |
| Export | 1.09 MB, re-imports; rules ran in 2.4 ms |

An earlier run in the same session stopped at 19.5 minutes when the session
ended, with no failures up to that point (95,770 events, RSS 17–25 MiB).

The slowest poll comes from encoding `state`, which is about 96 KB with full
dictionaries. Polling once per second, it costs at most about 2.6% of one
core, and most polls take far less time.

## Not measured

- Physical Android and iOS devices. On iOS only the Simulator was checked,
  and only in debug mode (see above): there are no iOS profile or release
  measurements.
- Frame timings (jank) with the panel open.
- Isolates other than the UI isolate on device.
- Very large rows or result sets. Row contents are never captured, so the
  cost per row is zero, but the cost of materializing results was not
  separated.
