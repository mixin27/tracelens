// On-device overhead check: the same feed workload on two identical
// databases, one plain and one with the tracelens interceptor, measured in
// alternating (ABBA) pairs. Run it in profile mode; debug timings are not
// representative. Synthetic data only.
import 'package:drift/drift.dart';

import 'feed_data.dart';

/// Result of [measureOverhead].
final class BenchResult {
  BenchResult(this.baselineUs, this.monitoredUs, this.callsPerRun);

  final List<int> baselineUs;
  final List<int> monitoredUs;
  final int callsPerRun;

  static double _median(List<double> xs) {
    final s = [...xs]..sort();
    final mid = s.length ~/ 2;
    return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
  }

  List<double> get _pct => [
    for (var i = 0; i < baselineUs.length; i++)
      (monitoredUs[i] - baselineUs[i]) / baselineUs[i] * 100,
  ];

  double get medianPct => _median(_pct);
  double get medianBaselineMs =>
      _median([for (final b in baselineUs) b / 1000]);
  double get medianMonitoredMs =>
      _median([for (final m in monitoredUs) m / 1000]);
  double get medianUsPerCall => _median([
    for (var i = 0; i < baselineUs.length; i++)
      (monitoredUs[i] - baselineUs[i]) / callsPerRun,
  ]);

  @override
  String toString() =>
      'tracelens overhead: runs ${baselineUs.length}, '
      'baseline ${medianBaselineMs.toStringAsFixed(2)} ms, '
      'monitored ${medianMonitoredMs.toStringAsFixed(2)} ms, '
      'median ${medianPct.toStringAsFixed(1)}%, '
      '${medianUsPerCall.toStringAsFixed(1)} µs/call';
}

/// One feed run: first page, 50 primary-key lookups, 48 keyset pages. Every
/// call uses an index, so calls are short (the worst case for relative
/// overhead). 99 calls. No spans, so only the adapter is compared.
Future<void> _feedRun(GeneratedDatabase db) async {
  var page = await db
      .customSelect(firstPageSql, variables: [Variable(2)])
      .get();
  for (final r in page) {
    await db
        .customSelect(
          'SELECT title FROM issue WHERE id = ?',
          variables: [Variable(r.read<int>('id'))],
        )
        .get();
  }
  for (var i = 0; i < 48 && page.isNotEmpty; i++) {
    final last = page.last;
    page = await db
        .customSelect(
          nextPageSql,
          variables: [
            Variable(2),
            Variable(last.read<int>('updated')),
            Variable(last.read<int>('id')),
          ],
        )
        .get();
  }
}

/// Measures [monitored] against [plain]. Both must hold the same data.
Future<BenchResult> measureOverhead(
  GeneratedDatabase plain,
  GeneratedDatabase monitored, {
  int warmups = 5,
  int runs = 30,
}) async {
  for (var i = 0; i < warmups; i++) {
    await _feedRun(plain);
    await _feedRun(monitored);
  }
  Future<int> time(GeneratedDatabase db) async {
    final sw = Stopwatch()..start();
    await _feedRun(db);
    return sw.elapsedMicroseconds;
  }

  final b = <int>[];
  final m = <int>[];
  for (var i = 0; i < runs; i++) {
    if (i.isEven) {
      b.add(await time(plain));
      m.add(await time(monitored));
    } else {
      m.add(await time(monitored));
      b.add(await time(plain));
    }
  }
  return BenchResult(b, m, 99);
}
