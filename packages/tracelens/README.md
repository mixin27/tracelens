# tracelens

Core of [tracelens](../../README.md): traces and spans for Dart and Flutter,
bounded privacy-safe capture, `.tracelens.json` export and the read-only VM
service bridge used by the DevTools extension.

> Development-time only: capture refuses to start in release builds.

```dart
import 'package:tracelens/tracelens.dart';

final lens = TraceLens.local(); // refuses to start in release/product builds

final items = await lens.trace('feed.load', () async {
  final rows = await repository.fetchPage();
  return lens.traceSync('feed.map', () => rows.map(toItem).toList());
});

final session = lens.snapshot().toJson(); // write to a .tracelens.json file
```

- **Off by default.** `TraceLens.local()` returns a disabled lens in product
  builds (`dart.vm.product`, including Flutter release), and the capture code
  is tree-shaken from AOT binaries.
- **Bounded.** By default each isolate keeps at most 4,096 events (about
  2 MiB), 512 aggregate groups and 256 spans in flight. Losses are reported in
  `Completeness`, and aggregates stay exact after eviction.
- **Private.** Names must be code constants (`feed.load`), and attributes
  accept only strings, numbers and booleans. Errors are recorded by type name only.
- **Context.** Child spans and database calls find their parent through zone
  values, across `await`s.
- `package:tracelens/session.dart` holds the data model, validation and
  summaries without `dart:io`, `dart:developer` or Flutter, so it also works on
  the web.

Database adapters: `tracelens_drift` (and `tracelens_sqflite` in M2).
