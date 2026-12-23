# tracelens_drift

[Drift](https://pub.dev/packages/drift) adapter for [tracelens](../../README.md).

```dart
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';

final lens = TraceLens.local();
final db = AppDatabase(
  NativeDatabase.createInBackground(file)
      .interceptWith(TraceLensDriftInterceptor(lens, database: 'main')),
);

await lens.trace('feed.load', () => db.select(db.issues).get());
```

Records each statement (sanitized shape, operation, duration, returned or
affected rows, outcome), transactions (including nested savepoints, commit or
rollback) and batches (statement count). Statements inside a transaction are
children of its span.

**Timing boundary:** the interceptor runs on the calling isolate. With a
background executor, durations include isolate transport, SQLite work and row
materialization.

Results, errors and transaction behavior are unchanged, and a disabled lens
delegates directly.

## Watch streams

```dart
final feed = (db.select(db.issues)..limit(50)).watchTraced(lens, 'feed.items');
```

`watchTraced` wraps `watch()` with `TraceLens.observeStream`. Each listener
gets a `stream.subscription` span (listen to cancel or done, with emission and
pause counts) and each result list gets a `stream.emission` event with its row
count. Re-run selects are recorded by the interceptor as separate `db.call`
events. Emissions are **not** linked to a particular execution, because Drift
does not expose that link. Broadcast semantics are kept, and no hidden
subscription is added.
