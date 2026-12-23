import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_cli/tracelens_cli.dart';
import 'package:tracelens_sql/tracelens_sql.dart';
import 'package:tracelens_devtools/src/data/controller.dart';
import 'package:tracelens_devtools/src/data/live_client.dart';
import 'package:tracelens_devtools/src/model/view_model.dart';

import 'support.dart';

void main() {
  group('LiveSessionClient', () {
    test('mirrors a session incrementally; matches the export', () async {
      final lens = testLens();
      final client = LiveSessionClient(bridgeCall(lens), lens.session!);
      await feedWorkload(lens, labels: 3);
      final first = await client.poll();
      expect(first.snapshot.events, hasLength(5));
      await feedWorkload(lens, labels: 3);
      final second = await client.poll();
      expect(second.snapshot.events.map((e) => e.seq).toList(), [
        for (var i = 1; i <= 10; i++) i,
      ]);
      expect(
        jsonEncode(second.snapshot.toJson()),
        jsonEncode(lens.snapshot().toJson()),
      );
      expect(second.lostEvents, 0);
    });

    test('pages past the 200-event limit', () async {
      final lens = testLens();
      await feedWorkload(lens, labels: 450);
      final update = await LiveSessionClient(
        bridgeCall(lens),
        lens.session!,
      ).poll();
      expect(update.snapshot.events, hasLength(452));
    });

    test('counts events evicted before the panel read them', () async {
      final lens = testLens(maxEvents: 100);
      await feedWorkload(lens, labels: 148); // 150 events
      final update = await LiveSessionClient(
        bridgeCall(lens),
        lens.session!,
      ).poll();
      expect(update.lostEvents, 50);
      expect(update.snapshot.events, hasLength(100));
      expect(update.snapshot.completeness.droppedEvents, 50);
    });

    test('bounds the panel buffer and counts trimmed events', () async {
      final lens = testLens();
      final client = LiveSessionClient(
        bridgeCall(lens),
        lens.session!,
        maxEvents: 20,
      );
      await feedWorkload(lens, labels: 28);
      final update = await client.poll();
      expect(update.snapshot.events, hasLength(20));
      expect(update.trimmedEvents, 10);
      // Aggregates still count every call.
      expect(
        update.snapshot.aggregates.fold<int>(0, (a, x) => a + x.count),
        30,
      );
    });

    test('a cleared session restarts the mirror', () async {
      final lens = testLens();
      final client = LiveSessionClient(bridgeCall(lens), lens.session!);
      await feedWorkload(lens, labels: 3);
      await client.poll();
      lens.clear();
      await feedWorkload(lens, labels: 1);
      final update = await client.poll();
      expect(update.restarted, isTrue);
      expect(update.snapshot.events, hasLength(3));
    });

    test('hello reports protocol compatibility', () {
      expect(
        HelloResult.fromJson({
          'protocol': {'min': 1, 'max': 1},
        }).compatible,
        isFalse,
      );
      expect(HelloResult.fromJson({'protocol': 'junk'}).compatible, isFalse);
      expect(
        HelloResult.fromJson({
          'protocol': {'min': 2, 'max': 3},
          'sessions': [
            {'session': 's1', 'enabled': true},
            {'session': 7},
          ],
        }).sessions.single.session,
        's1',
      );
    });
  });

  group('PanelController', () {
    test('connects, goes live, freezes and resumes', () async {
      final lens = testLens();
      await feedWorkload(lens, labels: 2);
      final c = PanelController(pollInterval: const Duration(hours: 1));
      addTearDown(c.dispose);
      await c.connect(bridgeCall(lens));
      expect(c.status, PanelStatus.live);
      expect(c.snapshot!.events, hasLength(4));
      c.freeze();
      expect(c.status, PanelStatus.frozen);
      await feedWorkload(lens, labels: 2);
      await c.pollNow(); // ignored while frozen
      expect(c.snapshot!.events, hasLength(4));
      await c.resume();
      expect(c.status, PanelStatus.live);
      expect(c.snapshot!.events, hasLength(8));
    });

    test('no session and incompatible app are explained', () async {
      final off = TraceLens.off();
      final c = PanelController(pollInterval: const Duration(hours: 1));
      addTearDown(c.dispose);
      await c.connect(bridgeCall(off));
      expect(c.status, PanelStatus.noSession);
      expect(c.message, contains('release builds'));

      final c2 = PanelController(pollInterval: const Duration(hours: 1));
      addTearDown(c2.dispose);
      await c2.connect(
        bridgeCall(
          testLens(),
          hello: {
            'protocol': {'min': 1, 'max': 1},
            'toolVersion': '0.0.1',
          },
        ),
      );
      expect(c2.status, PanelStatus.incompatible);
      expect(c2.message, contains('0.0.1'));
    });

    test('disconnect is reported and retried', () async {
      final lens = testLens();
      var fail = false;
      final call = bridgeCall(lens);
      final c = PanelController(pollInterval: const Duration(hours: 1));
      addTearDown(c.dispose);
      await c.connect((m, a) => fail ? throw StateError('gone') : call(m, a));
      fail = true;
      await c.pollNow();
      expect(c.status, PanelStatus.disconnected);
    });

    test(
      'imports a valid file; rejects corrupt ones without losing view',
      () async {
        final lens = testLens();
        await feedWorkload(lens);
        final bytes = utf8.encode(jsonEncode(lens.snapshot().toJson()));
        final c = PanelController();
        addTearDown(c.dispose);
        expect(c.importBytes('feed.tracelens.json', bytes), isTrue);
        expect(c.status, PanelStatus.imported);
        expect(c.importName, 'feed.tracelens.json');

        expect(
          c.importBytes('bad.json', utf8.encode('{"schema": 99}')),
          isFalse,
        );
        expect(c.problems.single, contains('Unsupported'));
        expect(c.importBytes('bad.json', [0xff, 0xfe]), isFalse);
        expect(c.problems.single, contains('Not valid'));
        expect(c.importBytes('x.json', utf8.encode('{"schema":1}')), isFalse);
        expect(c.problems, isNotEmpty);
        // The previous view is kept.
        expect(c.status, PanelStatus.imported);
        expect(c.snapshot!.events, hasLength(14));
      },
    );
  });

  test('imported view matches the CLI report for the same file', () async {
    final lens = testLens();
    await feedWorkload(lens);
    final text = jsonEncode(lens.snapshot().toJson());
    final c = PanelController();
    addTearDown(c.dispose);
    c.importBytes('f.json', utf8.encode(text));

    final dir = await Directory.systemTemp.createTemp('tracelens_panel');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/f.tracelens.json')..writeAsStringSync(text);
    final out = StringBuffer();
    final code = await runCli(
      ['report', '--format', 'json', '--top', '100', file.path],
      out: out,
      err: StringBuffer(),
    );
    expect(code, 0);
    final cli = jsonDecode(out.toString()) as Map<String, Object?>;
    final cliRows = [
      for (final r in cli['rows'] as List)
        if ((r as Map)['kind'].toString().startsWith('db.'))
          '${r['label']}|${r['count']}|${r['totalUs']}|${r['maxUs']}',
    ];
    final panelRows = [
      for (final r in queryRows(c.summary!))
        '${r.summary.label}|${r.summary.count}|${r.summary.totalUs}|'
            '${r.summary.maxUs}',
    ];
    expect(panelRows, cliRows);
  });

  test('panel findings equal `tracelens findings --format json`', () async {
    final lens = testLens();
    await feedWorkload(lens, plan: true);
    final text = jsonEncode(lens.snapshot().toJson());
    final c = PanelController();
    addTearDown(c.dispose);
    expect(c.importBytes('f.json', utf8.encode(text)), isTrue);

    final dir = await Directory.systemTemp.createTemp('tracelens_panel');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/f.tracelens.json')..writeAsStringSync(text);
    final out = StringBuffer();
    expect(
      await runCli(
        ['findings', '--format', 'json', file.path],
        out: out,
        err: StringBuffer(),
      ),
      0,
    );
    final panel = analyzeSql(c.summary!.snapshot).toJson();
    expect(jsonDecode(out.toString()), jsonDecode(jsonEncode(panel)));
    final rules = [
      for (final f in panel['findings']! as List) (f as Map)['rule'],
    ];
    expect(rules, containsAll(['Q02', 'Q04']));
  });
}
