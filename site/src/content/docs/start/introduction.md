---
title: Introduction
description: What tracelens is, what it measures and where it runs.
---

tracelens is an open-source profiler for Flutter apps and standalone Dart
programs. When a screen loads slowly, a request takes too long or a batch job
crawls, it shows how much of that time went to database calls, repeated
queries, result processing and your own code. You can follow one operation
from start to finish, change something, and check again.

The first module targets **SQLite through Drift and sqflite**, because slow
queries over large datasets are the most common pain point. The core is
generic, so other modules (HTTP, isolates and more) can use the same trace
model later.

## How it works

1. You create one `TraceLens` per isolate and pass it to a database adapter
   (`tracelens_drift` or `tracelens_sqflite`).
2. You wrap meaningful operations in traces: `lens.trace('feed.load', ...)`.
3. Every database call made inside is recorded with its sanitized SQL shape,
   duration, row counts and outcome, under the span that made it.
4. You read the session in the **tracelens** DevTools tab, live, or export it
   to a `.tracelens.json` file and use the CLI.
5. Rules Q01–Q04 point out likely problems, each with its evidence and an
   experiment to try.

## Where it runs

| Target | Status |
|---|---|
| Dart VM (macOS, Linux) | Tested, including the DevTools tab |
| Android emulator (debug, profile) | Tested, including overhead on the device |
| iOS Simulator (debug) | Tested, including the DevTools tab |
| Physical phones | Expected, not tested |
| Release / product builds | Capture refuses to start; the code is left out of the binary |
| Web | The session model and rules compile for the web; database capture is for native SQLite |

[Compatibility](/reference/compatibility/) has the details for each package.

## How it compares

| Tool | What it is for |
|---|---|
| Drift's DevTools extension, sqflite viewers | Browsing schema and data |
| Flutter DevTools Performance and CPU profiler | Frames and CPU samples, without database context |
| **tracelens** | Cost and attribution: which operation made which queries, how long they took, and what to try |

tracelens complements these tools. It has no data browser and no SQL console.
