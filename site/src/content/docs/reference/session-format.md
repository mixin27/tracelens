---
title: Session file format
description: The versioned .tracelens.json export.
---

A session export is one JSON document. Imports are validated as untrusted
input, by the CLI and the DevTools tab alike.

| Field | Contents |
|---|---|
| `schema` | Schema version (currently `1`) |
| `tool`, `toolVersion` | Producer and its version |
| `session`, `isolate`, `mode`, `clockDomain` | Session ID, isolate label, capture mode, clock domain |
| `metadata` | Safe labels from `LocalConfig.metadata` |
| `dictionaries` | Safe dictionaries, such as SQL shapes and captured plans (`#sql.plan`) |
| `events` | Retained events, in sequence order |
| `aggregates` | Counts, sums and histograms per group, exact after eviction |
| `completeness` | `droppedEvents`, `activeOverflow`, `groupOverflow`, `dictionaryOverflow`, `truncatedFields`, `invalidLabels` |

IDs are strings (web-safe). Times are integer µs from a monotonic origin.

## Event

Module-specific fields live under `attrs`, which keeps the core schema
generic:

```json
{
  "seq": 41, "trace": "t3", "span": "s8", "parent": "s2",
  "kind": "db.call", "group": "q17", "offsetUs": 12400, "elapsedUs": 8200,
  "outcome": "ok",
  "attrs": { "adapter": "drift", "database": "main", "operation": "select",
             "shape": "q17", "normalizer": 1, "argCount": 2, "returnedRows": 50 }
}
```

Event kinds: application spans, `db.open`, `db.call`, `db.transaction`,
`db.batch`, `db.cursor`, `stream.subscription`, `stream.emission` and
`stream.error`.

Use `package:tracelens/session.dart` to read and validate sessions in Dart,
including on the web.
