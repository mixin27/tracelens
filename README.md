# tracelens

**Find where your Dart and Flutter app actually spends its time, starting with the database.**

> **Status: 1.0.0.** A development-time profiler, validated on the Dart VM
> (macOS, Linux CI) and the Android emulator. Physical devices and iOS are not
> yet validated; see [docs/roadmap.md](docs/roadmap.md).
>
> **Documentation: [tracelens.kyawzayartun.com](https://tracelens.kyawzayartun.com)**

tracelens is an open-source profiler for Flutter apps and standalone Dart
programs. When a screen loads slowly, a request takes too long or a batch job
crawls, tracelens shows you how much of that time went to database calls,
repeated queries, result processing and your own code. You can follow one
operation from start to finish.

The first module targets **SQLite through Drift and sqflite**, because slow
queries over large datasets are the most common pain point. The core is
generic, and other modules (HTTP, isolates and more) can plug into the same
trace model later.

## What it does

- **Trace operations** such as `feed.load` or `import.batch`, with nested spans
  and the database calls made inside them.
- **Capture Drift and sqflite calls** with timing, row counts and outcome, plus
  transactions, batches, cursors and Drift watch streams.
- **Keep data private by design**: SQL is turned into a sanitized *shape* when
  it is captured. Bind values, row contents, paths and error text are never stored.
- **Show it in a DevTools tab**: a queries table, query detail and a trace
  timeline. Import a saved session when there is no live connection.
- **Export sessions** to a versioned `.tracelens.json` file and summarize them
  with a CLI, without needing Flutter.
- **Point out likely problems** with evidence: slow or dominant queries, N+1
  patterns, large or unbounded results, and full scans or temporary sorts
  found in the query plan.

It is a **development-time** tool. Capture refuses to start in release or
product builds. With capture on, each database call costs about 2–6 µs of
extra CPU time; with it off, nothing measurable (see
[docs/performance.md](docs/performance.md)).

## Quick start (Drift)

```bash
flutter pub add tracelens tracelens_drift
```

```dart
final lens = TraceLens.local(); // refuses to start in release builds

final db = AppDatabase(
  driftDatabase(name: 'app')
      .interceptWith(TraceLensDriftInterceptor(lens, database: 'main')),
);

await lens.trace('feed.load', () => db.loadFeed());
```

Run the app in debug or profile mode and open the **tracelens** tab in
DevTools. For sqflite, use `tracelens_sqflite`; for exported sessions, the
`tracelens_cli` package. See the package READMEs and
[examples/](examples/).

## Why not an existing tool?

| Tool | What it is for |
|---|---|
| Drift's DevTools extension, sqflite viewers | Browsing schema and data |
| Flutter DevTools Performance / CPU profiler | Frames and CPU samples, without database context |
| **tracelens** | Cost and attribution: which operation made which queries, how long they took, and what to try |

tracelens complements these tools and does not replace them.

## Packages

| Package | Purpose |
|---|---|
| `tracelens` | Core: trace/span API, bounded capture, VM service bridge, session export, DevTools extension assets |
| `tracelens_sql` | SQL shape sanitizer, database event types, SQLite plan parser, SQL rules (pure Dart, web-safe) |
| `tracelens_drift` | Drift `QueryInterceptor` adapter and watch-stream observer |
| `tracelens_sqflite` | `sqflite_common` adapter (mobile sqflite or `sqflite_common_ffi`) |
| `tracelens_cli` | `tracelens validate` / `report` / `findings` for exported sessions |

## Documentation

The user guide lives at
[tracelens.kyawzayartun.com](https://tracelens.kyawzayartun.com) (source in
[site/](site/)). The design record stays in `docs/`:

- [Architecture](docs/architecture.md)
- [Privacy model](docs/privacy.md)
- [Driver integration notes](docs/drivers.md)
- [DevTools extension](docs/devtools.md)
- [Rules and query plans](docs/rules.md)
- [Performance](docs/performance.md)
- [Roadmap](docs/roadmap.md)
- [Architecture decision records](docs/adr/)

## Contributing

Contributions are welcome, including at this early stage. Start with
[CONTRIBUTING.md](CONTRIBUTING.md). Please report privacy leaks privately as
described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
