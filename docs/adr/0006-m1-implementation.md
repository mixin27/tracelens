# 0006 · M1 implementation decisions and evidence

- **Status:** Accepted (the M2 start on 2026-12-23 implied approval; M2 work is recorded in ADR 0007)
- **Date:** 2026-12-22
- **Builds on:** [0005](0005-m0-findings.md) (all six M0 decisions approved)

## What M1 delivered

| Package / app | Contents |
|---|---|
| `packages/tracelens` | `TraceLens` (local/off), trace/span API with zone context, bounded ring buffer, exact aggregates with histogram buckets, safe dictionaries, completeness counters, release guard, read-only VM bridge (`ext.tracelens.hello/read/summary`), `SessionSnapshot` export, strict import validation, `SessionSummary` |
| `packages/tracelens_sql` | `SqlSanitizer` v1 (normalizer version 1), `SqlRecorder` (`db.call`, `db.transaction`, `db.batch`) |
| `packages/tracelens_drift` | `TraceLensDriftInterceptor`: statements, nested transactions, batches, parent linking via the transaction executor |
| `packages/tracelens_cli` | `tracelens validate`, `tracelens report [--format text\|json]` with exit codes 0/2/3 |
| `examples/dart_import_job` | Issue-feed workload, Dart only, writes a session file |
| `examples/flutter_issue_feed` | Android/iOS app with a status banner |
| `tool/clean_consumer.sh`, `tool/check_flutter_release_guard.sh` | Reproducible release-guard and consumer checks |

All packages and apps were scaffolded with `dart create` / `flutter create`.

## Decisions taken during M1

1. **SDK floor `^3.10.0`** for all packages. Drift 2.36 requires ≥3.10.
   `sqflite_common` 2.5.19 requires ≥3.12, so `tracelens_sqflite` may need a
   higher floor (M2 decides).
2. **Workspace members depend on each other by version** (`^0.1.0-dev.1`), not
   by path. The workspace resolves them locally, and the packages stay
   publishable.
3. **Generic event shape.** Core events carry `kind`, `name`, `group` and
   `attrs`. Database fields live in `attrs`. Session-level fields (`schema`,
   `session`, `isolate`, `clockDomain`) are in the export header only.
4. **Labels exclude `/`.** The privacy canary test found that a database alias
   such as `/data/<x>.db` passed the original label pattern. Labels now accept
   only `[A-Za-z0-9_.:-]{1,96}`.
5. **Quoted-identifier heuristic.** SQLite treats an unknown double-quoted
   word as a string. Quoted words are kept only when they look like code names
   and are not right after a comparison operator, LIKE/GLOB/IS/…, or inside an
   `IN (...)` / `VALUES (...)` list. Qualified names (`"t"."c"`) are always kept.
   `identifierAllowlist` gives a strict mode.
6. **No sanitizer cache.** The spec forbids raw SQL as a cache key, so every
   call is tokenized. Overhead is measured in M5 before deciding on a safe cache.
7. **Insert results are not recorded as affected rows**, because Drift
   returns a row ID.
8. **Errors:** only `runtimeType` names, restricted to identifier characters.
   The app still receives the original error object and stack.

## Evidence (macOS arm64, Dart 3.14.3, Flutter 3.50.3, drift 2.36.0)

| Check | Command | Result |
|---|---|---|
| Unit tests | `dart test` / `flutter test` per package | core 25, sql 50, drift 5, cli 6, dart example 1, flutter example 1: **all pass** |
| Analysis | `dart analyze` / `flutter analyze` | no issues |
| Driver parity | `tracelens_drift` parity test | same results, error type and rollback with and without the interceptor |
| Privacy canaries | `privacy_canary_test.dart`, drift canary test | no canary in shapes, exports, summaries or VM responses (16 SQL forms, error text from a `RAISE` trigger, labels, alias). **Found and fixed one leak** (decision 4) |
| Reference fixture in Dart | `examples/dart_import_job` test | first page of 50 ends at id 11754 / updated 1175, 2,400 rows in 48 pages. Matches the original spec exactly |
| Clean consumer | `tool/clean_consumer.sh` (raw Dart SDK, outside the workspace) | resolves with no Flutter packages. JIT records; core libraries compile to JS |
| Dart AOT guard | same script, `dart build cli` | capture refused; `ext.tracelens.read` **absent** from binary (present in JIT kernel) |
| Flutter release guard (static) | `tool/check_flutter_release_guard.sh` | Android arm64 `libapp.so`: profile has the bridge (1), release has none (0) and contains the refusal message |
| Flutter release guard (runtime) | APKs on Android emulator (Pixel 9 Pro AVD, API 35, arm64) | release banner: `tracelens: off (Local capture is disabled in release/product builds.)`. Profile banner: `recording`, and after **Load feed**, 13 events recorded and feed rows rendered |

Example CLI report (`dart run tracelens_cli report build/issue_feed.tracelens.json`):
the N+1 trace made 50 label queries totaling 27.5 ms, against 2.4 ms for the
grouped query. Keyset pages averaged 69 µs after the index.

## Not verified yet

- Flutter release/profile on a **physical** Android or iOS device (emulator verified).
- iOS builds (simulators cannot run release mode).
- The DevTools extension reading the VM bridge live (M3).
- Drift watch streams, `drift_sqflite` double recording, isolate context tokens (M2).
- Overhead numbers (M5).

## Proposed for M2

- `tracelens_sqflite` decorators over the stable `sqflite_common` interfaces,
  plus a parity test suite shared with Drift.
- Drift watch-stream observer (`lens.observeStream`) with subscription/emission events.
- Serializable context tokens for work that crosses isolates.
