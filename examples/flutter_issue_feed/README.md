# flutter_issue_feed (example)

A Flutter app (Android/iOS) with a Drift-backed feed screen instrumented with
tracelens. The banner shows whether capture is recording. In release builds it
shows "off", because capture refuses to start.

```bash
flutter run --profile        # recording; DevTools tab arrives in M3
flutter run --release        # banner shows capture refused
```
