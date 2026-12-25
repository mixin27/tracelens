---
title: Watch streams
description: Record stream subscriptions and emissions, including Drift watch queries.
---

## Drift watch queries

```dart
final feed = (db.select(db.issues)..limit(50)).watchTraced(lens, 'feed.items');
```

`watchTraced` wraps `watch()` with `TraceLens.observeStream`:

- each listener gets a `stream.subscription` span, from listen to cancel or
  done, with emission and pause counts
- each result list gets a `stream.emission` event with its row count
- re-run selects are recorded by the interceptor as separate `db.call` events

Emissions are **not** linked to a particular query execution, because Drift
does not expose that link. Subscription, emission and execution are different
events.

## Any stream

```dart
final observed = lens.observeStream('search.results', results,
    itemCount: (list) => list.length);
```

`observeStream` wraps without subscribing, keeps `isBroadcast`, adds no hidden
subscription, and returns the source unchanged when the lens is off.
