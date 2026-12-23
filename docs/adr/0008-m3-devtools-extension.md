# ADR 0008: M3, the DevTools extension

- **Status:** Accepted (approved by the maintainer on 2026-12-23; the build stays out of git)
- **Date:** 2026-12-23

## What M3 delivered

- **`tools/devtools_extension`** (created with
  `flutter create --template=app --platforms=web`). Built with
  `devtools_extensions` 0.6.0 / `devtools_app_shared` 0.6.0. Views:
  - Queries: grouped shapes or individual calls
  - Query detail
  - Timeline
  - File import

  States covered: not connected, connecting, no session, incompatible,
  live, frozen, disconnected, imported, rejected file.
- **Core:**
  - `ext.tracelens.state` (VM protocol 1 → 2).
  - `TraceLens.snapshot(includeEvents: false)`.
  - `formatDuration` / `formatBucket` moved from the CLI to
    `package:tracelens/session.dart`, so both tools format numbers the
    same way.
- **Packaging:**
  - `packages/tracelens/extension/devtools/config.yaml`.
  - `tool/build_devtools_extension.sh` (build and validate).
  - Root `.pubignore`.
  - CI steps: extension tests, and build and validate on every run.
  - A committed `devtools_options.yaml` that enables the extension in this
    repository.
- **Example:** `dart_import_job --serve` keeps running and refreshes the
  feed every 3 s, so the extension can be checked live without Flutter.

## Decisions

1. **Live data uses the import path.** The panel reads events by
   `afterSeq`, then `ext.tracelens.state` (the export without events). It
   validates the assembled document with `SessionSnapshot.fromJson`.
   Live and imported sessions therefore go through one parser and one
   summary, and the panel's grouped numbers equal `tracelens_cli report`
   by construction. A test asserts this.
2. **Protocol bump to 2** for the new method. The panel refuses protocol 1
   apps with a message rather than guessing. *Review:* panels that also
   support protocol 1 (summary only, no events) are not worth the cost
   before 1.0.
3. **Panel-side bounds.**
   - The panel keeps at most 20,000 events, counts trimmed ones, and
     reports app evictions (`gap`) separately.
   - Aggregates always cover every call.
   - A changed `generation` restarts the mirror.
   - Polling interval: 1 s.
4. **No DevTools imports below `main.dart`.** `devtools_extensions` imports
   `dart:js_interop`, which `flutter test` on the VM cannot load. The
   controller, view models and widgets are plain Flutter. The file picker
   uses a conditional import (browser `<input type=file>` on web, a stub on
   the VM).
5. **Generated build, not committed.** The web build is about 44 MB (about
   15 MB compressed), mostly CanvasKit. It is ignored by git, included in
   the published package by the root `.pubignore`, and rebuilt by CI and
   before publishing. *Review:* an alternative is to commit the build like
   some extensions do, at the cost of repository size.
6. **Honest numbers in the UI.**
   - p50/p95 are shown as bucket upper bounds, with a note.
   - The timeline separates db-in-flight time, summed db time and time
     with no db call.
   - Derived shapes are labeled.
   - Missing fields come with a reason ("Not available").
7. **Repeated calls under one parent** (≥ 5 retained) are labeled
   "possible N+1" in the detail. This is a hint only; rule Q02 with
   evidence and confidence arrives in M4.
8. **Read-only.** The panel calls only hello, read and state. It has no
   SQL console, no data editor and no toggles.

## Evidence (macOS arm64, Dart 3.14.3, Flutter 3.50.3, DevTools 2.61.0)

- Extension tests: 18.
  - 11 data-layer tests, run against the real `VmBridge`:
    - incremental mirror equals the export
    - paging past 200 events
    - eviction count
    - panel trimming
    - restart after `clear()`
    - protocol checks
    - controller states
    - import validation
    - import/CLI parity
  - 7 widget tests:
    - empty state and rejected file
    - sort, filter and detail
    - arrow keys
    - calls mode
    - timeline and text view (dark theme)
    - jump to the timeline
    - freeze and resume
- Core: 38 tests (new: the state + read rebuild equals `snapshot()`).
- `tool/build_devtools_extension.sh`: build OK, `Extension validation
  successful`. `dart pub publish --dry-run` in `packages/tracelens` includes
  `extension/devtools/build` (15 MB compressed).
- **Live check, Dart VM.**
  - Setup: `dart run --observe bin/dart_import_job.dart --serve`, then
    `dart devtools`, opened in a browser.
  - DevTools listed `package:tracelens` (next to Drift's extension) and
    the tab loaded in the dark theme.
  - The panel went Live: about 4.7k retained events, about 13.5k operations
    counted, and app evictions reported.
  - The N+1 label query was first at ~75% of db time, with
    `feed.labels.n_plus_one` flagged, and the timeline showed 50
    sequential calls.
  - The first connection inside DevTools took more than 8 s before the
    panel left "Not connected".
- The live check found two UI bugs, both fixed:
  - The table lost keyboard focus when the detail pane opened (the widget
    tree changed shape).
  - Number columns wrapped next to the detail pane. Columns now have fixed
    widths, the table has a minimum width with horizontal scrolling, and
    the detail moves below the table under 1400 px.

## Not verified yet

- Live on Android or iOS (debug and profile) through DevTools.
- The browser file chooser inside DevTools (the import logic is
  tested; the native dialog was not driven by automation).
- Several isolates or sessions at once (the session selector is
  implemented, but only one session was exercised live).
- Large sessions (100k events) and panel overhead (M5).
