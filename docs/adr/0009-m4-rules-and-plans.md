# ADR 0009: M4, rules Q01–Q04 and the plan probe

- **Status:** Accepted (approved by the maintainer on 2026-12-24)
- **Date:** 2026-12-23

## What M4 delivered

- **Core:**
  - `TraceLens.annotate(dictionary, key, text)` stores keyed data in
    dictionaries whose names start with `#`. Values are at most 4096
    characters. They count toward `maxDictionaryEntries`, and refusals are
    counted in completeness.
  - Summary and panel labels skip `#` dictionaries.
  - `elapsedUs` exposes the session clock.
- **`tracelens_sql`:**
  - `QueryPlan` / `PlanNode`: sanitized, versioned (`v: 1`), at most 64
    nodes, conservative classification.
  - `PlanProbe` with `register` / `capture`.
  - `analyzeSql` with rules Q01–Q04, `RuleConfig` (validated JSON) and
    `SqlAnalysis.toJson`.
- **Adapters:** `driftExplain(db)` and `sqfliteExplain(db)`.
- **CLI:** `tracelens findings <file> [--format text|json] [--config f]`.
- **Panel:**
  - Findings tab: list plus detail, with "Open query" and "Timeline".
  - Query detail shows the plan with its provenance and the findings for
    that shape.
  - The "possible N+1" hint in the detail now comes from Q02, replacing the
    M3 heuristic (≥ 5 calls).
- **Example:**
  - `dart_import_job` registers probes for the first page, the label
    lookup and the keyset page.
  - It captures them between scenarios, outside timed traces.
- **Docs:** `docs/rules.md`; plan rules added to `docs/privacy.md`.

## Decisions

1. **Rules are a pure function of the session file.** The CLI and the panel
   call the same `analyzeSql` on a `SessionSnapshot` parsed by the same
   reader. Output order is deterministic (severity, then time, then key).
2. **Plans are keyed data on the shape.** They are stored in the session as
   `#sql.plan`, keyed by shape ID. They are not a new event kind and not a
   new VM method. So they travel in exports, in live `state` responses and
   in imports without protocol or schema changes. *Review:* the session
   schema stays at 1. Older readers accept the extra dictionary (string
   values within the import limit).
3. **The probe is opt-in and app-owned.**
   - `register` accepts only a single recognizable `SELECT`.
   - `capture` runs `EXPLAIN QUERY PLAN` once, inside the adapter-nested
     zone, so the call is not recorded as a `db.call`.
   - Arguments are used once and dropped.
   - Re-entrant captures are refused.
   - Driver errors return `failed` without text.
   - It cannot detect a sqflite transaction it is not part of. This is
     documented.
4. **Severity and confidence are separate.**
   - Severity comes from the share of statement time
     (`db.call` + `db.batch` totals; transactions are excluded because they
     contain calls).
   - Confidence comes from completeness, derived SQL, missing row counts,
     schema changes relative to a plan, and supplied plans.
5. **Q02 v1 ignores reads with `LIMIT`.** The live check on the reference
   workload flagged keyset pagination (48 pages under `feed.all_pages`) as
   possible N+1. Paged loops are treated as pagination. *Review:* a
   `LIMIT 1` lookup in a loop is a real N+1 that v1 misses.
6. **Q04 severity uses the shape's total cost.** Calls under the plan's
   schema affect confidence only.
   - The first version counted only calls with no schema change since the
     capture, against all statement time.
   - With the example's `--serve` mode (drop and recreate an index every
     cycle), that made a 77% label scan "info".
   - The fixed version shows `calls` / `totalUs` for the shape and
     `callsUnderPlan` / `underPlanUs` separately.
7. **Defaults** (from `docs/rules.md`): 25 ms budget, 50% dominance, 10
   repeats, 1000 rows large, 200 rows × 3 unbounded, Q04 costly from 2 calls
   and 10%. The panel uses the defaults. A panel settings UI is not in 1.0.

## Evidence (macOS arm64, Dart 3.14.3, Flutter 3.50.3, SQLite 3.54.0)

- `tracelens_sql`: 80 tests.
  - Plan parser: real `EXPLAIN QUERY PLAN` rows captured from SQLite 3.54.0
    (scan, search, temp B-tree, `MERGE (UNION)`, `LIST SUBQUERY`).
  - Literal canaries, encoding limits, and decode of untrusted text.
  - Probe: same shape ID as the call; `EXPLAIN` not recorded; arguments not
    stored; rejected SQL; re-entrant, failed and disabled cases.
  - Positive, negative and incomplete-data fixtures for each rule.
  - Determinism and config validation.
- Adapters:
  - Drift: 7 tests (probe with a real `NativeDatabase`).
  - sqflite: 13 tests (probe with `sqflite_common_ffi`).
- CLI: 8 tests, including findings in text and JSON, and config
  validation.
- Core: 39 tests (new: `annotate`).
- Extension: 20 tests.
  - Panel findings equal `tracelens findings --format json`.
  - Findings tab: ranking, detail, jump to the query, plan display.
- **Issue-feed fixture** (`examples/dart_import_job`, 12,000 synthetic
  issues):
  - Positives:
    - Q02 on the label lookup: 50 per `feed.labels.n_plus_one`, high
      confidence.
    - Q04 on the label lookup: scan of `issue_label`, non-info.
    - Q04 info on the first page: scan plus temp B-tree before the index;
      1 of 2 calls under that plan.
  - Negative controls:
    - No Q02 on the grouped fix or on keyset pages.
    - No Q04 on keyset pages (plan uses `issue_feed`).
    - No Q03 (`LIMIT 50`).
  - The CLI JSON equals `analyzeSql` on the same export.
- **Live check, Dart VM, DevTools 2.61.0** (`--serve`):
  - The Findings tab listed Q01 (label lookup, 77% of statement time),
    Q04 (label scan, high, medium confidence), Q02 (feed.labels.n_plus_one)
    and Q04 info (first page).
  - "Open query" selected the label shape. Its detail showed
    `SCAN issue_label` with provenance "Captured by the app's PlanProbe
    "feed.labels", at +180.53s".

## Not verified yet

- Android or iOS live (still pending from M3), including the probe through
  sqflite on a device.
- Plan formats of SQLite versions other than 3.54.0 (the parser is
  conservative and unknown formats skip Q04).
- Rule thresholds on real workloads beyond the synthetic fixture.
