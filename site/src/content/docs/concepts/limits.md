---
title: Limits and data loss
description: The bounded buffer, what is evicted, and how loss is reported.
---

Each isolate keeps a bounded buffer, so tracelens never grows without limit
in a long session.

| Limit | Default | When exceeded |
|---|---|---|
| Retained events | 4,096 | The oldest events are evicted |
| Retained bytes | about 2 MiB | The oldest events are evicted |
| Aggregate groups | 512 | Further groups fold into an overflow group |
| Spans in flight | 256 | Further spans are not recorded |
| Dictionary entries (shapes, plans) | 512 | Further entries are refused |
| String attribute length | 256 | Truncated |

Change them with [`LocalConfig`](/reference/config/).

## Loss is always reported

Every session carries **completeness** counters: dropped events, active-span
overflow, group overflow, dictionary overflow, truncated fields and invalid
labels. The DevTools tab shows a banner when events were evicted before it
read them, and marks views that need complete data as incomplete. Rules lower
their confidence instead of guessing.

## Aggregates stay exact

Counts, sums and histograms are kept apart from the event buffer, so totals
stay exact after eviction. Only per-event detail (the timeline, evidence
lists) is lost.
