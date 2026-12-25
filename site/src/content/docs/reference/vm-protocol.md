---
title: VM service protocol
description: The read-only ext.tracelens.* methods used by the DevTools tab.
---

Each instrumented isolate registers four read-only VM service methods
(protocol 2). They never execute SQL, expose file paths or change settings.
Set `LocalConfig(exposeVmService: false)` to skip them.

| Method | Returns |
|---|---|
| `ext.tracelens.hello` | Protocol range, tool version, sessions in the isolate |
| `ext.tracelens.read` | Up to 200 events or 128 KiB after `afterSeq`, plus `more`, `gap` and `generation` |
| `ext.tracelens.state` | The session in `.tracelens.json` form without events, plus `firstSeq`, `lastSeq` and `generation` |
| `ext.tracelens.summary` | Summary rows and dictionaries, for tools that do not need events |

## How the DevTools tab reads

Every second it reads new events by `afterSeq`, then `state`, assembles the
document and validates it the same way as an imported file. It keeps at most
20,000 events and counts what it dropped, and it reports events the app
evicted before they were read. A changed `generation` (after `clear()` or
`stop()`) restarts the mirror.
