/// Pure view models derived from a [SessionSnapshot]. No Flutter imports, so
/// they are unit-tested on the VM and identical to what the CLI computes.
library;

import 'dart:math' as math;

import 'package:tracelens/session.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

/// Event kinds shown in the Queries view.
bool isDbKind(String kind) => kind.startsWith('db.');

/// Human label for a group: its dictionary text (e.g. a SQL shape) or the ID.
String labelFor(SessionSnapshot s, String? group) {
  if (group == null) return '-';
  for (final MapEntry(key: name, value: dict) in s.dictionaries.entries) {
    if (name.startsWith('#')) continue; // keyed data, not labels
    final text = dict[group];
    if (text != null) return text;
  }
  return group;
}

/// Row count reported by an event, if any (returned, affected or consumed).
int? rowsOf(TraceEvent e) {
  for (final k in const ['returnedRows', 'affectedRows', 'consumedRows']) {
    final v = e.attrs[k];
    if (v is int) return v;
  }
  return null;
}

// ---------------------------------------------------------------- Queries --

/// Columns of the grouped Queries table.
enum QueryColumn { label, kind, count, errors, total, mean, p95, max, share }

/// One grouped row: a SQL shape (or other db group) with its aggregate.
final class QueryRow {
  /// Creates the row.
  const QueryRow({
    required this.summary,
    required this.share,
    required this.operation,
    required this.adapter,
    required this.derived,
  });

  /// Aggregate numbers, shared with the CLI.
  final SummaryRow summary;

  /// Fraction of all summed db time spent in this group (0..1).
  final double share;

  /// SQL operation from the latest retained event, if any.
  final String? operation;

  /// Adapter from the latest retained event, if any.
  final String? adapter;

  /// Whether the shape was rebuilt from a structured call.
  final bool derived;

  /// Convenience: group ID.
  String get group => summary.group;
}

/// Grouped db rows, filtered by [search] (case-insensitive, on label, kind
/// and operation) and sorted by [column].
List<QueryRow> queryRows(
  SessionSummary summary, {
  String search = '',
  QueryColumn column = QueryColumn.total,
  bool ascending = false,
}) {
  final s = summary.snapshot;
  final latest = <String, TraceEvent>{};
  for (final e in s.events) {
    if (e.group != null && isDbKind(e.kind)) latest['${e.kind}|${e.group}'] = e;
  }
  final db = summary.rows.where((r) => isDbKind(r.kind)).toList();
  final total = db.fold<int>(0, (a, r) => a + r.totalUs);
  final needle = search.trim().toLowerCase();
  final rows = <QueryRow>[];
  for (final r in db) {
    final e = latest['${r.kind}|${r.group}'];
    final op = e?.attrs['operation'] as String?;
    if (needle.isNotEmpty &&
        !r.label.toLowerCase().contains(needle) &&
        !r.kind.contains(needle) &&
        !(op?.contains(needle) ?? false)) {
      continue;
    }
    rows.add(
      QueryRow(
        summary: r,
        share: total == 0 ? 0 : r.totalUs / total,
        operation: op,
        adapter: e?.attrs['adapter'] as String?,
        derived: e?.attrs['derived'] == true,
      ),
    );
  }
  int cmp(QueryRow a, QueryRow b) {
    final x = a.summary, y = b.summary;
    return switch (column) {
      QueryColumn.label => x.label.compareTo(y.label),
      QueryColumn.kind => x.kind.compareTo(y.kind),
      QueryColumn.count => x.count.compareTo(y.count),
      QueryColumn.errors => x.errors.compareTo(y.errors),
      QueryColumn.total || QueryColumn.share => x.totalUs.compareTo(y.totalUs),
      QueryColumn.mean => x.meanUs.compareTo(y.meanUs),
      QueryColumn.p95 => (x.p95?.$1 ?? -1).compareTo(y.p95?.$1 ?? -1),
      QueryColumn.max => x.maxUs.compareTo(y.maxUs),
    };
  }

  rows.sort((a, b) {
    final c = cmp(a, b);
    return ascending ? c : -c;
  });
  return rows;
}

