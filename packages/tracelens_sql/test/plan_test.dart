import 'dart:convert';

import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

// Rows captured from SQLite 3.54.0 (`EXPLAIN QUERY PLAN`) on the issue-feed
// schema. Only (id, parent, detail) are used.
const firstPageNoIndex = [
  (4, 0, 'SCAN issue'),
  (21, 0, 'USE TEMP B-TREE FOR ORDER BY'),
];
const firstPageIndexed = [
  (5, 0, 'SEARCH issue USING INDEX issue_feed (team=? AND closed=?)'),
];
const union = [
  (2, 0, 'MERGE (UNION)'),
  (4, 2, 'LEFT'),
  (7, 4, 'SCAN issue'),
  (14, 2, 'RIGHT'),
  (17, 14, 'SCAN issue_label'),
  (23, 14, 'USE TEMP B-TREE FOR ORDER BY'),
];

TraceLens newLens() => TraceLens.localForTesting(
  config: const LocalConfig(exposeVmService: false),
  productBuild: false,
);

void main() {
  group('QueryPlan.parse', () {
    test('classifies scans, temp b-trees and searches', () {
      final p = QueryPlan.parse(firstPageNoIndex);
      expect(p.fullyParsed, isTrue);
      expect(p.fullScans.single.table, 'issue');
      expect(p.tempBTrees.single.detail, 'USE TEMP B-TREE FOR ORDER BY');

      final i = QueryPlan.parse(firstPageIndexed).nodes.single;
      expect(i.op, PlanOp.search);
      expect(i.index, 'issue_feed');
      expect(i.isFullScan, isFalse);

      final pk = QueryPlan.parse([
        (2, 0, 'SEARCH issue USING INTEGER PRIMARY KEY (rowid=?)'),
      ]).nodes.single;
      expect((pk.op, pk.index), (PlanOp.search, null));

      final cov = QueryPlan.parse([
        (3, 0, 'SCAN issue USING COVERING INDEX issue_feed'),
      ]).nodes.single;
      expect(
        (cov.op, cov.covering, cov.isFullScan),
        (PlanOp.scanIndex, true, false),
      );
    });

    test('keeps structure and nesting', () {
      final p = QueryPlan.parse(union);
      expect(p.fullyParsed, isTrue);
      expect(p.fullScans.map((n) => n.table), ['issue', 'issue_label']);
      expect(p.toText(), '''
MERGE (UNION)
  LEFT
    SCAN issue
  RIGHT
    SCAN issue_label
    USE TEMP B-TREE FOR ORDER BY''');
    });

    test('unknown details are kept as text and mark the plan partial', () {
      final p = QueryPlan.parse([(1, 0, 'SOMETHING NEW IN 4.0')]);
      expect(p.nodes.single.op, PlanOp.unknown);
      expect(p.fullyParsed, isFalse);
      expect(QueryPlan.parse(const []).fullyParsed, isFalse);
    });

    test('literals are replaced; non-ASCII and long details are bounded', () {
      expect(
        sanitizePlanDetail("SEARCH t USING INDEX i (a='canary-7731' AND b=42)"),
        'SEARCH t USING INDEX i (a=? AND b=?)',
      );
      expect(sanitizePlanDetail("SCAN t (x=X'00ff')"), 'SCAN t (x=?)');
      expect(sanitizePlanDetail('SCAN tä'), '(unrecognized detail)');
      expect(sanitizePlanDetail('SCAN ${'t' * 500}').length, 200);
      // Identifiers containing digits are kept.
      expect(
        sanitizePlanDetail('SCAN t2 USING INDEX i_3'),
        'SCAN t2 USING INDEX i_3',
      );
    });

    test('caps nodes', () {
      final p = QueryPlan.parse([
        for (var i = 1; i < 100; i++) (i, 0, 'SCAN t$i'),
      ]);
      expect(p.nodes, hasLength(maxPlanNodes));
      expect(p.truncated, isTrue);
    });
  });

  group('encoding', () {
    test('round trip', () {
      final p = QueryPlan.parse(
        union,
        name: 'feed.union',
        sqliteVersion: '3.54.0',
        capturedAtUs: 12,
      );
      final d = QueryPlan.decode(p.encode())!;
      expect(d.toText(), p.toText());
      expect(
        (d.name, d.sqliteVersion, d.capturedAtUs, d.source),
        ('feed.union', '3.54.0', 12, PlanSource.probe),
      );
    });

    test('decode re-sanitizes untrusted text and rejects bad shapes', () {
      final evil = jsonEncode({
        'v': 1,
        'source': 'supplied',
        'nodes': [
          [1, 0, "SEARCH t USING INDEX i (a='canary-7731')"],
        ],
      });
      final d = QueryPlan.decode(evil)!;
      expect(d.nodes.single.detail, isNot(contains('canary')));
      expect(d.source, PlanSource.supplied);
      for (final bad in [
        'nope',
        '{"v":2,"nodes":[]}',
        '{"v":1}',
        '{"v":1,"nodes":[[1,0]]}',
        '{"v":1,"nodes":[["1",0,"x"]]}',
        '[]',
      ]) {
        expect(QueryPlan.decode(bad), isNull, reason: bad);
      }
    });

    test('encode stays within the keyed-data limit', () {
      final p = QueryPlan.parse([
        for (var i = 1; i <= 64; i++) (i, 0, 'SCAN ${'t' * 150}$i'),
      ]);
      final text = p.encode();
      expect(text.length, lessThanOrEqualTo(maxKeyedTextLength));
      expect(QueryPlan.decode(text)!.truncated, isTrue);
    });
  });

  group('PlanProbe', () {
    const sql =
        'SELECT id, updated, title FROM issue WHERE team = ? AND closed = 0 '
        'ORDER BY updated DESC, id DESC LIMIT 50';

    test(
      'stores a sanitized plan under the same shape ID as the call',
      () async {
        final lens = newLens();
        addTearDown(lens.dispose);
        final recorder = SqlRecorder(lens, adapter: 'drift', database: 'main');
        String? seenSql;
        List<Object?>? seenArgs;
        final probe = PlanProbe(
          lens,
          sqliteVersion: '3.54.0',
          explain: (s, a) async {
            seenSql = s;
            seenArgs = a;
            // The probe's EXPLAIN must not be recorded by adapters.
            expect(recorder.beginCall(s), isNull);
            return firstPageNoIndex;
          },
        )..register('feed.first_page', sql);

        await recorder.call(sql, () async => [], argCount: 1);
        expect(
          await probe.capture('feed.first_page', ['canary-team']),
          PlanCaptureStatus.captured,
        );
        expect(seenSql, 'EXPLAIN QUERY PLAN $sql');
        expect(seenArgs, ['canary-team']);

        final snap = lens.snapshot();
        final call = snap.events.singleWhere((e) => e.kind == dbCallKind);
        final plans = plansIn(snap.dictionaries);
        expect(plans.keys, [call.attrs['shape']]);
        expect(plans.values.single.name, 'feed.first_page');
        expect(snap.events.where((e) => e.kind == dbCallKind), hasLength(1));
        // Arguments are never stored.
        expect(jsonEncode(snap.toJson()), isNot(contains('canary')));
        // Plans never become labels.
        expect(
          SessionSummary.of(snap).rows.single.label,
          startsWith('SELECT id'),
        );
      },
    );

    test('register accepts only a single recognizable SELECT', () {
      final probe = PlanProbe(newLens(), explain: (_, _) async => []);
      for (final bad in [
        'DELETE FROM issue',
        'PRAGMA table_info(issue)',
        'CREATE INDEX i ON issue(team)',
        'SELECT 1; SELECT 2',
        'INSERT INTO issue SELECT * FROM issue',
      ]) {
        expect(
          () => probe.register('q', bad),
          throwsArgumentError,
          reason: bad,
        );
      }
      expect(
        () => probe.register('bad name!', 'SELECT 1'),
        throwsArgumentError,
      );
      probe.register('cte', 'WITH x AS (SELECT 1) SELECT * FROM x');
      expect(probe.names, ['cte']);
    });

    test(
      'refuses inside a recorded operation and hides driver errors',
      () async {
        final lens = newLens();
        addTearDown(lens.dispose);
        final recorder = SqlRecorder(lens, adapter: 'drift', database: 'main');
        var ran = 0;
        final probe = PlanProbe(
          lens,
          explain: (_, _) async {
            ran++;
            throw StateError('canary-error /private/path.db');
          },
        )..register('q', sql);
        PlanCaptureStatus? inside;
        // Inside a recorded call (e.g. a stream or transaction body).
        await recorder.call('SELECT 1', () async {
          inside = await probe.capture('q');
        });
        expect(inside, PlanCaptureStatus.reentrant);
        expect(ran, 0);
        expect(await probe.capture('q'), PlanCaptureStatus.failed);
        expect(await probe.capture('nope'), PlanCaptureStatus.unknownName);
        expect(jsonEncode(lens.snapshot().toJson()), isNot(contains('canary')));
        expect(
          await PlanProbe(
            TraceLens.off(),
            explain: (_, _) async => [],
          ).capture('q'),
          PlanCaptureStatus.disabled,
        );
      },
    );
  });
}
