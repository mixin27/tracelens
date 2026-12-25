/// Measures tracelens overhead with paired, alternating runs.
///
///     dart run bin/overhead.dart [--runs 30] [--warmups 5] [--json out.json]
///     dart compile exe bin/overhead.dart -o build/overhead && build/overhead
///
/// For each driver and workload, compares the uninstrumented baseline with:
/// another baseline (noise floor), the adapter with capture off, and local
/// capture. Synthetic data only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:tracelens_bench/harness.dart';
import 'package:tracelens_bench/scenarios.dart';

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('runs', defaultsTo: '30')
    ..addOption('warmups', defaultsTo: '5')
    ..addMultiOption(
      'driver',
      allowed: ['drift', 'sqflite', 'driftIsolate', 'sqfliteIsolate'],
      defaultsTo: ['drift', 'sqflite', 'driftIsolate', 'sqfliteIsolate'],
    )
    ..addMultiOption(
      'workload',
      allowed: ['feed', 'point', 'writes'],
      defaultsTo: ['feed', 'point', 'writes'],
    )
    ..addOption('json', help: 'Write results to this file.');
  final args = parser.parse(arguments);
  final runs = int.parse(args.option('runs')!);
  final warmups = int.parse(args.option('warmups')!);

  final env = {
    'dart': Platform.version.split(' ').first,
    'os': '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    'cpus': Platform.numberOfProcessors,
    'mode': const bool.fromEnvironment('dart.vm.product') ? 'aot' : 'jit',
    'runs': runs,
    'warmups': warmups,
  };
  stdout.writeln('tracelens overhead · ${jsonEncode(env)}');
  stdout.writeln(
    '${'driver'.padRight(14)} ${'workload'.padRight(7)} ${'variant'.padRight(9)}'
    '${'base'.padLeft(10)}${'mon'.padLeft(10)}${'median'.padLeft(9)}'
    '${'IQR'.padLeft(17)}${'µs/call'.padLeft(9)}',
  );

  final results = <PairedResult>[];
  for (final d in args.multiOption('driver')) {
    final driver = Driver.values.byName(d);
    for (final w in args.multiOption('workload')) {
      final workload = Workload.values.byName(w);
      for (final (name, variant) in [
        ('noise', Variant.baseline),
        ('off', Variant.off),
        ('local', Variant.local),
      ]) {
        final baseline = await openRunner(driver, Variant.baseline, workload);
        final monitored = await openRunner(driver, variant, workload);
        final r = await measurePaired(
          scenario: '$d/$w',
          variant: name,
          baseline: baseline,
          monitored: monitored,
          callsPerRun: workload.calls,
          warmups: warmups,
          runs: runs,
        );
        await baseline.close();
        await monitored.close();
        results.add(r);
        final (lo, hi) = r.iqrPct;
        stdout.writeln(
          '${d.padRight(14)} ${w.padRight(7)} ${name.padRight(9)}'
          '${'${(r.medianBaselineUs / 1000).toStringAsFixed(2)}ms'.padLeft(10)}'
          '${'${(r.medianMonitoredUs / 1000).toStringAsFixed(2)}ms'.padLeft(10)}'
          '${'${r.medianPct.toStringAsFixed(1)}%'.padLeft(9)}'
          '${'[${lo.toStringAsFixed(1)}, ${hi.toStringAsFixed(1)}]%'.padLeft(17)}'
          '${r.medianUsPerCall.toStringAsFixed(2).padLeft(9)}',
        );
      }
    }
  }
  final out = args.option('json');
  if (out != null) {
    File(out).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'environment': env,
        'results': [for (final r in results) r.toJson()],
      }),
    );
  }
}
