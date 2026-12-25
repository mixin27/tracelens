# ADR 0011: iOS Simulator validation of 1.0.0

- **Status:** Proposed
- **Date:** 2026-12-25

## Context

1.0.0 was validated on the Dart VM (macOS, Linux CI) and the Android 15
emulator ([ADR 0010](0010-m5-hardening.md)). iOS was listed as untested.
This record covers the iOS Simulator. No code changed.

## Environment

- Flutter 3.50.3 (stable, framework 493b58a7f9, engine c2f14115ad),
  Dart 3.14.3, DevTools 2.61.0
- Xcode 27.0 (27A266a), iOS Simulator runtime iOS 27.0 (24A434),
  device iPhone 18 Pro Max
- Host: macOS 27.2.1, Apple M1 Pro
- App: `examples/flutter_issue_feed` with tracelens 1.0.0 from the
  workspace, synthetic data only

## Evidence

| Check | Command | Result |
|---|---|---|
| Live panel, debug | `flutter run -d <simulator> --debug`; open the DevTools URL that `flutter run` prints, then the **tracelens** tab | **Passed.** After **Load feed** the tab shows "Live", 60 events, and Findings Q02 (Possible N+1, `feed.labels`, 50 calls) and Q04 (table scan, `SELECT name FROM issue_label WHERE issue_id = ?`). Queries lists 8 shapes (label read ×50). Timeline shows `feed.load` → `feed.labels` with 51 DB calls. A second **Load feed** updated the view live to 118 events and 100 label reads |
| Profile mode | `flutter run --profile`; `flutter build ios --profile --simulator` | **Not supported by the Simulator**: "Profile mode is not supported by iPhone 18 Pro Max" and "Profile mode is not supported for simulators" |
| Release mode on the Simulator | `flutter build ios --release --simulator` | **Not supported**: "Release mode is not supported for simulators". So the release banner could not be checked on iOS |
| Release guard, binary | `flutter build ios --profile --no-codesign` and `--release --no-codesign`; `strings Runner.app/Frameworks/App.framework/App \| grep -c ext.tracelens.read` | **Passed.** Device (arm64) profile: 1 occurrence. Release: 0 (no `ext.tracelens` string at all). The release binary contains the refusal text "Local capture is disabled in release/product builds." |
| Overhead (debug only) | **Measure overhead** ×5, `tracelens overhead:` log lines | 16.2%, 18.7%, 9.7%, 7.4%, 5.1% median; 14.6, 15.5, 8.9, 6.4, 6.1 µs per call; about 95 µs per call baseline. JIT debug numbers, indicative only (see [performance.md](../performance.md)) |

Other observations:

- With the panel open, the second **Load feed** in debug also raised Q01
  for one `CREATE TABLE IF NOT EXISTS issue_label` call that took 733 ms
  (the first such call took 968 µs). The cause was not investigated. The
  rule flagged a slow call as designed. Watch for it on a device.
- The device builds were not installed or run: they are unsigned, and no
  physical device was used.

## Decision (proposed)

1. Mark the M3 live check as done on the iOS Simulator in debug mode.
2. Treat the binary check of the unsigned device release build as the iOS
   release guard: the VM bridge is tree-shaken there, as on Android.
3. Do not claim iOS profile overhead or the release banner on iOS. Both need
   a physical device.

## Not tested

- Physical iOS devices: profile live panel, **Measure overhead** in profile
  mode, and the release banner "tracelens: off (…)" on a running release
  build.
- Physical Android devices.
- Mobile `sqflite` (platform channel) on iOS.
- Older iOS runtimes (only iOS 27.0 was used; an iOS 18.3 runtime is
  installed but was not tried).
