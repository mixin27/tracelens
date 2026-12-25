---
title: LocalConfig
description: Options for TraceLens.local.
---

```dart
final lens = TraceLens.local(
  config: const LocalConfig(
    maxEvents: 4096,
    metadata: {'scenario': 'feed-cold-start'},
  ),
);
```

| Option | Default | Meaning |
|---|---|---|
| `maxEvents` | 4096 | Maximum retained events |
| `maxBytes` | 2 MiB | Maximum estimated size of retained events |
| `maxGroups` | 512 | Maximum aggregate groups; further groups fold into an overflow group |
| `maxActiveSpans` | 256 | Maximum spans in flight; further begins are not recorded |
| `maxDictionaryEntries` | 512 | Maximum entries per dictionary (shapes, plans) |
| `maxAttrStringLength` | 256 | Longer string attributes are truncated |
| `isolate` | `'main'` | Isolate label written into exports (must be a safe label) |
| `exposeVmService` | `true` | Register the read-only `ext.tracelens.*` VM service methods |
| `metadata` | `{}` | Run metadata (scenario, fixture revision). Keys and values must be safe labels; others are dropped |

## Factories

| Factory | Behavior |
|---|---|
| `TraceLens.local()` | Records in debug and profile builds. In product builds (`dart.vm.product`, including Flutter release) it returns a disabled lens, and `refusedReason` says why |
| `TraceLens.off()` | Always disabled. Adapters delegate directly |

Check `lens.isEnabled` to see which one you got.