/// Columns of the individual-calls table.
enum CallColumn { seq, label, kind, elapsed, rows, outcome }

/// Retained individual db events, newest first by default.
List<TraceEvent> callRows(
  SessionSnapshot s, {
  String search = '',
  String? group,
  CallColumn column = CallColumn.seq,
  bool ascending = false,
}) {
  final needle = search.trim().toLowerCase();
  final rows = [
    for (final e in s.events)
      if (isDbKind(e.kind) &&
          (group == null || e.group == group) &&
          (needle.isEmpty ||
              labelFor(s, e.group).toLowerCase().contains(needle) ||
              e.kind.contains(needle)))
        e,
  ];
  int cmp(TraceEvent a, TraceEvent b) => switch (column) {
    CallColumn.seq => a.seq.compareTo(b.seq),
    CallColumn.label => labelFor(s, a.group).compareTo(labelFor(s, b.group)),
    CallColumn.kind => a.kind.compareTo(b.kind),
    CallColumn.elapsed => a.elapsedUs.compareTo(b.elapsedUs),
    CallColumn.rows => (rowsOf(a) ?? -1).compareTo(rowsOf(b) ?? -1),
    CallColumn.outcome => a.outcome.index.compareTo(b.outcome.index),
  };
  rows.sort((a, b) {
    final c = cmp(a, b);
    return ascending ? c : -c;
  });
  return rows;
}

// ----------------------------------------------------------------- Detail --

/// What the panel knows about one group, with reasons for missing fields.
final class QueryDetail {
  QueryDetail._({
    required this.row,
    required this.aggregate,
    required this.calls,
    required this.traces,
    required this.timingBoundary,
    required this.unavailable,
    required this.plan,
    required this.findings,
  });

  /// Builds the detail for [group] of [kind].
  factory QueryDetail.of(
    SessionSummary summary,
    String kind,
    String group, {
    SqlAnalysis? analysis,
  }) {
    final s = summary.snapshot;
    final plan = plansIn(s.dictionaries)[group];
    final row = summary.rows.firstWhere(
      (r) => r.kind == kind && r.group == group,
    );
    final aggregate = s.aggregates.firstWhere(
      (a) => a.kind == kind && a.group == group,
    );
    final calls = [
      for (final e in s.events)
        if (e.kind == kind && e.group == group) e,
    ];
    final perTrace = <String, int>{};
    for (final e in calls) {
      final key = e.parent ?? e.trace;
      if (key != null) perTrace[key] = (perTrace[key] ?? 0) + 1;
    }
    final names = {for (final e in s.events) e.span: e.name ?? e.kind};
    final traces = [
      for (final MapEntry(:key, :value) in perTrace.entries)
        (parent: key, parentName: names[key] ?? key, calls: value),
    ]..sort((a, b) => b.calls.compareTo(a.calls));

    final adapter = calls.isEmpty ? null : calls.last.attrs['adapter'];
    final unavailable = <String, String>{
      if (plan == null && kind == dbCallKind)
        'Query plan':
            'No plan captured. Register this query with PlanProbe in the app '
            'and call capture(); the panel never sends SQL to the app.',
      if (calls.isEmpty)
        'Individual calls':
            'No call of this group is retained; the app evicted them. The '
            'aggregate still counts every call.',
      if (calls.isNotEmpty && calls.every((e) => rowsOf(e) == null))
        'Rows':
            'The adapter does not report row counts for this operation '
            '(e.g. Drift inserts or custom statements).',
      if (calls.any((e) => e.attrs['derived'] == true))
        'Exact SQL':
            'This shape was rebuilt from a structured call (derived). sqflite '
            'builds the real statement internally.',
    };
    return QueryDetail._(
      row: row,
      aggregate: aggregate,
      calls: calls,
      traces: traces,
      timingBoundary: timingBoundaryFor(adapter is String ? adapter : null),
      unavailable: unavailable,
      plan: plan,
      findings: [
        for (final f in analysis?.findings ?? const <Finding>[])
          if (f.group == group && kind == dbCallKind) f,
      ],
    );
  }

