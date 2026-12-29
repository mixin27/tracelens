---
title: Compatibility
description: What tracelens runs on, and how far each part is proven.
---

## Requirements

| | Lowest | Tested with |
|---|---|---|
| Dart | 3.10 (3.12 for `tracelens_sqflite`) | 3.14.3 |
| Flutter, for Flutter apps | One with a supported Dart | 3.50.3 |
| Drift, for `tracelens_drift` | 2.36 | The lowest and the newest |
| `sqflite_common`, for `tracelens_sqflite` | 2.5.19 | The lowest and the newest |
| DevTools, for the tracelens tab | | 2.61.0 |

## Platforms

"Tested" means that tests or a manual check ran there. "Expected" means that
nothing is known to prevent it, but nobody ran it.

| | Dart VM (macOS, Linux) | Android | iOS | Windows | Web |
|---|---|---|---|---|---|
| `tracelens`, `tracelens_sql` | Tested | Tested | Tested | Expected | Compiles |
| `tracelens_drift` | Tested | Tested | Tested | Expected | Expected |
| `tracelens_sqflite` | Tested, with `sqflite_common_ffi` | Expected | Expected | Expected | |
| `tracelens_cli` | Tested | | | Expected | |
| DevTools tab, live | Tested | Tested | Tested | Expected | |

- Android was the emulator (Android 15, arm64) in debug and profile mode,
  with Drift through `drift_flutter`. Overhead was measured there.
- iOS was only the Simulator (iOS 27.0), which runs only debug builds.
- No physical phone was used. Mobile `sqflite`, which goes through a platform
  channel, was not run on Android or iOS.
- "Compiles" for the web means that a program using the package builds for the
  web. Database capture is for native SQLite.
- The DevTools tab was used in a Chromium browser.

## Release builds

Capture refuses to start in release and product builds, and the code that
serves DevTools is left out of the binary. This was checked in:

- A Dart AOT executable.
- A Flutter release build for Android.
- A Flutter release build for iOS (not signed, so it was inspected, not run).

## Versions

tracelens follows [semantic versioning](https://semver.org/). The session file
has its own `schema` number. A reader refuses a file with a schema it does not
support, and names the one it supports.
