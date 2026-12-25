---
title: CLI
description: Validate, report and analyze exported .tracelens.json sessions.
---

```bash
dart pub global activate tracelens_cli
```

No Flutter and no network needed.

| Command | Does |
|---|---|
| `tracelens validate <file>` | Checks the file against the session schema |
| `tracelens report <file> [--format text\|json]` | Summary sorted by total time |
| `tracelens findings <file> [--format text\|json] [--config rules.json]` | Rules Q01–Q04. See [Rule configuration](/rules/configuration/) |

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Valid / ok |
| 1 | Regression (reserved for `compare`, after 1.0) |
| 2 | Invalid input or usage |
| 3 | Incompatible version or not enough evidence |

## Reading a report

Totals are sums of durations and can exceed wall time when calls overlap.
Percentiles are histogram bucket bounds. See
[What a timing means](/concepts/timing/).
