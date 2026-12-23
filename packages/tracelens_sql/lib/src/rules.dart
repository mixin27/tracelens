/// SQL rules Q01–Q04: a pure function of a session snapshot, shared by the
/// CLI and the DevTools panel so both report identical findings.
library;

import 'package:tracelens/session.dart';

import 'plan.dart';
import 'recorder.dart';

/// Severity: how much observed time is involved. `info` findings carry no
/// measured cost (for example a plan without expensive calls).
enum Severity { high, medium, low, info }

/// Confidence: how good the evidence is, independent of severity.
enum Confidence { high, medium, low }

/// Thresholds for the SQL rules. The defaults are starting points; tune them
/// per workload.
final class RuleConfig {
  /// Creates a configuration.
  const RuleConfig({
    this.slowCallUs = 25000,
    this.dominantShare = 0.5,
    this.minDbTimeUs = 5000,
    this.minRepeats = 10,
    this.largeResultRows = 1000,
    this.unboundedRows = 200,
    this.unboundedRepeats = 3,
    this.costlyPlanMinCalls = 2,
    this.costlyPlanShare = 0.1,
    this.expectedLoops = const {},
    this.exemptParents = const {},
  });

  /// Reads a configuration from JSON. Unknown keys and invalid values are
  /// reported in [problems] and replaced by defaults.
  factory RuleConfig.fromJson(Object? json, [List<String>? problems]) {
    const d = RuleConfig();
    if (json is! Map) {
      problems?.add(r'$: expected an object');
      return d;
    }
    int i(String k, int fallback) {
      final v = json[k];
      if (v == null) return fallback;
      if (v is int && v >= 0) return v;
      problems?.add('\$.$k: expected a non-negative integer');
      return fallback;
    }

    double f(String k, double fallback) {
      final v = json[k];
      if (v == null) return fallback;
      if (v is num && v >= 0 && v <= 1) return v.toDouble();
      problems?.add('\$.$k: expected a number from 0 to 1');
      return fallback;
    }

    Set<String> s(String k) {
      final v = json[k];
      if (v == null) return const {};
      if (v is List && v.every((e) => e is String)) return {...v.cast()};
      problems?.add('\$.$k: expected a list of strings');
      return const {};
    }

    for (final k in json.keys) {
      if (!_keys.contains(k)) problems?.add('\$.$k: unknown setting');
    }
    return RuleConfig(
      slowCallUs: i('slowCallUs', d.slowCallUs),
      dominantShare: f('dominantShare', d.dominantShare),
      minDbTimeUs: i('minDbTimeUs', d.minDbTimeUs),
      minRepeats: i('minRepeats', d.minRepeats),
      largeResultRows: i('largeResultRows', d.largeResultRows),
      unboundedRows: i('unboundedRows', d.unboundedRows),
      unboundedRepeats: i('unboundedRepeats', d.unboundedRepeats),
      costlyPlanMinCalls: i('costlyPlanMinCalls', d.costlyPlanMinCalls),
      costlyPlanShare: f('costlyPlanShare', d.costlyPlanShare),
      expectedLoops: s('expectedLoops'),
      exemptParents: s('exemptParents'),
    );
  }

  static const _keys = {
    'slowCallUs',
    'dominantShare',
    'minDbTimeUs',
    'minRepeats',
    'largeResultRows',
    'unboundedRows',
    'unboundedRepeats',
    'costlyPlanMinCalls',
    'costlyPlanShare',
    'expectedLoops',
    'exemptParents',
  };

  /// Q01: latency budget for one call.
  final int slowCallUs;

  /// Q01: share of statement time above which a shape dominates.
  final double dominantShare;

  /// Q01/Q04: below this much total statement time nothing dominates.
  final int minDbTimeUs;

  /// Q02: identical shapes under one parent before flagging possible N+1.
  final int minRepeats;

  /// Q03: rows in one result that count as large.
  final int largeResultRows;

  /// Q03: rows from a read without LIMIT that count as unbounded.
  final int unboundedRows;

  /// Q03: unbounded reads of one shape before flagging.
  final int unboundedRepeats;

  /// Q04: calls under a scanning plan before it counts as repeated.
  final int costlyPlanMinCalls;