  /// Captured or supplied plan for this shape, if any.
  final QueryPlan? plan;

  /// Rule findings about this shape.
  final List<Finding> findings;

  /// Aggregate numbers (all calls, including evicted ones).
  final SummaryRow row;

  /// Raw histogram for the distribution chart.
  final Aggregate aggregate;

  /// Retained calls, oldest first.
  final List<TraceEvent> calls;

  /// Parents that ran this group, most calls first. Many calls under one
  /// parent may indicate N+1 (rule Q02, milestone M4).
  final List<({String parent, String parentName, int calls})> traces;

  /// Where the duration was measured.
  final String timingBoundary;

  /// Field name -> why it is not shown.
  final Map<String, String> unavailable;

  /// Non-empty histogram buckets as (label, count), for chart and text.
  List<(String, int)> get distribution {
    final out = <(String, int)>[];
    for (var i = 0; i < aggregate.buckets.length; i++) {
      final n = aggregate.buckets[i];
      if (n == 0) continue;
      final hi = i < histogramBoundsUs.length ? histogramBoundsUs[i] : null;
      final lo = i == 0 ? 0 : histogramBoundsUs[i - 1];
      out.add((formatBucket((lo, hi)), n));
    }
    return out;
  }
}

/// Explains what a duration covers for an adapter.
String timingBoundaryFor(String? adapter) => switch (adapter) {
  'drift' =>
    'Measured by the Drift interceptor on the calling isolate. With a '
        'background executor this includes isolate transport, SQLite work '
        'and row materialization.',
  'sqflite' =>
    'Measured around the sqflite call. On mobile this includes the platform '
        'channel and native SQLite work; with sqflite_common_ffi it includes '
        'the isolate hop unless the no-isolate factory is used.',
  _ => 'Measured by the adapter around the driver call.',
};

// --------------------------------------------------------------- Timeline --

/// A trace that can be opened in the timeline.
final class TraceInfo {
  /// Creates the info.
  const TraceInfo({
    required this.trace,
    required this.name,
    required this.startUs,
    required this.wallUs,
    required this.events,
    required this.dbCalls,
    required this.dbSummedUs,
  });

  /// Trace ID.
  final String trace;

  /// Name of its root span, or the trace ID.
  final String name;

  /// Earliest start offset.
  final int startUs;

  /// Latest end minus earliest start.
  final int wallUs;

  /// Retained events in the trace.
  final int events;

  /// Number of db events.
  final int dbCalls;

  /// Sum of db durations (can exceed [wallUs] when calls overlap).
  final int dbSummedUs;
}

/// Traces in the retained events, longest first.
List<TraceInfo> traces(SessionSnapshot s) {
  final byTrace = <String, List<TraceEvent>>{};
  for (final e in s.events) {
    final t = e.trace;
    if (t != null) (byTrace[t] ??= []).add(e);
  }
  final out = <TraceInfo>[];
  for (final MapEntry(key: id, value: events) in byTrace.entries) {
    final spans = {for (final e in events) e.span};
    final root = events.firstWhere(
      (e) => e.parent == null || !spans.contains(e.parent),
      orElse: () => events.first,
    );
    final start = events.map((e) => e.offsetUs).reduce(math.min);
    final end = events.map((e) => e.offsetUs + e.elapsedUs).reduce(math.max);
    final db = events.where((e) => isDbKind(e.kind));
    out.add(
      TraceInfo(
        trace: id,
        name: root.name ?? root.kind,
        startUs: start,
        wallUs: end - start,
        events: events.length,
        dbCalls: db.length,
        dbSummedUs: db.fold(0, (a, e) => a + e.elapsedUs),
      ),
    );
  }
  out.sort((a, b) => b.wallUs.compareTo(a.wallUs));
  return out;
}

