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
delegates directly. Watch-stream observation comes in M2.
