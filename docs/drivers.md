# Driver integration notes

Contracts that each adapter must honor. Exact driver signatures are verified
in M0 against the resolved package versions before any adapter API is frozen.

## Common rules

- Forward every argument and keep callback order unchanged. Preserve results,
  exception identity, stack traces and rollback behavior.
- Never open a second connection, drain a cursor, force a stream to evaluate
  or add a hidden subscription.
- Never parse printed driver logs as the primary integration.
- Prevent double-wrapping and double-recording (for example, Drift running on
  top of sqflite through `drift_sqflite`). `SqlRecorder` marks the zone of
  every operation it records. An inner adapter recording to the same lens
  sees the mark and records nothing. Transaction control that an outer
  adapter issues outside its zone (Drift's `BEGIN`/`COMMIT`) is skipped while
  that adapter has a transaction open on the same database alias.
- Record unsupported coverage in the capability handshake instead of guessing.

## Drift (`tracelens_drift`)

1. Use the public `QueryInterceptor` / `interceptWith` API. Intercept on the
   **caller side** of a background executor, and distinguish the calling
   isolate from the executing isolate.
2. Cover select, insert, update, delete, custom SQL, batches, open/close and
   the transaction paths supported by the resolved version, including nested
   transactions.
3. Watched queries: observe subscribe, pause/resume, cancel, error, done and
   emissions. Preserve broadcast semantics. One subscription, one emission and
   one execution are **different events**.
4. Link a stream emission to a query execution only when explicit context
   proves it. Otherwise show a temporal association, labeled as such.
5. Tests: foreground and background executors, open failure, one and many
   subscribers, rolled-back writes, two connections, stream canceled during a
   pending refresh.

## sqflite (`tracelens_sqflite`)

1. Target the public `sqflite_common` contracts, so the adapter works with
   mobile `sqflite` and with `sqflite_common_ffi` on the Dart VM.
2. M0 answered the logger question: `SqfliteDatabaseFactoryLogger` is
   experimental and has no cursor or transaction-span events (ADR 0005), so
   the adapter uses decorators (`DatabaseFactory`, `Database`, `Transaction`,
   `Batch`, `QueryCursor`). The decorators also implement the internal
   `SqfliteDatabaseExecutor` interface. The public `getVersion`/`setVersion`
   extensions cast to it, so the decorators forward it to the wrapped
   executor. This is the adapter's only dependency on `sqflite_common`
   internals, and the parity test covers it.
3. Inside `transaction()`, pass the **wrapped transaction** to the callback.
   Calling the parent database from inside a transaction can deadlock.
4. Batches: record enqueue count, commit duration and outer transaction
   separately. Never divide total time by item count. Preserve `noResult` and
   `continueOnError`, including partial errors.
5. Cursors: measure open, fetch waits, consumed rows and close. Keep cursor
   lifetime separate from active fetch time. Test early exit and exceptions.
6. Structured CRUD (`query(table, where: ...)`) gives a **derived** shape,
   labeled as such. It is never presented as the exact driver SQL and never
   used for an authoritative plan.

## Future modules

Core exposes a small recording contract (typed begin/end tokens, links,
capability flags, safe categories). It will be proven with a fake third
adapter before 1.0, so that native sqlite3 hooks, other ORMs or non-database
modules can be added without changing core.