  /// Q04: share of statement time before a scanning plan counts as costly.
  final double costlyPlanShare;

  /// Q02: parent span names whose loops are expected (suppressed).
  final Set<String> expectedLoops;

  /// Q03: parent span names doing intentional exports (suppressed).
  final Set<String> exemptParents;

  /// JSON form (written into JSON reports).
  Map<String, Object?> toJson() => {
    'slowCallUs': slowCallUs,
    'dominantShare': dominantShare,
    'minDbTimeUs': minDbTimeUs,
    'minRepeats': minRepeats,
    'largeResultRows': largeResultRows,
    'unboundedRows': unboundedRows,
    'unboundedRepeats': unboundedRepeats,
    'costlyPlanMinCalls': costlyPlanMinCalls,
    'costlyPlanShare': costlyPlanShare,
    'expectedLoops': [...expectedLoops]..sort(),
    'exemptParents': [...exemptParents]..sort(),
  };
}

/// One finding.
final class Finding {
  /// Creates a finding.
  const Finding({
    required this.rule,
    required this.version,
    required this.key,
    required this.severity,
    required this.confidence,
    required this.title,
    required this.group,
    required this.label,
    required this.summary,
    required this.impact,
    required this.evidence,
    required this.evidenceTotal,
    required this.limitations,
    required this.experiment,
    required this.recheck,
    this.parentName,
  });

  /// Rule ID, e.g. `Q02`.
  final String rule;

  /// Rule version; bumped whenever the logic changes.
  final int version;

  /// Stable key within a session (rule, shape and parent).
  final String key;

  /// Impact class.
  final Severity severity;

  /// Evidence quality.
  final Confidence confidence;

  /// Short title.
  final String title;

  /// Shape group ID.
  final String group;

  /// Sanitized shape text (or the group ID).
  final String label;

  /// Parent span name, when the finding is about one parent.
  final String? parentName;

  /// One-sentence statement of what was observed.
  final String summary;

  /// Measured numbers (µs, counts, shares).
  final Map<String, num> impact;

  /// Event `seq` numbers of the evidence, at most 20.
  final List<int> evidence;

  /// Number of evidence events before capping.
  final int evidenceTotal;

  /// What the evidence cannot show.
  final List<String> limitations;

  /// What to try.
  final String experiment;

  /// How to verify the change.
  final String recheck;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'rule': rule,
    'version': version,
    'key': key,
    'severity': severity.name,
    'confidence': confidence.name,
    'title': title,
    'group': group,
    'label': label,
    'parent': ?parentName,
    'summary': summary,
    'impact': impact,
    'evidence': evidence,
    'evidenceTotal': evidenceTotal,
    'limitations': limitations,
    'experiment': experiment,
    'recheck': recheck,
  };
}

/// A rule that could not run (or ran partly) and why.
typedef RuleSkip = ({String rule, String reason});

/// Result of [analyzeSql].
final class SqlAnalysis {
  /// Creates a result.
  const SqlAnalysis(this.findings, this.skipped, this.config);

  /// Findings, most severe and costly first.
  final List<Finding> findings;

  /// Rules or inputs that were skipped, with reasons.
  final List<RuleSkip> skipped;

  /// Configuration used.
  final RuleConfig config;

  /// JSON form.
  Map<String, Object?> toJson() => {
    'rulesVersion': sqlRulesVersion,
    'config': config.toJson(),
    'findings': [for (final f in findings) f.toJson()],
    'skipped': [
      for (final s in skipped) {'rule': s.rule, 'reason': s.reason},
    ],
  };
}

/// Version of the rule set as a whole.
const int sqlRulesVersion = 1;

const int _maxEvidence = 20;

/// Runs rules Q01–Q04 on [s].
SqlAnalysis analyzeSql(
  SessionSnapshot s, {
  RuleConfig config = const RuleConfig(),
}) {
  final ctx = _Context(s, config);
  final findings = [..._q01(ctx), ..._q02(ctx), ..._q03(ctx), ..._q04(ctx)]
    ..sort(_order);
  return SqlAnalysis(findings, ctx.skipped, config);
}

