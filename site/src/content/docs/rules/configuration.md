---
title: Rule configuration
description: Thresholds and exemptions for rules Q01–Q04.
---

Thresholds are starting points. Pass a JSON file to the CLI:

```bash
tracelens findings run.tracelens.json --config rules.json
```

```json
{
  "slowCallUs": 16000,
  "minRepeats": 20,
  "expectedLoops": ["sync.batch"],
  "exemptParents": ["export.csv"]
}
```

| Key | Default | Rule |
|---|---|---|
| `slowCallUs` | 25000 (25 ms) | Q01 slow call |
| `dominantShare` | 0.5 | Q01 dominant shape |
| `minDbTimeUs` | 5000 (5 ms) | Q01 minimum total statement time |
| `minRepeats` | 10 | Q02 repeats under one parent |
| `largeResultRows` | 1000 | Q03 large result |
| `unboundedRows` | 200 | Q03 unbounded read |
| `unboundedRepeats` | 3 | Q03 repeated unbounded reads |
| `costlyPlanMinCalls` | 2 | Q04 calls before it is more than `info` |
| `costlyPlanShare` | 0.1 | Q04 share of statement time before it is more than `info` |
| `expectedLoops` | `[]` | Q02 parent spans that loop on purpose |
| `exemptParents` | `[]` | Q03 parent spans with intentional large reads |

Unknown keys and invalid values are rejected. JSON output
(`--format json`) includes the configuration that was used. The DevTools tab
uses the defaults.
