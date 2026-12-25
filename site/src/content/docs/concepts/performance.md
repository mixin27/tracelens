---
title: Performance cost
description: What capture costs, how it was measured, and what was not measured.
---

## Summary

- **Capture off** (adapter installed, lens disabled): no measurable cost.
- **Local capture**: about **2–6 µs per database call** on an Apple Silicon
  laptop, in JIT or AOT. That is a fixed amount of extra CPU work per call,
  not a percentage.
  - Calls that already take hundreds of µs (Flutter's background database on
    Android) see a few percent: **−0.4%, 1.5% and 3.3%** median slowdown in
    three profile runs on an Android 15 emulator.
  - Very short calls (in-memory SQLite on the same isolate, 2–20 µs each) see
    10–300% slowdowns, because the cost per call is fixed.
- **Memory is bounded.** A 30-minute soak with continuous churn stayed within
  every limit, with stable memory.

## Method

The benchmark in `benchmarks/tracelens_bench` compares two databases with the
same synthetic data (12,000 issues), one plain and one monitored:

- runs alternate (ABBA), with 5 warm-ups and 30 measured pairs
- it reports the median paired difference, its spread, and µs per call
- a second baseline gives the noise floor for every workload
- four drivers: Drift in memory, sqflite FFI, Drift on a background isolate,
  sqflite FFI with its isolate
- three workloads: a feed (first page, lookups, keyset pages), 500 point
  lookups, and 200 inserts in a transaction

On a device, the Flutter example's **Measure overhead** button runs the same
paired method. Use profile mode.

## Desktop results (AOT, macOS, Apple Silicon)

Median slowdown with local capture, and the extra µs per call:

| Driver | feed | point | writes |
|---|---|---|---|
| Drift, in memory | 33.0% (4.1 µs) | 83.6% (1.7 µs) | 303% (2.4 µs) |
| sqflite FFI, no isolate | 22.4% (5.5 µs) | 16.9% (2.1 µs) | 51.4% (2.7 µs) |
| Drift, background isolate | 12.9% (5.2 µs) | 15.4% (3.5 µs) | 22.2% (3.7 µs) |
| sqflite FFI, isolate | 12.9% (4.5 µs) | 9.1% (1.9 µs) | 28.7% (3.6 µs) |

## Android emulator (profile mode)

| Run | Plain | Monitored | Median slowdown |
|---|---|---|---|
| 1 | 47.44 ms | 48.44 ms | −0.4% |
| 2 | 45.77 ms | 46.60 ms | 1.5% |
| 3 | 44.57 ms | 45.48 ms | 3.3% |

Each run is 99 calls, about 460 µs per call, through `drift_flutter`'s
background connection. An emulator is not a phone; physical devices are not
measured yet.

## Soak (30 minutes, AOT)

146,002 events with a polling panel and continuous new shapes and spans:
retained events and bytes stayed within limits at every sample, overflow was
counted, memory stayed between 15 and 32 MiB with no growth, the reader saw
every event or a reported gap, and the export re-imports.

## Keep in mind

- Keep the DevTools tab frozen or closed while measuring frame timings.
- Not measured yet: physical devices, iOS, frame timings with the tab open,
  mobile sqflite through the platform channel.

Run it yourself:

```bash
cd benchmarks/tracelens_bench
dart run bin/overhead.dart --json overhead.json
dart run bin/soak.dart --minutes 30
```