int _order(Finding a, Finding b) {
  final bySeverity = a.severity.index.compareTo(b.severity.index);
  if (bySeverity != 0) return bySeverity;
  final byTime = (b.impact['totalUs'] ?? 0).compareTo(a.impact['totalUs'] ?? 0);
  if (byTime != 0) return byTime;
  return a.key.compareTo(b.key);
}

final RegExp _limit = RegExp(r'\bLIMIT\b', caseSensitive: false);

final class _Context {
  _Context(this.s, this.config) {
    final shapes = s.dictionaries[sqlShapeDictionary] ?? const {};
    for (final a in s.aggregates) {
      if (a.kind == dbCallKind || a.kind == dbBatchKind) {
        statementUs += a.totalUs;
      }
      if (a.kind == dbCallKind && shapes.containsKey(a.group)) {
        calls[a.group] = a;
      }
    }
    for (final e in s.events) {
      if (e.kind == 'app.span') spanNames[e.span] = e.name ?? e.span;
      if (e.kind != dbCallKind) continue;
      if (e.attrs['operation'] == 'schema') schemaChanges.add(e);
      final g = e.group;
      if (g != null && shapes.containsKey(g)) {
        (retained[g] ??= []).add(e);
      }
    }
    labels = shapes;
    plans = plansIn(s.dictionaries);
  }

  final SessionSnapshot s;
  final RuleConfig config;
  final List<RuleSkip> skipped = [];
  late final Map<String, String> labels;
  late final Map<String, QueryPlan> plans;
  int statementUs = 0;

  /// Aggregates of db.call shapes (all calls, including evicted ones).
  final Map<String, Aggregate> calls = {};

  /// Retained db.call events per shape, oldest first.
  final Map<String, List<TraceEvent>> retained = {};
  final Map<String, String> spanNames = {};
  final List<TraceEvent> schemaChanges = [];

  bool get eventsEvicted => s.completeness.droppedEvents > 0;

  double share(int us) => statementUs == 0 ? 0 : us / statementUs;

  String parentName(TraceEvent e) =>
      e.parent == null ? '(no parent)' : spanNames[e.parent] ?? e.parent!;

  String label(String group) => labels[group] ?? group;

  String adapterOf(String group) {
    final r = retained[group];
    final a = r == null || r.isEmpty ? null : r.last.attrs['adapter'];
    return a is String ? a : 'the adapter';
  }

  List<String> incompleteNotes() => [
    if (s.completeness.groupOverflow > 0)
      'Some calls were counted in an overflow group, so per-shape totals are '
          'lower bounds.',
  ];
}

(List<int>, int) _evidence(Iterable<TraceEvent> events) {
  final all = [for (final e in events) e.seq];
  return (all.take(_maxEvidence).toList(), all.length);
}

int _bucketLowerUs(int i) => i == 0 ? 0 : histogramBoundsUs[i - 1];

String _ms(int us) => formatDuration(us);

String _pct(double share) => '${(share * 100).toStringAsFixed(1)}%';

