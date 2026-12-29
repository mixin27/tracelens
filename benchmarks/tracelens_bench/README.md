# tracelens_bench

Overhead benchmarks and the soak test for tracelens. Not published. Synthetic
data only. Method and results: [docs/performance.md](../../docs/performance.md) and
[Performance](https://tracelens.kyawzayartun.com/concepts/performance/).

```bash
dart run bin/overhead.dart [--runs 30] [--warmups 5] [--json out.json]
dart run bin/soak.dart [--minutes 30] [--rate 80] [--out soak.json]

# AOT (sqlite3 uses build hooks, so use `dart build`, not `dart compile`)
dart build cli -t bin/overhead.dart && build/cli/*/bundle/bin/overhead
```

`tool/profile_hot_path.dart` breaks down the per-call capture cost.
