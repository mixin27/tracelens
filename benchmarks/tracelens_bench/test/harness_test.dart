import 'package:test/test.dart';
import 'package:tracelens_bench/harness.dart';
import 'package:tracelens_bench/scenarios.dart';

final class _Fixed implements Runner {
  _Fixed(this.us);
  final int us;
  @override
  Future<void> run() async {
    final sw = Stopwatch()..start();
    while (sw.elapsedMicroseconds < us) {}
  }

  @override
  Future<void> close() async {}
}

void main() {
  test('quantiles and paired summary', () {
    expect(median([3, 1, 2]), 2);
    expect(quantile([1, 2, 3, 4, 5], .25), 2);
    final r = PairedResult(
      scenario: 's',
      variant: 'v',
      baselineUs: [100, 100, 100, 100],
      monitoredUs: [110, 105, 120, 110],
      callsPerRun: 10,
    );
    expect(r.medianPct, 10);
    expect(r.medianUsPerCall, 1);
    expect(r.toJson()['runs'], 4);
  });

  test('measurePaired alternates and detects a slower runner', () async {
    final r = await measurePaired(
      scenario: 's',
      variant: 'v',
      baseline: _Fixed(2000),
      monitored: _Fixed(3000),
      callsPerRun: 1,
      warmups: 1,
      runs: 6,
    );
    expect(r.baselineUs, hasLength(6));
    expect(r.medianPct, greaterThan(20));
  });

  for (final driver in Driver.values) {
    test('${driver.name}: every variant runs every workload', () async {
      for (final variant in Variant.values) {
        for (final w in Workload.values) {
          final runner = await openRunner(driver, variant, w);
          await runner.run();
          await runner.close();
        }
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }
}
