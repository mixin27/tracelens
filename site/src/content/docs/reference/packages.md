---
title: Packages
description: The five tracelens packages and their API docs.
---

| Package | Purpose | Links |
|---|---|---|
| `tracelens` | Core: traces and spans, bounded capture, VM service bridge, session export, the DevTools tab | [pub.dev](https://pub.dev/packages/tracelens) · [API](https://pub.dev/documentation/tracelens/latest/) |
| `tracelens_sql` | SQL shape sanitizer, database event types, SQLite plan parser, `PlanProbe`, rules Q01–Q04. Pure Dart, web-safe | [pub.dev](https://pub.dev/packages/tracelens_sql) · [API](https://pub.dev/documentation/tracelens_sql/latest/) |
| `tracelens_drift` | Drift `QueryInterceptor` adapter, `watchTraced`, `driftExplain` | [pub.dev](https://pub.dev/packages/tracelens_drift) · [API](https://pub.dev/documentation/tracelens_drift/latest/) |
| `tracelens_sqflite` | `sqflite_common` adapter (mobile `sqflite` or `sqflite_common_ffi`), `sqfliteExplain` | [pub.dev](https://pub.dev/packages/tracelens_sqflite) · [API](https://pub.dev/documentation/tracelens_sqflite/latest/) |
| `tracelens_cli` | `tracelens validate`, `report` and `findings` for exported sessions | [pub.dev](https://pub.dev/packages/tracelens_cli) |

All packages share one version and follow semantic versioning.

## Imports

```dart
import 'package:tracelens/tracelens.dart';          // TraceLens, LocalConfig, spans
import 'package:tracelens/session.dart';            // data model only; no dart:io, works on the web
import 'package:tracelens_sql/tracelens_sql.dart';  // PlanProbe, analyzeSql, SqlSanitizer
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sqflite/tracelens_sqflite.dart';
```
