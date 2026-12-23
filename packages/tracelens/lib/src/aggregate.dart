/// Fixed histogram bucket upper bounds in µs. The last bucket is unbounded.
const List<int> histogramBoundsUs = [
  100,
  250,
  500,
  1000,
  2500,
  5000,
  10000,
  25000,
  50000,
  100000,
  250000,
  500000,
  1000000,
];

/// Running statistics for one (kind, group) pair.
///
/// Aggregates are kept separately from the event ring buffer, so counts and
/// totals stay exact even after old events are evicted.
final class Aggregate {
  /// Creates an empty aggregate.
  Aggregate(this.kind, this.group)
    : buckets = List<int>.filled(histogramBoundsUs.length + 1, 0);

  /// Restores an aggregate from exported values.
  Aggregate.restore({
    required this.kind,
    required this.group,
    required this.count,
    required this.errors,
    required this.totalUs,
    required this.minUs,
    required this.maxUs,
    required this.buckets,
  });

  /// Event kind.
  final String kind;

  /// Group key within the kind ('' when none).
  final String group;

  /// Number of completed operations.
  int count = 0;

  /// Number that ended with an error.
  int errors = 0;

  /// Sum of durations. May exceed wall time when operations overlap.
  int totalUs = 0;

  /// Shortest duration seen.
  int minUs = 0;

  /// Longest duration seen.
  int maxUs = 0;

  /// Counts per histogram bucket (see [histogramBoundsUs]).
  final List<int> buckets;

  /// Records one operation.
  void add(int elapsedUs, {required bool error}) {
    if (count == 0 || elapsedUs < minUs) minUs = elapsedUs;
    if (elapsedUs > maxUs) maxUs = elapsedUs;
    count++;
    if (error) errors++;
    totalUs += elapsedUs;
    buckets[bucketIndex(elapsedUs)]++;
  }

  /// Index of the bucket that holds [us].
  static int bucketIndex(int us) {
    for (var i = 0; i < histogramBoundsUs.length; i++) {
      if (us <= histogramBoundsUs[i]) return i;
    }
    return histogramBoundsUs.length;
  }

  /// The bucket interval that contains the [q] quantile (0 < q ≤ 1), as
  /// `(lowerExclusiveUs, upperInclusiveUs)`. The upper bound is null for the
  /// unbounded last bucket. Returns null when there is no data.
  ///
  /// This is an interval, not an exact value: histograms cannot give more.
  (int, int?)? quantileBucket(double q) {
    if (count == 0) return null;
    final rank = (q * count).ceil().clamp(1, count);
    var seen = 0;
    for (var i = 0; i < buckets.length; i++) {
      seen += buckets[i];
      if (seen >= rank) {
        final lower = i == 0 ? 0 : histogramBoundsUs[i - 1];
        final upper = i < histogramBoundsUs.length
            ? histogramBoundsUs[i]
            : null;
        return (lower, upper);
      }
    }
    return null;
  }

  /// JSON representation.
  Map<String, Object?> toJson() => {
    'kind': kind,
    'group': group,
    'count': count,
    'errors': errors,
    'totalUs': totalUs,
    'minUs': minUs,
    'maxUs': maxUs,
    'buckets': buckets,
  };
}
