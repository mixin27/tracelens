import 'package:drift/drift.dart';
import 'package:tracelens/tracelens.dart';

/// Records Drift watch streams with [TraceLens.observeStream].
///
/// ```dart
/// final items = (select(issues)..limit(50)).watchTraced(lens, 'feed.items');
/// ```
///
/// Each listener gets a `stream.subscription` span and each result list a
/// `stream.emission` event with its row count. The re-run selects themselves
/// are recorded by [TraceLensDriftInterceptor] as usual.
extension TraceLensSelectable<T> on Selectable<T> {
  /// [watch] recorded under [name], which must be a safe label.
  Stream<List<T>> watchTraced(TraceLens lens, String name) =>
      lens.observeStream(name, watch());

  /// [watchSingleOrNull] recorded under [name].
  Stream<T?> watchSingleOrNullTraced(TraceLens lens, String name) =>
      lens.observeStream(
        name,
        watchSingleOrNull(),
        itemCount: (v) => v == null ? 0 : 1,
      );
}