/// Lane categories, top to bottom.
enum Lane { app, db, stream }

/// Lane for an event kind.
Lane laneOf(String kind) {
  if (isDbKind(kind)) return Lane.db;
  if (kind.startsWith('stream.')) return Lane.stream;
  return Lane.app;
}

/// One bar in the timeline.
final class TimelineBar {
  /// Creates the bar.
  const TimelineBar(this.event, this.lane, this.row, this.label);

  /// The event.
  final TraceEvent event;

  /// Its lane.
  final Lane lane;

  /// Row within the lane (bars on one row never overlap).
  final int row;

  /// Text shown on and next to the bar.
  final String label;

  /// Start relative to the trace start.
  int startUs(int origin) => event.offsetUs - origin;
}

/// Laid-out timeline of one trace, with honest time accounting.
final class TimelineLayout {
  TimelineLayout._(
    this.info,
    this.bars,
    this.rowsPerLane,
    this.dbWallUs,
    this.dbIdleUs,
  );

  /// Lays out [trace] from [s].
  factory TimelineLayout.of(SessionSnapshot s, TraceInfo trace) {
    final events = [
      for (final e in s.events)
        if (e.trace == trace.trace) e,
    ]..sort((a, b) => a.offsetUs.compareTo(b.offsetUs));
    final rowEnds = <Lane, List<int>>{for (final l in Lane.values) l: []};
    final bars = <TimelineBar>[];
    for (final e in events) {
      final lane = laneOf(e.kind);
      final ends = rowEnds[lane]!;
      final end = e.offsetUs + e.elapsedUs;
      var row = ends.indexWhere((x) => x <= e.offsetUs);
      if (row == -1) {
        ends.add(end);
        row = ends.length - 1;
      } else {
        ends[row] = end;
      }
      final label = isDbKind(e.kind)
          ? labelFor(s, e.group)
          : (e.name ?? e.kind);
      bars.add(TimelineBar(e, lane, row, label));
    }
    // Union of db intervals = time the trace had at least one db call open.
    final db = events.where((e) => isDbKind(e.kind)).toList();
    var wall = 0;
    int? curStart, curEnd;
    for (final e in db) {
      final a = e.offsetUs, b = e.offsetUs + e.elapsedUs;
      if (curEnd == null || a > curEnd) {
        if (curEnd != null) wall += curEnd - curStart!;
        curStart = a;
        curEnd = b;
      } else if (b > curEnd) {
        curEnd = b;
      }
    }
    if (curEnd != null) wall += curEnd - curStart!;
    return TimelineLayout._(
      trace,
      bars,
      {for (final l in Lane.values) l: rowEnds[l]!.length},
      wall,
      trace.wallUs - wall,
    );
  }

  /// The trace.
  final TraceInfo info;

  /// Bars, by start time.
  final List<TimelineBar> bars;

  /// Number of rows each lane needs.
  final Map<Lane, int> rowsPerLane;

  /// Wall time with at least one db call in flight.
  final int dbWallUs;

  /// Trace wall time with no db call in flight (app work, waits, gaps).
  final int dbIdleUs;
}

/// Where a plan came from and how fresh it is, in one line.
String planProvenance(QueryPlan plan) {
  final parts = [
    plan.source == PlanSource.supplied
        ? 'Supplied by a user (not captured from the app)'
        : 'Captured by the app\'s PlanProbe'
              '${plan.name == null ? '' : ' "${plan.name}"'}',
    if (plan.capturedAtUs != null)
      'at +${formatDuration(plan.capturedAtUs!)} in the session',
    if (plan.sqliteVersion != null) 'SQLite ${plan.sqliteVersion}',
    if (plan.truncated) 'truncated',
  ];
  return '${parts.join(', ')}. Captured separately from the measured calls.';
}