// Q01 v1: a call exceeds the latency budget, or a shape dominates statement
// time.
Iterable<Finding> _q01(_Context c) sync* {
  final cfg = c.config;
  for (final MapEntry(key: group, value: a) in c.calls.entries) {
    final share = c.share(a.totalUs);
    final slow = a.maxUs > cfg.slowCallUs;
    final dominant =
        share >= cfg.dominantShare && c.statementUs >= cfg.minDbTimeUs;
    if (!slow && !dominant) continue;
    var overAtLeast = 0;
    for (var i = 0; i < a.buckets.length; i++) {
      if (_bucketLowerUs(i) >= cfg.slowCallUs) overAtLeast += a.buckets[i];
    }
    final retained = c.retained[group] ?? const <TraceEvent>[];
    final slowRetained = retained.where((e) => e.elapsedUs > cfg.slowCallUs);
    final (evidence, total) = _evidence(slow ? slowRetained : retained);
    final limitations = [
      'Durations are measured by ${c.adapterOf(group)} around the whole call; '
          'they do not separate query planning, SQLite work, transport and '
          'row mapping.',
      ...c.incompleteNotes(),
      if (retained.length >= 2 &&
          retained.first.elapsedUs ==
              retained.map((e) => e.elapsedUs).reduce((x, y) => x > y ? x : y))
        'The slowest retained call was the first one; it may include a cold '
            'cache or statement preparation. Compare warm repetitions.',
      if (slow && evidence.isEmpty)
        'The slow calls were evicted from the event buffer; only aggregates '
            'remain.',
    ];
    final what = [
      if (slow)
        overAtLeast > 0
            ? 'at least $overAtLeast call(s) took longer than the '
                  '${_ms(cfg.slowCallUs)} budget (slowest ${_ms(a.maxUs)})'
            : 'the slowest call took ${_ms(a.maxUs)}, over the '
                  '${_ms(cfg.slowCallUs)} budget',
      if (dominant) 'it accounts for ${_pct(share)} of statement time',
    ];
    yield Finding(
      rule: 'Q01',
      version: 1,
      key: 'Q01:$group',
      severity: share >= cfg.dominantShare
          ? Severity.high
          : (slow || share >= 0.2 ? Severity.medium : Severity.low),
      confidence: c.s.completeness.groupOverflow > 0
          ? Confidence.medium
          : Confidence.high,
      title: slow ? 'Slow query' : 'Dominant query',
      group: group,
      label: c.label(group),
      summary:
          '${a.count} call(s), ${_ms(a.totalUs)} in total: '
          '${what.join('; ')}.',
      impact: {
        'calls': a.count,
        'totalUs': a.totalUs,
        'maxUs': a.maxUs,
        'share': double.parse(share.toStringAsFixed(4)),
        'overBudgetAtLeast': overAtLeast,
      },
      evidence: evidence,
      evidenceTotal: total,
      limitations: limitations,
      experiment:
          'Look at the plan, the number of rows returned and the mapping cost '
          'separately. Measure cold opening apart from warm reads.',
      recheck:
          'Run the same workload again and compare total time and p95 for '
          'this shape.',
    );
  }
}

// Q02 v1: the same read shape repeated under one parent (possible N+1).
Iterable<Finding> _q02(_Context c) sync* {
  final cfg = c.config;
  if (c.retained.isEmpty && c.calls.isNotEmpty) {
    c.skipped.add((
      rule: 'Q02',
      reason: 'No retained calls: N+1 detection needs individual events.',
    ));
    return;
  }
  for (final MapEntry(key: group, value: events) in c.retained.entries) {
    // Repeated reads with LIMIT are treated as pagination, not N+1.
    if (_limit.hasMatch(c.label(group))) continue;
    // Group by parent instance, then merge instances with the same name.
    final byParent = <String, List<TraceEvent>>{};
    for (final e in events) {
      if (e.parent == null || e.attrs['operation'] != 'select') continue;
      (byParent[e.parent!] ??= []).add(e);
    }
    final byName = <String, List<List<TraceEvent>>>{};
    for (final instance in byParent.values) {
      if (instance.length < cfg.minRepeats) continue;
      (byName[c.parentName(instance.first)] ??= []).add(instance);
    }
    for (final MapEntry(key: name, value: instances) in byName.entries) {
      if (cfg.expectedLoops.contains(name)) continue;
      final all = [for (final i in instances) ...i];
      final totalUs = all.fold<int>(0, (t, e) => t + e.elapsedUs);
      final maxPerParent = instances
          .map((i) => i.length)
          .reduce((a, b) => a > b ? a : b);
      final (evidence, total) = _evidence(all);
      yield Finding(
        rule: 'Q02',
        version: 1,
        key: 'Q02:$group:$name',
        severity: c.share(totalUs) >= 0.2
            ? Severity.high
            : (c.share(totalUs) >= 0.05 ? Severity.medium : Severity.low),
        confidence: all.any((e) => e.attrs['derived'] == true)
            ? Confidence.medium
            : Confidence.high,
        title: 'Possible N+1',
        group: group,
        label: c.label(group),
        parentName: name,
        summary:
            'Up to $maxPerParent calls of this read under one "$name" span '
            '(${instances.length} span(s), ${all.length} retained calls, '
            '${_ms(totalUs)}).',
        impact: {
          'calls': all.length,
          'totalUs': totalUs,
          'parents': instances.length,
          'maxPerParent': maxPerParent,
          'share': double.parse(c.share(totalUs).toStringAsFixed(4)),
        },
        evidence: evidence,
        evidenceTotal: total,
        limitations: [
          'Arguments are never captured, so tracelens cannot tell whether the '
              'calls read different rows; it only sees the same shape '
              'repeated.',
          if (c.eventsEvicted)
            'Some events were evicted, so counts cover retained calls only.',
          'If this loop is intended, add "$name" to expectedLoops.',
        ],
        experiment:
            'Fetch the rows in one grouped query (for example WHERE … IN (…) '
            'or a JOIN) and map them in memory.',
        recheck:
            'Run the same action again: the number of calls of this shape '
            'under "$name" should drop to one or a few.',
      );
    }
  }
}

