import 'dart:convert';

import 'package:test/test.dart';
import 'package:tracelens/session.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

/// Builds deterministic sessions for rule fixtures.
final class Fx {
  final _events = <TraceEvent>[];
  final _aggs = <String, Aggregate>{};
  final _shapes = <String, String>{};
  final _plans = <String, String>{};
  var _seq = 0;
  var _clock = 0;

  String shape(String text) =>
      _shapes.entries
          .where((e) => e.value == text)
          .map((e) => e.key)
          .firstOrNull ??
      (_shapes['q${_shapes.length + 1}'] = text, 'q${_shapes.length}').$2;

  String span(String name) {
    final id = 's${++_seq}';
    _events.add(
      TraceEvent(
        seq: _seq,
        span: id,
        kind: 'app.span',
        name: name,
        offsetUs: _clock,
        elapsedUs: 0,
        outcome: Outcome.ok,
      ),
    );
    return id;
  }

  void _count(String kind, String group, int us) {
    final a = _aggs.putIfAbsent('$kind|$group', () => Aggregate(kind, group));
    var i = histogramBoundsUs.indexWhere((b) => us <= b);
    if (i < 0) i = histogramBoundsUs.length;
    a
      ..count += 1
      ..totalUs += us
      ..minUs = a.count == 1 || us < a.minUs ? us : a.minUs
      ..maxUs = us > a.maxUs ? us : a.maxUs
      ..buckets[i] += 1;
  }

  /// A retained call (also counted in aggregates).
  void call(
    String sql,
    int us, {
    String? parent,
    int? rows,
    String op = 'select',
    bool derived = false,
  }) {
    final g = shape(sql);
    _count(dbCallKind, g, us);
    _events.add(
      TraceEvent(
        seq: ++_seq,
        span: 's$_seq',
        parent: parent,
        kind: dbCallKind,
        group: g,
        offsetUs: _clock,
        elapsedUs: us,
        outcome: Outcome.ok,
        attrs: {
          'adapter': 'drift',
          'operation': op,
          'shape': g,
          'returnedRows': ?rows,
          if (derived) 'derived': true,
        },
      ),
    );
    _clock += us + 10;
  }

  /// A call that was evicted: only aggregates remain.
  void evicted(String sql, int us) => _count(dbCallKind, shape(sql), us);

  void batch(int us) => _count(dbBatchKind, 'op:batch', us);

  void plan(
    String sql,
    List<(int, int, String)> rows, {
    bool supplied = false,
  }) {
    _plans[shape(sql)] = QueryPlan.parse(
      rows,
      name: 'probe',
      capturedAtUs: _clock,
      source: supplied ? PlanSource.supplied : PlanSource.probe,
    ).encode();
    _clock += 10;
  }

  SessionSnapshot build({Completeness completeness = const Completeness()}) {
    final s = SessionSnapshot(
      session: 'fx',
      isolate: 'main',
      clockDomain: 'monotonic',
      toolVersion: '0',
      mode: 'local',
      events: _events,
      aggregates: _aggs.values.toList(),
      dictionaries: {
        sqlShapeDictionary: _shapes,
        if (_plans.isNotEmpty) sqlPlanDictionary: _plans,
      },
      completeness: completeness,
    );
    // Every fixture goes through the import path, like CLI and panel input.
    return SessionSnapshot.fromJson(jsonDecode(jsonEncode(s.toJson())));
  }
}

const labels = 'SELECT name FROM issue_label WHERE issue_id = ?';
const page =
    'SELECT id, title FROM issue WHERE team = ? ORDER BY updated DESC LIMIT ?';
const all = 'SELECT id, title FROM issue';
const scanPlan = [(2, 0, 'SCAN issue_label')];
const indexedPlan = [
  (3, 0, 'SEARCH issue_label USING INDEX label_issue (issue_id=?)'),
];

List<Finding> run(SessionSnapshot s, [RuleConfig c = const RuleConfig()]) =>
    analyzeSql(s, config: c).findings;

