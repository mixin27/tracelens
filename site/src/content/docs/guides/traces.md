---
title: Traces and spans
description: Name the operations you care about so database calls are attributed to them.
---

A **trace** is one operation you care about, such as loading a feed or
importing a batch. Spans nest inside it, and database calls made inside a span
become its children.

```dart
final items = await lens.trace('feed.load', () async {
  final rows = await repository.fetchPage();        // db.call events under feed.load
  return lens.traceSync('feed.map', () => rows.map(Item.from).toList());
});
```

| Method | Use |
|---|---|
| `lens.trace(name, () async {...})` | Asynchronous work. Context follows `await`s through zone values |
| `lens.traceSync(name, () {...})` | Synchronous work, such as mapping rows to models |
| `lens.instant(kind, name: ...)` | A zero-duration marker |
| `lens.observeStream(name, stream)` | A stream's subscriptions and emissions. See [Watch streams](/guides/streams/) |

Results and exceptions pass through unchanged. When the lens is off,
`trace` and `traceSync` call the body directly.

## Names are code constants

Trace and span names must be **constants written by a developer**, like
`feed.load` or `sync.page`. They may use letters, digits and `_ . : -`, up to
96 characters. A name that does not match is recorded as `invalid-label` and
counted, so a user ID or an email address can never become a label.

```dart
lens.trace('feed.load', ...);          // good
lens.trace('feed.load.$userId', ...);  // never: recorded as invalid-label
```

## Exclusive time and overlap

A span's **exclusive time** is its duration minus the union of its direct
children, clipped to the span. When database calls overlap, tracelens reports
summed call time and time with at least one call in flight separately. See
[What a timing means](/concepts/timing/).

## Sessions

```dart
final file = lens.snapshot().toJson(); // a .tracelens.json document
lens.clear();   // drop recorded events, keep capturing
lens.stop();    // stop capturing
lens.dispose(); // release everything
```

`stop`, `clear` and `dispose` can be called more than once.
