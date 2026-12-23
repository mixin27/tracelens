import 'dart:convert';

import 'package:tracelens/session.dart';

/// Calls one `ext.tracelens.*` VM service method and returns its JSON body.
///
/// In DevTools this goes through `serviceManager`; tests call the bridge
/// directly. Errors (no session, disconnected) are thrown as exceptions.
typedef ExtensionCall =
    Future<Map<String, Object?>> Function(
      String method,
      Map<String, String> args,
    );

/// VM bridge protocol version this panel speaks.
const int panelProtocolVersion = 2;

/// One tracelens session advertised by `ext.tracelens.hello`.
final class LiveSessionInfo {
  /// Creates the info.
  const LiveSessionInfo({
    required this.session,
    required this.enabled,
    required this.generation,
  });

  /// Session ID.
  final String session;

  /// Whether the lens is still recording.
  final bool enabled;

  /// Bumped by `clear()` and `stop()` in the app.
  final int generation;
}

/// Result of `ext.tracelens.hello`.
final class HelloResult {
  /// Creates the result.
  const HelloResult({
    required this.protocolMin,
    required this.protocolMax,
    required this.toolVersion,
    required this.sessions,
  });

  /// Parses an untrusted response. Unknown or malformed fields become
  /// defaults that make [compatible] false rather than throwing.
  factory HelloResult.fromJson(Map<String, Object?> json) {
    final protocol = json['protocol'];
    int intOf(Object? m, String k) =>
        m is Map && m[k] is int ? m[k] as int : -1;
    final sessions = <LiveSessionInfo>[];
    final raw = json['sessions'];
    if (raw is List) {
      for (final s in raw) {
        if (s is Map && s['session'] is String) {
          sessions.add(
            LiveSessionInfo(
              session: s['session'] as String,
              enabled: s['enabled'] == true,
              generation: s['generation'] is int ? s['generation'] as int : 0,
            ),
          );
        }
      }
    }
    return HelloResult(
      protocolMin: intOf(protocol, 'min'),
      protocolMax: intOf(protocol, 'max'),
      toolVersion: json['toolVersion'] is String
          ? json['toolVersion'] as String
          : 'unknown',
      sessions: sessions,
    );
  }

  /// Oldest protocol version the app supports.
  final int protocolMin;

  /// Newest protocol version the app supports.
  final int protocolMax;

  /// tracelens version in the app.
  final String toolVersion;

  /// Sessions in the main isolate.
  final List<LiveSessionInfo> sessions;

  /// Whether this panel can talk to the app.
  bool get compatible =>
      protocolMin <= panelProtocolVersion &&
      panelProtocolVersion <= protocolMax;
}

/// One refresh of a live session.
final class LiveUpdate {
  /// Creates the update.
  const LiveUpdate({
    required this.snapshot,
    required this.lostEvents,
    required this.trimmedEvents,
    required this.restarted,
  });

  /// Validated snapshot: the panel's retained events plus the app's current
  /// aggregates, dictionaries and completeness.
  final SessionSnapshot snapshot;

  /// Events the app evicted before the panel could read them (cumulative
  /// for this generation).
  final int lostEvents;

  /// Old events the panel dropped to stay within its own limit (cumulative).
  final int trimmedEvents;

  /// True when the app cleared or stopped the session since the last update,
  /// so retained events were re-read from scratch.
  final bool restarted;
}

/// Incrementally mirrors one live session over the read-only VM bridge.
///
/// Each [poll] reads new events by `afterSeq`, then the session state, and
/// validates the assembled document with [SessionSnapshot.fromJson], the same
/// path as an imported file. Nothing is ever sent to the app except these
/// read-only calls.
final class LiveSessionClient {
  /// Creates a client for [session].
  LiveSessionClient(this._call, this.session, {this.maxEvents = 20000});

  final ExtensionCall _call;

  /// Session being mirrored.
  final String session;

  /// Most events the panel keeps; older ones are dropped and counted.
  final int maxEvents;

  final List<Object?> _events = [];
  int _afterSeq = 0;
  int? _generation;
  int _lost = 0;
  int _trimmed = 0;

  /// Calls `ext.tracelens.hello`.
  static Future<HelloResult> hello(ExtensionCall call) async =>
      HelloResult.fromJson(await call('ext.tracelens.hello', const {}));

  /// Reads new events and the current state.
  ///
  /// Throws [SessionFormatException] when the app sends data that does not
  /// validate, and rethrows transport errors from the [ExtensionCall].
  Future<LiveUpdate> poll() async {
    var restarted = false;
    // Events first, then state: aggregates are then never behind events.
    var page = await _read();
    final generation = page['generation'];
    if (_generation != null && generation != _generation) {
      _reset();
      restarted = true;
      page = await _read();
    }
    _generation = generation is int ? generation : null;
    while (true) {
      _append(page);
      if (page['more'] != true) break;
      page = await _read();
    }

    final state = Map<String, Object?>.of(
      await _call('ext.tracelens.state', {'session': session}),
    );
    final stateGeneration = state['generation'];
    if (stateGeneration is int && stateGeneration != _generation) {
      // Cleared between the reads; the next poll starts over.
      _generation = -1;
    }
    state
      ..remove('generation')
      ..remove('firstSeq')
      ..remove('lastSeq')
      ..['events'] = _events;
    // Round-trip through JSON text so validation sees exactly what a file
    // import would see.
    final snapshot = SessionSnapshot.fromJson(jsonDecode(jsonEncode(state)));
    return LiveUpdate(
      snapshot: snapshot,
      lostEvents: _lost,
      trimmedEvents: _trimmed,
      restarted: restarted,
    );
  }

  Future<Map<String, Object?>> _read() => _call('ext.tracelens.read', {
    'session': session,
    'afterSeq': '$_afterSeq',
  });

  void _append(Map<String, Object?> page) {
    final events = page['events'];
    if (events is! List) {
      throw SessionFormatException(['\$.events: not a list']);
    }
    if (page['gap'] == true && events.isNotEmpty) {
      final first = events.first;
      final seq = first is Map ? first['seq'] : null;
      if (seq is int && seq > _afterSeq + 1) _lost += seq - _afterSeq - 1;
    }
    _events.addAll(events);
    final next = page['nextSeq'];
    if (next is int && next > _afterSeq) _afterSeq = next;
    final excess = _events.length - maxEvents;
    if (excess > 0) {
      _events.removeRange(0, excess);
      _trimmed += excess;
    }
  }

  void _reset() {
    _events.clear();
    _afterSeq = 0;
    _lost = 0;
    _trimmed = 0;
  }
}
