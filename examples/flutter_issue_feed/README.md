# flutter_issue_feed (example)

A Flutter app (Android/iOS) with a Drift-backed feed screen instrumented with
tracelens. The banner shows whether capture is recording. In release builds it
shows "off", because capture refuses to start.

```bash
flutter run --profile        # recording; open the tracelens tab in DevTools
flutter run --release        # banner shows capture refused
```

**Load feed** reads the first page and its labels one by one (an N+1 the
rules flag as Q02) and captures plans with `PlanProbe` (Q04 shows the label
scan). **Measure overhead** compares an uninstrumented copy of the database
with the instrumented one in alternating pairs and prints the median; use it
in profile mode (see [Performance](https://tracelens.kyawzayartun.com/concepts/performance/)).
