---
title: What a timing means
description: Every duration names its interception boundary. Summed time is not wall time.
---

Every duration in tracelens names its **interception boundary**. An adapter
measures from immediately before it hands the call to the driver until the
result or error comes back. Depending on where the adapter sits, that time
can include queueing, isolate or platform-channel transport, SQLite work and
row materialization. tracelens never splits it into phases it did not
measure.

| Signal | Source | How to read it |
|---|---|---|
| Count, failures, elapsed µs | Timed adapter call | Includes driver overhead |
| Returned / affected rows | Result length, update/delete count, cursor consumption | `null` when unknown. Insert IDs are not affected counts. Returned rows are not visited rows |
| Total time, tail latency | Grouped by adapter, database alias and shape | Summed durations can exceed wall time |
| Scan / index / temp sort | Separate `EXPLAIN QUERY PLAN` probe | Strategy only, with no numeric cost |
| Mapping and other app work | Your own spans | Never inferred from adapter timing |

## Overlap

In a 100 ms action, two database calls run over [10, 60) ms and [30, 70) ms.
tracelens reports:

- **90 ms** of summed call time
- **60 ms** with at least one call in flight
- **40 ms** outside any call

It does **not** label the 40 ms as "CPU time" or the 60 ms as "blocked UI".
Exclusive time is the parent's duration minus the union of its direct
children, clipped to the parent. When events are missing, exact breakdowns
are suppressed.

## Percentiles

Percentiles come from histograms and are shown as bucket intervals, never as
made-up exact values.

## By driver

| Setup | The measured time includes |
|---|---|
| Drift, background executor | Isolate hop, SQLite work, row materialization |
| Drift, same isolate (`NativeDatabase.memory()`) | SQLite work and row materialization |
| sqflite on Android/iOS | Platform channel and native SQLite work |
| `sqflite_common_ffi` | Isolate hop, unless you use the no-isolate factory |
