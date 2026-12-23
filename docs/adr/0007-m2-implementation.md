# ADR 0007: M2, the sqflite adapter, watch streams and isolate context

- **Status:** Accepted (approved by the maintainer on 2026-12-23)
- **Date:** 2026-12-23

## What M2 delivered

- **`tracelens_sqflite`** (created with `dart create -t package`). Decorators
  over the public `sqflite_common` interfaces: `DatabaseFactory`, `Database`,
  `Transaction`, `Batch` and `QueryCursor`. Entry points are
  `TraceLensSqflite.wrapFactory` and `TraceLensSqflite.wrapDatabase`.
  The adapter emits `db.open`, `db.call`, `db.transaction`, `db.batch` and
  `db.cursor` events.
- **Core:** `lens.observeStream` (`stream.subscription`, `stream.emission`,
  `stream.error`), `lens.instant`, and the serializable `TraceContext` with
  `exportContext` / `runWithContext` / `runWithContextSync`.
- **`tracelens_sql`:** `SqlRecorder` gained `derived` shapes, `beginCursor` /
  `endCursor`, `open`, `runOwned` and extra attributes on batches and
  transactions. It also gained the nested-adapter guard (decision 3).
- **`tracelens_drift`:** `watchTraced` / `watchSingleOrNullTraced` on
  `Selectable`.
- **CI:** the `lowest` job now lowers only our direct runtime dependencies
  (`tool/direct_dependencies.txt`), and `actions/checkout` moved to v5.

## Decisions

1. **Decorators, not the logger factory.** This confirms ADR 0005.
   `SqfliteDatabaseFactoryLogger` is experimental and lacks cursor events and
   transaction spans.
2. **One internal import.** The public `getVersion()`/`setVersion()`
   extensions cast the receiver to `SqfliteDatabaseExecutor` (in
   `src/database.dart`). The decorators implement it by forwarding `db`/`txn`
   from the wrapped executor. Without this, `db.getVersion()` on a wrapped
   database throws. The parity test calls both, so an upstream change fails
   loudly. *Review:* we could ask upstream to make the extension not depend
   on the concrete type.
3. **Double-recording guard.** `SqlRecorder` runs each recorded operation in
   a zone marked with its lens. Any adapter on the same lens records nothing
   inside that zone. Drift sends `BEGIN`/`COMMIT` to its delegate before and
   after its interceptor hooks, outside that zone, so a second rule applies:
   while one adapter has a transaction open on a lens and database alias,
   transaction-control statements from *other* adapters on that same alias
   are skipped. *Limitation:* if Drift and plain sqflite share one alias and
   run independent transactions at the same moment, the sqflite `BEGIN` and
   `COMMIT` statements are not recorded. Its transaction span is still
   recorded. Use distinct aliases for distinct connections.
4. **Derived shapes for structured CRUD.** `insert`, `query`, `update` and
   `delete` are rebuilt as SQL with `?` placeholders. The rebuilt SQL goes
   through the sanitizer and is marked `derived: true`. It is never presented
   as driver SQL, and M4 will not use it for plans.
5. **Cursors.** One `db.cursor` span runs from open to close. It records
   `fetchUs` (time inside `moveNext`), `fetches` and `consumedRows`, so
   lifetime and active fetch time stay separate. A failed fetch or open ends
   the span with an error. Closing twice records once.
6. **Batches.** Only `commit`/`apply` is timed. Enqueueing is synchronous and
   forwarded as-is. A batch inside a transaction is a child of the
   transaction span.
7. **Migrations.** `onCreate`/`onUpgrade` receive the unwrapped database. The
   whole open, migrations included, is one `db.open` span. Per-statement
   migration detail is not recorded. *Review:* add it if users ask.
8. **Streams.** An emission is a zero-duration event whose parent is its
   subscription span. Emissions are not linked to the Drift execution that
   produced them, because Drift exposes no such link (drivers.md rule 4).
9. **Context tokens.** Only safe labels cross the boundary. Remote parents
   are referenced as `<session>:<id>`. The receiving lens never invents a span
   for the remote parent.

## Evidence (macOS arm64, Dart 3.14.3, Flutter 3.50.3, sqflite_common 2.5.19, sqflite_common_ffi 2.4.8, drift 2.36.0)

| Package | Tests |
|---|---|
| tracelens | 37 (12 new: streams, context tokens over a real `Isolate.run`, instant events) |
| tracelens_sql | 53 (3 new: nested guard, other lens, transaction-control guard) |
| tracelens_sqflite | 12: parity (results and error types identical with and without the adapter across CRUD, constraint errors, commit, rollback, `continueOnError` partial batch, failing batch, `noResult`, cursor, get/setVersion, missing table), transaction linking, batch options, 4 cursor cases (early exit, full read, failing open, double close), privacy canary, double wrap, disabled lens, migrations, Drift-on-sqflite single recording |
| tracelens_drift | 6 (1 new: `watchTraced`) |

The Drift-on-sqflite test first failed. sqflite recorded Drift's `BEGIN`
and `COMMIT` separately. That failure led to decision 3.

## Not verified yet

- Mobile `sqflite` on a device or emulator (only `sqflite_common_ffi` on the
  Dart VM was exercised), and the real `drift_sqflite` package. The test uses
  a delegate shaped like it.
- Drift watch-stream re-runs triggered by table updates. Without generated
  tables the test checks the first emission only.
- The examples do not use the sqflite adapter or `watchTraced` yet.
- Overhead numbers (M5).
