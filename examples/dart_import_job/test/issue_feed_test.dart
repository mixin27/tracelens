import 'dart:convert';
import 'dart:io';

import 'package:dart_import_job/issue_feed.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;

import 'package:drift/native.dart';
import 'package:test/test.dart';
import 'package:tracelens_cli/tracelens_cli.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

void main() {
  test('reference fixture results and expected trace structure', () async {
    final lens = TraceLens.localForTesting(
      config: const LocalConfig(exposeVmService: false),
      productBuild: false,
    );
    final db = IssueDb(
      NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
    );
    await lens.trace('import.issues', () => importIssues(db));
    final r = await runFeed(db, lens);
    await db.close();

    // Fixture values from docs/archive/original-spec.md §9.
    expect(r.firstPage, hasLength(50));
    expect(r.firstPage.last.id, 11754);
    expect(r.firstPage.last.updated, 1175);
    expect(r.allIds, hasLength(2400));
    expect(r.pages, 48);
    expect(r.allIds.toSet(), hasLength(2400));

    final snap = lens.snapshot();
    final spans = {
      for (final e in snap.events.where((e) => e.kind == 'app.span')) e.name: e,
    };
    int callsUnder(String name) => snap.events
        .where((e) => e.kind == dbCallKind && e.parent == spans[name]!.span)
        .length;
    expect(callsUnder('feed.labels.n_plus_one'), 50);
    expect(callsUnder('feed.labels.grouped'), 1);
    expect(callsUnder('feed.all_pages'), 49); // 48 pages + final empty read

    final batch = snap.events.firstWhere((e) => e.kind == dbBatchKind);
    expect(batch.attrs['statements'], 36000);
  });

  test(
    'issue-feed findings: positives, negative controls, CLI parity',
    () async {
      final lens = TraceLens.localForTesting(
        config: const LocalConfig(exposeVmService: false),
        productBuild: false,
      );
      final db = IssueDb(
        NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
      );
      await lens.trace('import.issues', () => importIssues(db));
      await runFeed(db, lens);
      await db.close();

      // Through the import path, as the CLI and the panel read it.
      final text = jsonEncode(lens.snapshot().toJson());
      final snap = SessionSnapshot.fromJson(jsonDecode(text));
      final shapes = snap.dictionaries[sqlShapeDictionary]!;
      String shapeOf(String prefix) =>
          shapes.entries.singleWhere((e) => e.value.startsWith(prefix)).key;
      final labels = shapeOf('SELECT name FROM issue_label');
      final grouped = shapeOf('SELECT issue_id, name FROM issue_label');
      final nextPage = shapes.entries
          .singleWhere((e) => e.value.contains('(updated, id) <'))
          .key;
      final firstPage = shapes.entries
          .singleWhere(
            (e) =>
                e.value.contains('LIMIT') && !e.value.contains('(updated, id)'),
          )
          .key;

      final a = analyzeSql(snap);
      Finding? find(String rule, String group) => a.findings
          .where((f) => f.rule == rule && f.group == group)
          .firstOrNull;

      // Plans: label lookup scans; first page scans and sorts (before the
      // index); keyset pages use the index.
      final plans = plansIn(snap.dictionaries);
      expect(plans[labels]!.fullScans.single.table, 'issue_label');
      expect(plans[firstPage]!.tempBTrees, hasLength(1));
      expect(plans[nextPage]!.nodes.single.index, 'issue_feed');

      // Positives.
      final n1 = find('Q02', labels)!;
      expect(n1.parentName, 'feed.labels.n_plus_one');
      expect(n1.impact['maxPerParent'], 50);
      expect(n1.confidence, Confidence.high);
      final scan = find('Q04', labels)!;
      expect(scan.severity, isNot(Severity.info));
      expect(scan.impact['calls'], 50);
      // A single first-page read under a scanning plan is informational; the
      // second read ran after CREATE INDEX and is not attributed to that plan.
      final first = find('Q04', firstPage)!;
      expect(first.severity, Severity.info);
      expect(first.impact['callsUnderPlan'], 1);
      expect(first.impact['calls'], 2);
      expect(first.limitations.join(), contains('after a schema change'));

      // Negative controls.
      expect(find('Q02', grouped), isNull); // the N+1 fix
      expect(find('Q02', nextPage), isNull); // 48 pages, one per loop step
      expect(find('Q04', nextPage), isNull); // indexed plan
      expect(a.findings.where((f) => f.rule == 'Q03'), isEmpty); // LIMIT 50

      // CLI on the exported file gives the same findings.
      final dir = Directory.systemTemp.createTempSync('issue_feed');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/feed.tracelens.json')
        ..writeAsStringSync(text);
      final out = StringBuffer();
      expect(
        await runCli(
          ['findings', '--format', 'json', file.path],
          out: out,
          err: StringBuffer(),
        ),
        ExitCodes.ok,
      );
      expect(jsonDecode(out.toString()), jsonDecode(jsonEncode(a.toJson())));
    },
  );
}
