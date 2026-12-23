/// Formats microseconds for humans: `850us`, `12.3ms`, `1.25s`.
String formatDuration(int us) {
  if (us < 1000) return '${us}us';
  if (us < 1000000) {
    final ms = us / 1000;
    return '${ms < 10 ? ms.toStringAsFixed(2) : ms.toStringAsFixed(1)}ms';
  }
  return '${(us / 1000000).toStringAsFixed(2)}s';
}

/// Formats a histogram bucket interval by its upper bound, e.g. `≤2.50ms`.
String formatBucket((int, int?)? b) {
  if (b == null) return '-';
  final (lo, hi) = b;
  if (hi == null) return '>${formatDuration(lo)}';
  return '≤${formatDuration(hi)}';
}
