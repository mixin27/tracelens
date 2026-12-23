/// Drift adapter for tracelens.
///
/// Records statement timing, row counts, transactions and batches with
/// sanitized SQL shapes, and watch streams with [TraceLensSelectable]. See
/// [TraceLensDriftInterceptor].
library;

export 'src/interceptor.dart' show TraceLensDriftInterceptor;
export 'src/watch.dart' show TraceLensSelectable;
export 'src/explain.dart' show driftExplain;