// Q03 v1: large results, or repeated unbounded reads.
Iterable<Finding> _q03(_Context c) sync* {
  final cfg = c.config;
  var unreported = 0;
  for (final MapEntry(key: group, value: events) in c.retained.entries) {
    final reads = [
      for (final e in events)
        if (e.attrs['operation'] == 'select' &&
            !cfg.exemptParents.contains(c.parentName(e)))
          e,
    ];
    if (reads.isEmpty) continue;
    final withRows = [
      for (final e in reads)
        if (e.attrs['returnedRows'] is int) e,
    ];
    if (withRows.isEmpty) {
      unreported++;
      continue;
    }
    int rows(TraceEvent e) => e.attrs['returnedRows']! as int;
    final large = withRows
        .where((e) => rows(e) >= cfg.largeResultRows)
        .toList();
    final unbounded = _limit.hasMatch(c.label(group))
        ? const <TraceEvent>[]
        : withRows.where((e) => rows(e) >= cfg.unboundedRows).toList();
    final repeatedUnbounded = unbounded.length >= cfg.unboundedRepeats;
    if (large.isEmpty && !repeatedUnbounded) continue;
    final hits = large.isNotEmpty ? large : unbounded;
    final maxRows = withRows.map(rows).reduce((a, b) => a > b ? a : b);
    final totalRows = hits.fold<int>(0, (t, e) => t + rows(e));
    final totalUs = hits.fold<int>(0, (t, e) => t + e.elapsedUs);
    final (evidence, total) = _evidence(hits);
    yield Finding(
      rule: 'Q03',
      version: 1,
      key: 'Q03:$group',
      severity: c.share(totalUs) >= 0.2 ? Severity.medium : Severity.low,
      confidence: withRows.length == reads.length
          ? Confidence.high
          : Confidence.medium,
      title: large.isNotEmpty ? 'Large result' : 'Repeated unbounded read',
      group: group,
      label: c.label(group),
      summary: large.isNotEmpty
          ? '${large.length} call(s) returned at least '
                '${cfg.largeResultRows} rows (up to $maxRows).'
          : '${unbounded.length} reads without LIMIT returned at least '
                '${cfg.unboundedRows} rows each (up to $maxRows).',
      impact: {
        'calls': hits.length,
        'totalUs': totalUs,
        'maxRows': maxRows,
        'totalRows': totalRows,
      },
      evidence: evidence,
      evidenceTotal: total,
      limitations: [
        'tracelens counts rows returned, not how many the app used.',
        if (withRows.length < reads.length)
          '${reads.length - withRows.length} retained read(s) did not report '
              'a row count.',
        if (c.eventsEvicted)
          'Some events were evicted, so counts cover retained calls only.',
        'Intentional exports can be exempted with exemptParents.',
      ],
      experiment:
          'Select only the needed columns and read in stable keyset pages '
          '(WHERE (sort, id) < (?, ?) … LIMIT n).',
      recheck:
          'Run the same action again and compare rows returned and total time '
          'for this shape.',
    );
  }
  if (unreported > 0) {
    c.skipped.add((
      rule: 'Q03',
      reason: '$unreported read shape(s) did not report row counts.',
    ));
  }
}

