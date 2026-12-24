/// Paired overhead measurement: baseline and monitored runs alternate (ABBA)
/// on the same machine, and the per-pair difference is summarized.
library;

/// One measured variant of a scenario.
abstract interface class Runner {
  /// Runs the workload once and completes when done.
  Future<void> run();

  /// Releases resources.
  Future<void> close();
}

/// Result of comparing [monitored] with [baseline].
final class PairedResult {
  PairedResult({
    required this.scenario,
    required this.variant,
    required this.baselineUs,
    required this.monitoredUs,
    required this.callsPerRun,
  });

  final String scenario;
  final String variant;

  /// Per-run durations in µs, in pair order.
  final List<int> baselineUs;
  final List<int> monitoredUs;

  /// Database calls per run (for per-call cost).
  final int callsPerRun;

  List<double> get _pctDiffs => [
    for (var i = 0; i < baselineUs.length; i++)
      (monitoredUs[i] - baselineUs[i]) / baselineUs[i] * 100,
  ];

  /// Median paired difference in percent.
  double get medianPct => median(_pctDiffs);

  /// Interquartile range of the paired difference in percent.
  (double, double) get iqrPct =>
      (quantile(_pctDiffs, .25), quantile(_pctDiffs, .75));

  int get medianBaselineUs =>
      median(baselineUs.map((e) => e.toDouble()).toList()).round();
  int get medianMonitoredUs =>
      median(monitoredUs.map((e) => e.toDouble()).toList()).round();

  /// Median paired difference per database call, in µs.
  double get medianUsPerCall => median([
    for (var i = 0; i < baselineUs.length; i++)
      (monitoredUs[i] - baselineUs[i]) / callsPerRun,
  ]);

  Map<String, Object?> toJson() => {
    'scenario': scenario,
    'variant': variant,
    'runs': baselineUs.length,
    'callsPerRun': callsPerRun,
    'medianBaselineUs': medianBaselineUs,
    'medianMonitoredUs': medianMonitoredUs,
    'medianPct': double.parse(medianPct.toStringAsFixed(2)),
    'iqrPct': [
      double.parse(iqrPct.$1.toStringAsFixed(2)),
      double.parse(iqrPct.$2.toStringAsFixed(2)),
    ],
    'medianUsPerCall': double.parse(medianUsPerCall.toStringAsFixed(3)),
  };
}

double median(List<double> xs) => quantile(xs, .5);

double quantile(List<double> xs, double q) {
  final s = [...xs]..sort();
  if (s.isEmpty) return double.nan;
  final pos = (s.length - 1) * q;
  final lo = pos.floor();
  final hi = pos.ceil();
  return s[lo] + (s[hi] - s[lo]) * (pos - lo);
}

Future<int> _time(Runner r) async {
  final sw = Stopwatch()..start();
  await r.run();
  return sw.elapsedMicroseconds;
}

/// Runs [warmups] unmeasured rounds, then [runs] measured pairs in ABBA order.
Future<PairedResult> measurePaired({
  required String scenario,
  required String variant,
  required Runner baseline,
  required Runner monitored,
  required int callsPerRun,
  int warmups = 5,
  int runs = 30,
}) async {
  for (var i = 0; i < warmups; i++) {
    await baseline.run();
    await monitored.run();
  }
  final b = <int>[];
  final m = <int>[];
  for (var i = 0; i < runs; i++) {
    if (i.isEven) {
      b.add(await _time(baseline));
      m.add(await _time(monitored));
    } else {
      m.add(await _time(monitored));
      b.add(await _time(baseline));
    }
  }
  return PairedResult(
    scenario: scenario,
    variant: variant,
    baselineUs: b,
    monitoredUs: m,
    callsPerRun: callsPerRun,
  );
}
