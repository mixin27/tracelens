import 'outcome.dart';

/// Attribute values allowed in events: strings, integers, finite doubles and
/// booleans. Nothing else is ever stored.
typedef AttrValue = Object;

/// One completed operation, as stored in the buffer and in exports.
///
/// Times are integer microseconds relative to the session's monotonic origin.
final class TraceEvent {
  /// Creates an event. Callers are responsible for sanitizing [attrs].
  const TraceEvent({
    required this.seq,
    required this.span,
    required this.kind,
    required this.offsetUs,
    required this.elapsedUs,
    required this.outcome,
    this.trace,
    this.parent,
    this.name,
    this.group,
    this.errorType,
    this.attrs = const {},
  });

  /// Monotonic sequence number within the session, starting at 1.
  final int seq;

  /// Trace ID, or null when the operation ran outside any trace.
  final String? trace;

  /// Span ID of this operation.
  final String span;

  /// Parent span ID, if any.
  final String? parent;

  /// Event kind, e.g. `app.span` or `db.call`.
  final String kind;

  /// Developer-supplied label, e.g. `feed.load`.
  final String? name;

  /// Aggregation key within [kind], e.g. a sanitized SQL shape ID.
  final String? group;

  /// Start time, µs from the session origin.
  final int offsetUs;

  /// Duration in µs, measured at the adapter's interception boundary.
  final int elapsedUs;

  /// How the operation finished.
  final Outcome outcome;

  /// Runtime type name of the error, when [outcome] is [Outcome.error].
  /// Error messages are never recorded.
  final String? errorType;

  /// Module-specific attributes (see each module's documentation).
  final Map<String, AttrValue> attrs;

  /// JSON representation used by exports and the VM bridge.
  Map<String, Object?> toJson() => {
    'seq': seq,
    if (trace != null) 'trace': trace,
    'span': span,
    if (parent != null) 'parent': parent,
    'kind': kind,
    if (name != null) 'name': name,
    if (group != null) 'group': group,
    'offsetUs': offsetUs,
    'elapsedUs': elapsedUs,
    'outcome': outcome.name,
    if (errorType != null) 'errorType': errorType,
    if (attrs.isNotEmpty) 'attrs': attrs,
  };

  /// Rough encoded size in bytes, used for buffer limits.
  int get estimatedBytes {
    var n = 96 + span.length + kind.length;
    n += (trace?.length ?? 0) + (parent?.length ?? 0) + (name?.length ?? 0);
    n += (group?.length ?? 0) + (errorType?.length ?? 0);
    attrs.forEach((k, v) {
      n += k.length + 8 + (v is String ? v.length : 12);
    });
    return n;
  }
}
