## 1.0.0

First release. A profiler for development: capture refuses to start in
release and product builds.

- `TraceLens.local()` records traces, spans and events in a bounded buffer.
  `TraceLens.off()` records nothing and adds almost no cost.
- Trace your own operations with `trace` and `traceSync`, follow streams with
  `observeStream`, and mark moments with `instant`.
- Follow one operation across isolates with `exportContext`, `runWithContext`
  and `TraceContext`.
- Name keyed data with `annotate`, kept in dictionaries apart from labels.
- Export a session as a versioned `.tracelens.json` file with `snapshot()`.
  The export says what was dropped or truncated when a limit was reached.
- VM service extensions serve the session to the DevTools tab, which ships in
  `extension/devtools`.
- Labels are validated, and bind values, rows, raw SQL, paths and error text
  are never stored.
