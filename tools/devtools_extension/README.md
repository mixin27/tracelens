# tracelens DevTools extension

Source of the tracelens tab in Dart & Flutter DevTools. It ships inside the
core package (`packages/tracelens/extension/devtools`), so any app that
depends on a tracelens adapter gets the tab. It is not published on its own.

## What it shows

- **Findings.** Rules Q01–Q04 (see [the rules](https://tracelens.kyawzayartun.com/rules/overview/)), ranked by severity,
  with evidence, limitations, an experiment and a recheck. "Open query" and
  "Timeline" jump to the shape or the parent span.
- **Queries.** Grouped shapes (all observed calls, including evicted ones,
  computed with the same `SessionSummary` as `tracelens_cli report`) or
  individual retained calls. Sort, filter, select with the arrow keys.
- **Query detail.** Sanitized shape, numbers, p50/p95 as histogram buckets,
  timing boundary, distribution (with a text equivalent), the parents that
  ran it (repeated calls are flagged as a possible N+1), retained calls, and
  the captured plan with its provenance, and why a field is unavailable.
- **Timeline.** Traces, longest first. App, db and stream lanes on one clock,
  with wall time, db-in-flight time, summed db time and time with no db call
  in flight. There is a text view as well.
- **Import.** Load a `.tracelens.json` file when no app is connected. The
  file is validated like any untrusted input (64 MiB limit) and stays in the
  browser.

States: not connected, connecting, no session (capture off or release
build), incompatible version, live, frozen view (the app keeps recording),
disconnected (retrying), imported, rejected file.

The panel only calls the read-only `ext.tracelens.hello`, `read` and `state`
methods. It never sends SQL or changes anything in the app.

## Develop

```bash
flutter test                                    # data layer and widgets (VM)
../../tool/build_devtools_extension.sh          # build + validate into core
```

Everything under `lib/src` is plain Flutter, without DevTools imports, so it
runs in `flutter test`. Only `lib/main.dart` uses `devtools_extensions`.

To try it live, run an app with the VM service and open DevTools:

```bash
cd ../../examples/dart_import_job
dart run --observe bin/dart_import_job.dart --serve
dart devtools        # open the printed URL, connect, open the tracelens tab
```
