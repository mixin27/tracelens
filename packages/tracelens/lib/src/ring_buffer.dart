import 'event.dart';

/// Bounded buffer of completed events. Evicts the oldest events when either
/// the event count or the estimated byte size exceeds its limit.
final class EventRingBuffer {
  /// Creates a buffer with the given limits.
  EventRingBuffer({required this.maxEvents, required this.maxBytes})
    : assert(maxEvents > 0),
      _slots = List<TraceEvent?>.filled(maxEvents, null);

  /// Maximum number of retained events.
  final int maxEvents;

  /// Maximum estimated encoded size of retained events.
  final int maxBytes;

  final List<TraceEvent?> _slots;
  int _head = 0; // index of the oldest event
  int _length = 0;
  int _bytes = 0;

  /// Events evicted since creation or the last [clear].
  int dropped = 0;

  /// Number of retained events.
  int get length => _length;

  /// Estimated size of retained events.
  int get estimatedBytes => _bytes;

  /// Sequence number of the oldest retained event, or null when empty.
  int? get firstSeq => _length == 0 ? null : _slots[_head]!.seq;

  /// Sequence number of the newest retained event, or null when empty.
  int? get lastSeq =>
      _length == 0 ? null : _slots[(_head + _length - 1) % maxEvents]!.seq;

  /// Appends [event], evicting old events as needed.
  void add(TraceEvent event) {
    final size = event.estimatedBytes;
    if (_length == maxEvents) _evictOldest();
    while (_length > 0 && _bytes + size > maxBytes) {
      _evictOldest();
    }
    _slots[(_head + _length) % maxEvents] = event;
    _length++;
    _bytes += size;
  }

  void _evictOldest() {
    final old = _slots[_head]!;
    _slots[_head] = null;
    _head = (_head + 1) % maxEvents;
    _length--;
    _bytes -= old.estimatedBytes;
    dropped++;
  }

  /// Retained events with `seq > afterSeq`, oldest first, at most [limit].
  Iterable<TraceEvent> after(int afterSeq, {int? limit}) sync* {
    var emitted = 0;
    for (var i = 0; i < _length; i++) {
      final e = _slots[(_head + i) % maxEvents]!;
      if (e.seq <= afterSeq) continue;
      if (limit != null && emitted >= limit) return;
      emitted++;
      yield e;
    }
  }

  /// All retained events, oldest first.
  List<TraceEvent> toList() => after(0).toList();

  /// Removes all events and resets the dropped counter.
  void clear() {
    _slots.fillRange(0, maxEvents, null);
    _head = 0;
    _length = 0;
    _bytes = 0;
    dropped = 0;
  }
}
