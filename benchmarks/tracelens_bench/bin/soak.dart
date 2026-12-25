/// Soak test: sustained capture with a simulated live panel.
///
///     dart run bin/soak.dart [--minutes 30] [--rate 80] [--out file.json]
///
/// Runs traced Drift work at about `rate` events per second, including
/// deliberate churn (more distinct shapes and span names than the limits
/// allow). Every second it reads new events and the session state through
/// the VM bridge bodies, as the DevTools panel does. It samples memory and
/// checks at the end that every bound held and the export is valid.
/// Synthetic data only. Exits with 1 when a check fails.
// The soak calls the VM bridge bodies directly (what the service extensions
// return) and reads internal sequence numbers to check the reader.
// ignore_for_file: invalid_use_of_visible_for_testing_member, invalid_use_of_internal_member
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
// The bridge bodies are what the VM service extensions return.
// ignore: implementation_imports
import 'package:tracelens/src/vm_bridge.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_bench/scenarios.dart' show BenchDb;
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

Future<void> main(List<String> arguments) async {
  final args =
      (ArgParser()
            ..addOption('minutes', defaultsTo: '30')
            ..addOption(
              'rate',
              defaultsTo: '80',
              help: 'Target events per second.',
            )
            ..addOption('out', help: 'Write the soak report (JSON) here.')
            ..addOption(
              'min-events',
              defaultsTo: '100000',
              help:
                  'Events the run must produce (lower it for short smoke runs).',
            ))
          .parse(arguments);
  final minutes = double.parse(args.option('minutes')!);
  final rate = int.parse(args.option('rate')!);
  final minEvents = int.parse(args.option('min-events')!);
  const config = LocalConfig(exposeVmService: false);

  final lens = TraceLens.localForTesting(config: config, productBuild: false);
  final db = BenchDb(
    NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
  );
  await db.customStatement(
    'CREATE TABLE issue(id INTEGER PRIMARY KEY, team INTEGER NOT NULL, '
    'title TEXT NOT NULL)',
  );
  await db.transaction(() async {
    for (var i = 1; i <= 2000; i++) {
      await db.customInsert(
        'INSERT INTO issue VALUES (?, ?, ?)',
        variables: [Variable(i), Variable(i % 8), Variable('Item $i')],
      );
    }
  });
  lens.clear();

  final total = Duration(milliseconds: (minutes * 60000).round());
  final clock = Stopwatch()..start();
  final samples = <Map<String, Object?>>[];
  var afterSeq = 0;
  var gaps = 0;
  var readEvents = 0;
  var maxStateBytes = 0;
  var maxPageBytes = 0;
  var maxPollUs = 0;
  var tick = 0;
  var nextPoll = Duration.zero;
  var nextSample = Duration.zero;
  final sampleEvery = Duration(
    seconds: (total.inSeconds / 60).clamp(1, 30).round(),
  );

  void poll() {
    final sw = Stopwatch()..start();
    var gen = -1;
    while (true) {
      final page = VmBridge.read(lens, afterSeq: afterSeq);
      final text = jsonEncode(page);
      if (text.length > maxPageBytes) maxPageBytes = text.length;
      if (page['gap'] == true) gaps++;
      final events = page['events']! as List;
      readEvents += events.length;
      afterSeq = page['nextSeq']! as int;
      gen = page['generation']! as int;
      if (page['more'] != true) break;
    }
    final state = jsonEncode(VmBridge.state(lens));
    if (state.length > maxStateBytes) maxStateBytes = state.length;
    assert(gen >= 0);
    final us = sw.elapsedMicroseconds;
    if (us > maxPollUs) maxPollUs = us;
  }

  Map<String, Object?> sample() {
    final snap = lens.snapshot();
    final c = snap.completeness;
    return {
      'atS': clock.elapsed.inSeconds,
      'rssMiB': (ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(1),
      'lastSeq': lens.lastSeq,
      'retained': snap.events.length,
      'retainedBytes': snap.events.fold<int>(0, (t, e) => t + e.estimatedBytes),
      'groups': snap.aggregates.length,
      'shapes': snap.dictionaries[sqlShapeDictionary]?.length ?? 0,
      'dropped': c.droppedEvents,
      'groupOverflow': c.groupOverflow,
      'dictionaryOverflow': c.dictionaryOverflow,
      'activeOverflow': c.activeOverflow,
    };
  }

  stdout.writeln(
    'soak: ${minutes}min at ~$rate events/s, limits '
    '${config.maxEvents} events / ${config.maxBytes} bytes / '
    '${config.maxGroups} groups / ${config.maxDictionaryEntries} entries',
  );
  while (clock.elapsed < total) {
    tick++;
    // One unit of work: a trace with reads, a write and churn. About 8
    // events (1 span + 7 calls).
    await lens.trace('soak.tick', () async {
      final team = tick % 8;
      await db
          .customSelect(
            'SELECT id, title FROM issue WHERE team = ? ORDER BY id LIMIT 20',
            variables: [Variable(team)],
          )
          .get();
      for (var i = 0; i < 3; i++) {
        await db
            .customSelect(
              'SELECT title FROM issue WHERE id = ?',
              variables: [Variable(1 + (tick * 7 + i) % 2000)],
            )
            .get();
      }
      // Shape churn: a new alias every tick, until the dictionary is full.
      await db
          .customSelect(
            'SELECT id AS c${tick % 3000} FROM issue WHERE id = ?',
            variables: [Variable(1 + tick % 2000)],
          )
          .get();
      await db.customUpdate(
        'UPDATE issue SET title = ? WHERE id = ?',
        variables: [Variable('Item ${tick % 2000}'), Variable(1 + tick % 2000)],
      );
      // Span-name churn (bounded labels, many groups).
      lens.end(lens.begin('app.mark', name: 'soak.mark.${tick % 1000}'));
    });
    final now = clock.elapsed;
    if (now >= nextPoll) {
      poll();
      nextPoll = now + const Duration(seconds: 1);
    }
    if (now >= nextSample) {
      final s = sample();
      samples.add(s);
      stdout.writeln(jsonEncode(s));
      nextSample = now + sampleEvery;
    }
    // Pace to the target rate (about 8 events per tick).
    final due = Duration(microseconds: (tick * 8 * 1e6 / rate).round());
    final ahead = due - clock.elapsed;
    if (ahead > Duration.zero) await Future<void>.delayed(ahead);
  }
  poll();
  samples.add(sample());
  await db.close();

  // Export and validate like a user would.
  final exported = jsonEncode(lens.snapshot().toJson());
  final parsed = SessionSnapshot.fromJson(jsonDecode(exported));
  final rulesSw = Stopwatch()..start();
  final analysis = analyzeSql(parsed);
  final rulesUs = rulesSw.elapsedMicroseconds;

  final last = samples.last;
  final quarter = samples[(samples.length / 4).floor()];
  double mib(Map<String, Object?> s) => double.parse(s['rssMiB']! as String);
  final rssGrowth = mib(last) - mib(quarter);
  final checks = <String, bool>{
    'at least $minEvents events produced':
        (last['lastSeq']! as int) >= minEvents,
    'retained events within maxEvents': samples.every(
      (s) => (s['retained']! as int) <= config.maxEvents,
    ),
    'retained bytes within maxBytes': samples.every(
      (s) => (s['retainedBytes']! as int) <= config.maxBytes,
    ),
    'groups within maxGroups (+ overflow groups)': samples.every(
      (s) => (s['groups']! as int) <= config.maxGroups + 8,
    ),
    'shapes within maxDictionaryEntries': samples.every(
      (s) => (s['shapes']! as int) <= config.maxDictionaryEntries,
    ),
    'overflow is counted, not silent':
        (last['dictionaryOverflow']! as int) > 0 &&
        (last['groupOverflow']! as int) > 0,
    'no leaked active spans': last['activeOverflow'] == 0,
    'RSS growth after the first quarter < 32 MiB': rssGrowth < 32,
    'panel reader saw every retained event or a gap':
        readEvents + (last['dropped']! as int) >= (last['lastSeq']! as int),
    'export re-imports': parsed.events.length == last['retained'],
  };
  final report = {
    'minutes': minutes,
    'rate': rate,
    'dart': Platform.version.split(' ').first,
    'mode': const bool.fromEnvironment('dart.vm.product') ? 'aot' : 'jit',
    'samples': samples.length,
    'final': last,
    'rssGrowthMiB': double.parse(rssGrowth.toStringAsFixed(1)),
    'panel': {
      'readEvents': readEvents,
      'gaps': gaps,
      'maxPageBytes': maxPageBytes,
      'maxStateBytes': maxStateBytes,
      'maxPollUs': maxPollUs,
    },
    'exportBytes': exported.length,
    'rulesUs': rulesUs,
    'findings': analysis.findings.length,
    'checks': checks,
  };
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  final out = args.option('out');
  if (out != null) File(out).writeAsStringSync(jsonEncode(report));
  exitCode = checks.values.every((v) => v) ? 0 : 1;
}