Iterable<Finding> rule(
  SessionSnapshot s,
  String id, [
  RuleConfig c = const RuleConfig(),
]) => run(s, c).where((f) => f.rule == id);

void main() {
  group('Q01 slow or dominant', () {
    test('positive: over budget and dominant', () {
      final fx = Fx()
        ..call(page, 40000)
        ..call(page, 2000)
        ..call(labels, 1000);
      final f = rule(fx.build(), 'Q01').single;
      expect(f.title, 'Slow query');
      expect(f.severity, Severity.high); // 42 of 43 ms
      expect(f.confidence, Confidence.high);
      expect(f.impact['overBudgetAtLeast'], 1);
      expect(f.evidence, hasLength(1));
      expect(f.limitations.join(), contains('first one'));
      expect(f.summary, contains('2 call(s)'));
    });

    test('negative: fast, evenly spread calls', () {
      final fx = Fx();
      for (var i = 0; i < 10; i++) {
        fx
          ..call(page, 900)
          ..call(labels, 1000)
          ..call(all, 1100);
      }
      expect(rule(fx.build(), 'Q01'), isEmpty);
      // Dominance needs some real statement time.
      final tiny = Fx()..call(page, 100);
      expect(rule(tiny.build(), 'Q01'), isEmpty);
    });

    test('incomplete: slow calls evicted, aggregates still count them', () {
      final fx = Fx()
        ..evicted(page, 60000)
        ..call(page, 1000)
        ..call(labels, 50000);
      final s = fx.build(completeness: const Completeness(droppedEvents: 1));
      final f = rule(s, 'Q01').firstWhere((f) => f.label == page);
      expect(f.impact['maxUs'], 60000);
      expect(f.evidence, isEmpty);
      expect(f.limitations.join(), contains('evicted'));
      final overflow = fx.build(
        completeness: const Completeness(groupOverflow: 2),
      );
      expect(rule(overflow, 'Q01').first.confidence, Confidence.medium);
    });
  });

  group('Q02 possible N+1', () {
    Fx feed({int n = 50, String parentName = 'feed.labels'}) {
      final fx = Fx()..call(page, 3000, rows: 50);
      final p = fx.span(parentName);
      for (var i = 0; i < n; i++) {
        fx.call(labels, 300, parent: p, rows: 2);
      }
      return fx;
    }

    test('positive: 50 identical reads under one parent', () {
      final f = rule(feed().build(), 'Q02').single;
      expect(f.parentName, 'feed.labels');
      expect(f.impact['maxPerParent'], 50);
      expect(f.impact['calls'], 50);
      expect(f.evidence, hasLength(20));
      expect(f.evidenceTotal, 50);
      expect(f.severity, Severity.high);
      expect(f.limitations.first, contains('never captured'));
    });

    test('merges spans with the same name', () {
      final fx = feed();
      final p = fx.span('feed.labels');
      for (var i = 0; i < 12; i++) {
        fx.call(labels, 300, parent: p);
      }
      final f = rule(fx.build(), 'Q02').single;
      expect((f.impact['parents'], f.impact['calls']), (2, 62));
    });

    test(
      'negative: grouped query, loops below threshold, writes, suppressed',
      () {
        final grouped = Fx()..call(page, 3000);
        final p = grouped.span('feed.labels');
        grouped.call(
          'SELECT issue_id, name FROM issue_label WHERE issue_id IN (?+)',
          900,
          parent: p,
        );
        expect(rule(grouped.build(), 'Q02'), isEmpty);
        expect(rule(feed(n: 9).build(), 'Q02'), isEmpty);

        final writes = Fx();
        final w = writes.span('import');
        for (var i = 0; i < 50; i++) {
          writes.call(
            'INSERT INTO issue VALUES (?, ?)',
            100,
            parent: w,
            op: 'insert',
          );
        }
        expect(rule(writes.build(), 'Q02'), isEmpty);

        expect(
          rule(
            feed().build(),
            'Q02',
            const RuleConfig(expectedLoops: {'feed.labels'}),
          ),
          isEmpty,
        );
        // Paged reads (LIMIT) in a loop are pagination.
        final pages = Fx();
        final pp = pages.span('feed.all_pages');
        for (var i = 0; i < 48; i++) {
          pages.call(page, 100, parent: pp, rows: 50);
        }
        expect(rule(pages.build(), 'Q02'), isEmpty);
        // Calls without a parent cannot be attributed.
        final orphan = Fx();
        for (var i = 0; i < 50; i++) {
          orphan.call(labels, 300);
        }
        expect(rule(orphan.build(), 'Q02'), isEmpty);
      },
    );

    test('incomplete: only aggregates left; derived SQL lowers confidence', () {
      final fx = Fx();
      for (var i = 0; i < 50; i++) {
        fx.evicted(labels, 300);
      }
      final a = analyzeSql(
        fx.build(completeness: const Completeness(droppedEvents: 50)),
      );
      expect(a.findings.where((f) => f.rule == 'Q02'), isEmpty);
      expect(a.skipped.map((s) => s.rule), contains('Q02'));

      final d = Fx();
      final p = d.span('loop');
      for (var i = 0; i < 10; i++) {
        d.call(labels, 300, parent: p, derived: true);
      }
      expect(rule(d.build(), 'Q02').single.confidence, Confidence.medium);
    });
  });

  group('Q03 large or unbounded result', () {
    test('positive: large result; repeated unbounded reads', () {
      final large = Fx()..call(all, 20000, rows: 2400);
      final f = rule(large.build(), 'Q03').single;
      expect(f.title, 'Large result');
      expect(f.impact['maxRows'], 2400);

      final unbounded = Fx();
      for (var i = 0; i < 3; i++) {
        unbounded.call(all, 2000, rows: 300);
      }
      final u = rule(unbounded.build(), 'Q03').single;
      expect(u.title, 'Repeated unbounded read');
      expect(u.impact['calls'], 3);
    });

    test('negative: LIMIT pages, small results, exempt export', () {
      final fx = Fx();
      for (var i = 0; i < 48; i++) {
        fx.call(page, 500, rows: 50);
      }
      for (var i = 0; i < 5; i++) {
        fx.call(all, 500, rows: 10);
      }
      expect(rule(fx.build(), 'Q03'), isEmpty);
      // LIMIT does not exempt a single huge page.
      final big = Fx()..call(page, 9000, rows: 5000);
      expect(rule(big.build(), 'Q03'), hasLength(1));

      final export = Fx();
      final p = export.span('export.csv');
      export.call(all, 20000, rows: 2400, parent: p);
      expect(
        rule(
          export.build(),
          'Q03',
          const RuleConfig(exemptParents: {'export.csv'}),
        ),
        isEmpty,
      );
    });

    test('incomplete: row counts missing', () {
      final none = Fx()..call(all, 20000);
      final a = analyzeSql(none.build());
      expect(a.findings.where((f) => f.rule == 'Q03'), isEmpty);
      expect(
        a.skipped.singleWhere((s) => s.rule == 'Q03').reason,
        contains('row counts'),
      );

      final some = Fx()
        ..call(all, 20000, rows: 2400)
        ..call(all, 20000);
      final f = rule(some.build(), 'Q03').single;
      expect(f.confidence, Confidence.medium);
    });
  });

  group('Q04 scan or temporary B-tree in plan', () {
    Fx scanning({List<(int, int, String)> plan = scanPlan, int calls = 50}) {
      final fx = Fx()..call(page, 1000);
      final p = fx.span('feed.labels');
      for (var i = 0; i < calls; i++) {
        fx.call(labels, 300, parent: p);
      }
      return fx..plan(labels, plan);
    }

    test('positive: repeated costly scan', () {
      final f = rule(scanning().build(), 'Q04').single;
      expect(f.title, 'Table scan in plan');
      expect(f.severity, Severity.high);
      expect(f.confidence, Confidence.high);
      expect(f.summary, contains('full scan of issue_label'));
      expect(f.experiment, contains('issue_label'));
      expect(f.impact['calls'], 50);
    });

    test('a plan alone is informational; temp B-tree is reported', () {
      final fx = Fx()
        ..call(page, 1000)
        ..call(labels, 40000)
        ..plan(page, const [
          (4, 0, 'SCAN issue'),
          (21, 0, 'USE TEMP B-TREE FOR ORDER BY'),
        ]);
      final f = rule(fx.build(), 'Q04').single;
      expect(f.severity, Severity.info);
      expect(f.impact['tempBTrees'], 1);
      expect(f.summary, contains('temporary B-tree (for order by)'));
    });

    test('negative: indexed plan; no plans', () {
      expect(rule(scanning(plan: indexedPlan).build(), 'Q04'), isEmpty);
      final a = analyzeSql((Fx()..call(labels, 300)).build());
      expect(a.findings, isEmpty);
      expect(
        a.skipped.singleWhere((s) => s.rule == 'Q04').reason,
        contains('PlanProbe'),
      );
    });

    test('incomplete: unknown nodes, supplied plans, schema changes', () {
      final unknown = analyzeSql(
        scanning(plan: const [(2, 0, 'NEW THING issue_label')]).build(),
      );
      expect(unknown.findings.where((f) => f.rule == 'Q04'), isEmpty);
      expect(
        unknown.skipped.singleWhere((s) => s.rule == 'Q04').reason,
        contains('does not recognize'),
      );

      final supplied = Fx()
        ..call(labels, 300)
        ..call(labels, 300);
      supplied.plan(labels, scanPlan, supplied: true);
      final s = rule(supplied.build(), 'Q04').single;
      expect(s.confidence, Confidence.low);
      expect(s.limitations.first, contains('supplied'));

      // Plan captured, then an index is created, then more calls run.
      final changed = scanning(calls: 20)
        ..call(
          'CREATE INDEX label_issue ON issue_label(issue_id)',
          500,
          op: 'schema',
        );
      final p = changed.span('feed.labels');
      for (var i = 0; i < 20; i++) {
        changed.call(labels, 30, parent: p);
      }
      final c = rule(changed.build(), 'Q04').single;
      expect(c.impact['callsUnderPlan'], 20);
      expect(c.impact['calls'], 40);
      expect(c.confidence, Confidence.medium);
      expect(
        c.limitations.join(),
        contains('20 retained call(s) ran after a schema change'),
      );
    });
  });

  test('output is deterministic, ordered and privacy-safe', () {
    final fx = Fx()..call(all, 30000, rows: 2400);
    final p = fx.span('feed.labels');
    for (var i = 0; i < 50; i++) {
      fx.call(labels, 300, parent: p, rows: 1);
    }
    fx.plan(labels, scanPlan);
    final s = fx.build();
    final a = jsonEncode(analyzeSql(s).toJson());
    expect(jsonEncode(analyzeSql(s).toJson()), a);
    final findings = run(s);
    expect(findings.map((f) => f.rule), ['Q01', 'Q02', 'Q04', 'Q03']);
    for (var i = 1; i < findings.length; i++) {
      expect(
        findings[i - 1].severity.index,
        lessThanOrEqualTo(findings[i].severity.index),
      );
    }
  });

  test('RuleConfig.fromJson validates input', () {
    final problems = <String>[];
    final c = RuleConfig.fromJson({
      'minRepeats': 20,
      'dominantShare': 2,
      'expectedLoops': ['a'],
      'nope': 1,
    }, problems);
    expect(c.minRepeats, 20);
    expect(c.dominantShare, 0.5);
    expect(c.expectedLoops, {'a'});
    expect(problems, hasLength(2));
    expect(RuleConfig.fromJson(c.toJson()).toJson(), c.toJson());
  });
}
