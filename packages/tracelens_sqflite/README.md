# tracelens_sqflite

[sqflite](https://pub.dev/packages/sqflite) adapter for
[tracelens](../../README.md). It builds on the public `sqflite_common`
interfaces, so it works with mobile `sqflite` and with `sqflite_common_ffi`
on the Dart VM.

```dart
import 'package:sqflite/sqflite.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_sqflite/tracelens_sqflite.dart';

final lens = TraceLens.local();
final factory = TraceLensSqflite.wrapFactory(databaseFactory, lens);
final db = await factory.openDatabase('app.db', options: OpenDatabaseOptions(
  version: 1,
  onCreate: (db, v) => db.execute('CREATE TABLE issue (...)'),
));

await lens.trace('feed.load', () => db.query('issue', limit: 50));
```

To trace one database instead of a whole factory, use
`TraceLensSqflite.wrapDatabase(db, lens)`. Wrapping twice with the same lens
returns the existing wrapper.

What it records:

| Event | Details |
|---|---|
| `db.open` | Time to open, including `onCreate`/`onUpgrade` callbacks. |
| `db.call` | One per statement: sanitized shape, operation, duration, argument count, returned or affected rows, outcome. Structured calls such as `insert(table, values)` and `query(table, where: ...)` get a **derived** shape (`derived: true`), because sqflite builds the real SQL internally. |
| `db.transaction` | `transaction` / `readTransaction`, committed or rolled back. Statements inside are child spans. |
| `db.batch` | `commit` / `apply` time, statement count, `noResult` and `continueOnError`. Per-statement times are never estimated. |
| `db.cursor` | Cursor lifetime from open to close, time spent waiting in `moveNext`, fetch count and consumed rows. |

Behavior is unchanged: results, exceptions, rollback, `getVersion` and
`setVersion` behave as without the adapter. Transaction callbacks receive a
wrapped transaction. Calling the parent database from inside a transaction
deadlocks with or without the adapter. Migration callbacks receive the
unwrapped database, so their statements are covered by the `db.open` span.

**Drift on sqflite (`drift_sqflite`)**: if both adapters record to the same
lens, each statement is recorded once, by the Drift adapter. The sqflite
adapter skips statements that run inside a Drift-recorded operation, and it
skips transaction control (`BEGIN`/`COMMIT`) while a Drift transaction is open
on the same database alias.

**Timing boundary:** on mobile, durations include the platform channel and
native SQLite work. With `sqflite_common_ffi` they include the isolate hop
unless you use the no-isolate factory.