// Q04 v1: a scan or temporary B-tree in a captured plan; costly when the
// shape is repeated and takes a real share of statement time.
Iterable<Finding> _q04(_Context c) sync* {
  final cfg = c.config;
  if (c.plans.isEmpty) {
    c.skipped.add((
      rule: 'Q04',
      reason: 'No plans in the session (register queries with PlanProbe).',
    ));
    return;
  }
  for (final MapEntry(key: group, value: plan) in c.plans.entries) {
    if (!plan.fullyParsed) {
      c.skipped.add((
        rule: 'Q04',
        reason: 'Plan for $group has nodes tracelens does not recognize.',
      ));
      continue;
    }
    final scans = plan.fullScans.toList();
    final temps = plan.tempBTrees.toList();
    if (scans.isEmpty && temps.isEmpty) continue;

    // Calls measured under the same schema as the plan: no schema change
    // between the call and the capture.
    final at = plan.capturedAtUs;
    final retained = c.retained[group] ?? const <TraceEvent>[];
    final matched = at == null
        ? retained
        : [
            for (final e in retained)
              if (!c.schemaChanges.any(
                (s) =>
                    s.offsetUs > (e.offsetUs < at ? e.offsetUs : at) &&
                    s.offsetUs < (e.offsetUs < at ? at : e.offsetUs),
              ))
                e,
          ];
    final unmatched = retained.length - matched.length;
    final underPlanUs = matched.fold<int>(0, (t, e) => t + e.elapsedUs);
    // Cost is the shape's total (all observed calls); how many of them ran
    // under this plan's schema affects confidence, not severity.
    final agg = c.calls[group];
    final count = agg?.count ?? retained.length;
    final totalUs = agg?.totalUs ?? underPlanUs;
    final share = c.share(totalUs);
    final costly =
        count >= cfg.costlyPlanMinCalls &&
        share >= cfg.costlyPlanShare &&
        c.statementUs >= cfg.minDbTimeUs;
    final supplied = plan.source == PlanSource.supplied;
    final (evidence, total) = _evidence(matched);
    final parts = [
      for (final n in scans) 'a full scan of ${n.table}',
      for (final n in temps)
        'a temporary B-tree (${n.detail.replaceFirst('USE TEMP B-TREE ', '').toLowerCase()})',
    ];
    yield Finding(
      rule: 'Q04',
      version: 1,
      key: 'Q04:$group',
      severity: !costly
          ? Severity.info
          : (share >= 0.2 ? Severity.high : Severity.medium),
      confidence: supplied || at == null
          ? Confidence.low
          : (unmatched > 0 || c.eventsEvicted
                ? Confidence.medium
                : Confidence.high),
      title: scans.isNotEmpty ? 'Table scan in plan' : 'Temporary sort in plan',
      group: group,
      label: c.label(group),
      summary:
          'The plan shows ${parts.join(' and ')}; this shape ran $count '
          'time(s) for ${_ms(totalUs)} (${_pct(share)} of statement time), '
          '${matched.length} retained call(s) under the plan\'s schema.',
      impact: {
        'calls': count,
        'totalUs': totalUs,
        'callsUnderPlan': matched.length,
        'underPlanUs': underPlanUs,
        'share': double.parse(share.toStringAsFixed(4)),
        'fullScans': scans.length,
        'tempBTrees': temps.length,
      },
      evidence: evidence,
      evidenceTotal: total,
      limitations: [
        if (supplied)
          'The plan was supplied by a user, not captured from the app.'
        else
          'The plan was captured separately by the app'
              '${plan.name == null ? '' : ' (probe "${plan.name}")'}; '
              'bindings and statistics may differ from the measured calls.',
        if (unmatched > 0)
          '$unmatched retained call(s) ran after a schema change relative to '
              'the plan and are not counted.',
        if (c.eventsEvicted)
          'Some events were evicted; schema changes in that period are not '
              'visible.',
        'A scan can be the best plan for a small table or when most rows are '
            'needed.',
        if (!costly) 'Without repeated, costly calls this is informational.',
      ],
      experiment: scans.isNotEmpty
          ? 'Test an index on ${scans.first.table} that matches the WHERE and '
                'ORDER BY columns of this query, and measure the write cost it '
                'adds.'
          : 'Test an index whose column order matches the ORDER BY or GROUP BY '
                'of this query, and measure the write cost it adds.',
      recheck:
          'Capture the plan again with PlanProbe (it should use the index) and '
          'compare the time of this shape.',
    );
  }
}
