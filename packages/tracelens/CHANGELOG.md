## 1.0.0

First release: a development-time profiler (capture refuses to start in release builds).

### Development history (M1–M5)

- M2: observeStream, instant events, TraceContext for cross-isolate traces.
- M3: ext.tracelens.state (VM protocol 2), snapshot(includeEvents:), shared formatDuration/formatBucket, DevTools extension in extension/devtools.
- M4: annotate() for keyed-data dictionaries (`#` names, never labels), elapsedUs.
- M5: validated labels are cached (faster capture); end attributes merged in place.
