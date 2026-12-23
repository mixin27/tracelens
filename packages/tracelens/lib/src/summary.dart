import 'aggregate.dart';
import 'session.dart';

/// One row of a session summary: a (kind, group) with its statistics.
final class SummaryRow {
  /// Creates a row.
  const SummaryRow({
    required this.kind,
    required this.group,
    required this.label,
    required this.count,
    required this.errors,
    required this.totalUs,
    required this.maxUs,
    required this.p50,
    required this.p95,
  });

  /// Event kind.
  final String kind;

  /// Group key.
  final String group;

  /// Human-readable label: the dictionary text for the group when known.
  final String label;

  /// Number of operations.
  final int count;

  /// Number of failed operations.
  final int errors;

  /// Summed duration (can exceed wall time).
  final int totalUs;

  /// Longest duration.
  final int maxUs;

  /// Median as a histogram bucket interval `(lowerExclusive, upperInclusive)`.
  final (int, int?)? p50;

  /// 95th percentile as a histogram bucket interval.
  final (int, int?)? p95;

  /// Mean duration in µs.
  int get meanUs => count == 0 ? 0 : totalUs ~/ count;

  /// JSON representation.
  Map<String, Object?> toJson() => {
    'kind': kind,
    'group': group,
    'label': label,
    'count': count,
    'errors': errors,
    'totalUs': totalUs,
    'meanUs': meanUs,
    'maxUs': maxUs,
    'p50Bucket': _bucket(p50),
    'p95Bucket': _bucket(p95),
  };

  static Map<String, Object?>? _bucket((int, int?)? b) =>
      b == null ? null : {'aboveUs': b.$1, 'atMostUs': b.$2};
}

/// Summary of a session, computed from its aggregates. Shared by the CLI and
/// the DevTools extension so that both report identical numbers.
final class SessionSummary {
  SessionSummary._(this.snapshot, this.rows);

  /// Computes a summary. Rows are sorted by total time, largest first.
  factory SessionSummary.of(SessionSnapshot snapshot) {
    final rows = [for (final a in snapshot.aggregates) _row(snapshot, a)]
      ..sort((x, y) => y.totalUs.compareTo(x.totalUs));
    return SessionSummary._(snapshot, rows);
  }

  /// The summarized snapshot.
  final SessionSnapshot snapshot;

  /// One row per (kind, group), largest total time first.
  final List<SummaryRow> rows;

  /// Total operation count per kind.
  Map<String, int> get countByKind {
    final m = <String, int>{};
    for (final r in rows) {
      m[r.kind] = (m[r.kind] ?? 0) + r.count;
    }
    return m;
  }

  static SummaryRow _row(SessionSnapshot s, Aggregate a) {
    var label = a.group;
    for (final MapEntry(key: name, value: dict) in s.dictionaries.entries) {
      // `#` dictionaries hold keyed data (e.g. plans), never labels.
      if (name.startsWith('#')) continue;
      final text = dict[a.group];
      if (text != null) {
        label = text;
        break;
      }
    }
    return SummaryRow(
      kind: a.kind,
      group: a.group,
      label: label,
      count: a.count,
      errors: a.errors,
      totalUs: a.totalUs,
      maxUs: a.maxUs,
      p50: a.quantileBucket(0.5),
      p95: a.quantileBucket(0.95),
    );
  }

  /// JSON representation.
  Map<String, Object?> toJson() => {
    'session': snapshot.session,
    'schema': sessionSchemaVersion,
    'complete': snapshot.completeness.isComplete,
    'completeness': snapshot.completeness.toJson(),
    'retainedEvents': snapshot.events.length,
    'countByKind': countByKind,
    'rows': [for (final r in rows) r.toJson()],
  };
}
