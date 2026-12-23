/// Drift adapter for tracelens.
///
/// Records statement timing, row counts, transactions and batches with
/// sanitized SQL shapes. See [TraceLensDriftInterceptor].
library;

export 'src/interceptor.dart' show TraceLensDriftInterceptor;
