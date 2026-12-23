# 0005 · M0 feasibility findings

- **Status:** Accepted (2026-12-22)
- **Date:** 2026-12-22
- **Probes:** [`probes/`](../../probes/README.md), synthetic data only

## Environment

| Item | Version |
|---|---|
| Host | macOS (arm64) |
| Dart SDK | 3.14.3 stable |
| Flutter | 3.50.3 stable (DevTools 2.61.0) |
| drift | 2.36.0 (with sqlite3 3.9.3) |
| sqflite_common / sqflite_common_ffi | 2.5.19 / 2.4.8 |
| vm_service | 15.4.0 |

## 1. Drift `QueryInterceptor` (`probe_drift`)

Setup: `NativeDatabase.createInBackground(file).interceptWith(interceptor)` on
a `GeneratedDatabase` with no tables (no codegen).

| Question | Result |
|---|---|
| Hooks that fire | `runSelect`, `runInsert`, `runUpdate`, `runCustom`, `runBatched`, `beginTransaction`, `commitTransaction`, `rollbackTransaction`. 218 records for 200+ operations |
| Which isolate runs the interceptor? | **The calling isolate** (`main`), even with a background executor, so timings are measured on the caller side and include isolate transport |
| Zone trace context reaches the interceptor? | **Yes.** 215/218 records carried the caller's zone value. The 3 without it ran outside any zone, which is correct |
| Errors preserved? | Yes. The app receives `DriftRemoteException` (Drift's own wrapper for background errors), and the interceptor rethrows the same object |
| Rollback preserved? | Yes. Row count was unchanged after a failing transaction (190 → 190) |
| Nested transaction | Shows up as an extra `begin`/`commit` pair, **without a depth indicator** |
| `EXPLAIN QUERY PLAN` on the same executor | Works and returns `id, parent, notused, detail`. It **also passes through the interceptor** |

**Gotchas**

- `customUpdate(..., updateKind: UpdateKind.delete)` arrives at `runUpdate`,
  not `runDelete`. **Classify the operation from the sanitized SQL, not from the
  hook name.**
- The plan probe must suppress its own recording, otherwise it shows up as a
  normal select.
- Watch streams were not probed (they need tables and `readsFrom`). This moves to M2.

## 2. sqflite: built-in logger vs decorator (`probe_sqflite`)

Setup: `SqfliteDatabaseFactoryLogger(databaseFactoryFfi, options:
SqfliteLoggerOptions(type: all, log: ...))`.

| Question | Result |
|---|---|
| Coverage | open, close, execute, insert, query, update, batch (with operation count) |
| Timing | Yes. Each event has a `Stopwatch` and the transaction ID |
| Zone trace context in the callback? | **Yes**, 113/117 events (the rest ran outside any zone) |
| Errors and rollback | Preserved (`SqfliteFfiException`, 99 → 99) |
| Transactions | **Not first-class.** They appear only as raw `BEGIN`/`COMMIT`/`ROLLBACK` execute events with a result of `{transactionId: n}` |
| Cursors | **No events at all** for `rawQueryCursor` / `moveNext` / `close` |
| API stability | `SqfliteDatabaseFactoryLogger.new` is **marked `@experimental`**, so it "could be removed or changed at any time" |
| Privacy | Events hand over raw SQL, arguments and results. They must be sanitized inside the callback and never retained |

**Recommendation:** for 1.0, **write our own decorators** over the stable
public `DatabaseFactory` / `Database` / `Transaction` / `Batch` /
`QueryCursor` interfaces from `sqflite_common`. Do not depend on the
experimental logger. It can be revisited as an optional fast path if it becomes
stable. Cold `openDatabase` took about 3.1 s the first time on FFI (native
library load). Open time must be reported separately from warm queries.

## 3. VM service extension (`probe_vm_extension`)

| Question | Result |
|---|---|
| Register and call `ext.tracelens.hello` / `read` | Works with `vm_service` 15.4.0. Both show up in the isolate's `extensionRPCs` |
| Paging by `afterSeq`, 200-event limit | 1,000 events in 5 pages, **23 ms total**, largest page **8 KiB** (small synthetic events) |
| Registering the same name twice | **Throws `ArgumentError`.** Core must register once per isolate and survive hot reload (keep a static guard) |
| No VM service | Registration succeeds, but nothing can reach it. Export is the fallback |

DevTools tab discovery was **not** probed. It needs a built extension and
moves to M3.

## 4. Release guard (`probe_release_guard`)

| Build | `dart.vm.product` | Capture | Guarded code in binary |
|---|---|---|---|
| JIT (`dart run`) | false | started | marker present in kernel |
| AOT (`dart compile exe`) | **true** | **refused** | **marker tree-shaken (0 occurrences)** |

- `registerExtension` **still succeeds in AOT**, so the guard cannot rely on
  VM service availability. Check `const bool.fromEnvironment('dart.vm.product')`
  in core.
- A `const` guard lets AOT drop the capture code entirely, which supports both
  claims ("disabled" and "removed").

## Not yet verified (pending)

| Item | Why | When |
|---|---|---|
| Flutter release and profile on Android/iOS devices (expected: release has `dart.vm.product=true`, profile has `false` with `dart.vm.profile=true`) | Needs a device or emulator build | M1 |
| Drift watch streams | Needs a table schema | M2 |
| Drift on `drift_sqflite`: double-recording | Mobile only | M2 |
| DevTools extension discovery with several adapters | Needs the extension build | M3 |
| Clock alignment with Flutter frame timestamps | Frames are post-1.0 | post-1.0 |

## Decisions proposed for M1

1. **Drift adapter** = a `QueryInterceptor` on the caller side. Operation kind
   comes from the SQL sanitizer, and nesting depth is tracked by the adapter.
2. **sqflite adapter** = our own decorators over stable `sqflite_common`
   interfaces (M2), not the experimental logger.
3. **Context** = zone values. This works with both drivers out of the box.
4. **VM bridge** = register once per isolate with a static guard. Page size 200 events / 128 KiB.
5. **Release guard** = `const bool.fromEnvironment('dart.vm.product')` in core,
   failing closed. Verified on Dart AOT. Flutter device check pending.
6. The **plan probe** runs through the app's own executor and suppresses its own recording.
