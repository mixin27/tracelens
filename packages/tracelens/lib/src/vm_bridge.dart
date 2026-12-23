import 'dart:convert';
import 'dart:developer' as developer;

import 'package:meta/meta.dart';

import 'build_mode.dart';
import 'lens.dart';
import 'summary.dart';

/// Protocol version range served by `ext.tracelens.*`.
const int vmProtocolVersion = 2;

/// Hard limits for one `ext.tracelens.read` response.
const int maxPageEvents = 200;
const int maxPageBytes = 128 * 1024;

/// Read-only VM service methods for DevTools.
///
/// Methods are registered at most once per isolate. Registering a name twice
/// throws in the VM, and statics survive hot reload, so a static flag guards
/// the registration. Nothing is registered in product builds.
///
/// Not part of the public API; the static helpers are visible for tests.
abstract final class VmBridge {
  static bool _registered = false;
  static final List<TraceLens> _lenses = [];

  /// Makes [lens] visible to the bridge, registering methods on first use.
  static void attach(TraceLens lens) {
    if (kProductBuild) return;
    if (!_lenses.contains(lens)) _lenses.add(lens);
    if (_registered) return;
    _registered = true;
    try {
      developer.registerExtension('ext.tracelens.hello', _hello);
      developer.registerExtension('ext.tracelens.read', _read);
      developer.registerExtension('ext.tracelens.summary', _summary);
      developer.registerExtension('ext.tracelens.state', _state);
    } on ArgumentError {
      // Already registered by an earlier copy of this library in the isolate.
    }
  }

  /// Removes [lens] from the bridge.
  static void detach(TraceLens lens) => _lenses.remove(lens);

  /// Lenses currently attached (for tests).
  @visibleForTesting
  static List<TraceLens> get lenses => List.unmodifiable(_lenses);

  static TraceLens? _find(Map<String, String> params) {
    final id = params['session'];
    for (final l in _lenses.reversed) {
      if (id == null || l.session == id) return l;
    }
    return null;
  }

  static developer.ServiceExtensionResponse _ok(Object json) =>
      developer.ServiceExtensionResponse.result(jsonEncode(json));

  static developer.ServiceExtensionResponse _missing() =>
      developer.ServiceExtensionResponse.error(
        developer.ServiceExtensionResponse.extensionErrorMin,
        'No tracelens session in this isolate.',
      );

  static Future<developer.ServiceExtensionResponse> _hello(
    String method,
    Map<String, String> params,
  ) async => _ok(hello());

  static Future<developer.ServiceExtensionResponse> _read(
    String method,
    Map<String, String> params,
  ) async {
    final lens = _find(params);
    if (lens == null) return _missing();
    final after = int.tryParse(params['afterSeq'] ?? '') ?? 0;
    final limit = int.tryParse(params['limit'] ?? '') ?? maxPageEvents;
    return _ok(read(lens, afterSeq: after, limit: limit));
  }

  static Future<developer.ServiceExtensionResponse> _state(
    String method,
    Map<String, String> params,
  ) async {
    final lens = _find(params);
    return lens == null ? _missing() : _ok(state(lens));
  }

  static Future<developer.ServiceExtensionResponse> _summary(
    String method,
    Map<String, String> params,
  ) async {
    final lens = _find(params);
    if (lens == null) return _missing();
    return _ok(summary(lens));
  }

  /// Body of `ext.tracelens.hello`.
  @visibleForTesting
  static Map<String, Object?> hello() => {
    'protocol': {'min': vmProtocolVersion, 'max': vmProtocolVersion},
    'toolVersion': tracelensVersion,
    'sessions': [
      for (final l in _lenses)
        if (l.session != null)
          {
            'session': l.session,
            'generation': l.generation,
            'enabled': l.isEnabled,
            'firstSeq': l.firstSeq,
            'lastSeq': l.lastSeq,
          },
    ],
  };

  /// Body of `ext.tracelens.read`: one page of events after [afterSeq].
  @visibleForTesting
  static Map<String, Object?> read(
    TraceLens lens, {
    required int afterSeq,
    int limit = maxPageEvents,
  }) {
    final cap = limit.clamp(1, maxPageEvents);
    final events = <Map<String, Object?>>[];
    var bytes = 0;
    var more = false;
    for (final e in lens.eventsAfter(afterSeq)) {
      if (events.length >= cap || bytes + e.estimatedBytes > maxPageBytes) {
        more = true;
        break;
      }
      bytes += e.estimatedBytes;
      events.add(e.toJson());
    }
    final first = lens.firstSeq;
    return {
      'session': lens.session,
      'generation': lens.generation,
      'events': events,
      'nextSeq': events.isEmpty ? afterSeq : events.last['seq'],
      'more': more,
      // True when events between afterSeq and the oldest retained one were
      // evicted before the reader got them.
      'gap': first != null && first > afterSeq + 1,
    };
  }

  /// Body of `ext.tracelens.state` (protocol 2): the session in the
  /// `.tracelens.json` format without events, plus `firstSeq`/`lastSeq`.
  /// Readers fetch events with `ext.tracelens.read` and validate the
  /// assembled document with `SessionSnapshot.fromJson`, exactly like an
  /// imported file. Size is bounded by `maxGroups` and the dictionary limits.
  @visibleForTesting
  static Map<String, Object?> state(TraceLens lens) => {
    ...lens.snapshot(includeEvents: false).toJson(),
    'generation': lens.generation,
    'firstSeq': lens.firstSeq,
    'lastSeq': lens.lastSeq,
  };

  /// Body of `ext.tracelens.summary`.
  @visibleForTesting
  static Map<String, Object?> summary(TraceLens lens) {
    final snap = lens.snapshot();
    return {
      ...SessionSummary.of(snap).toJson(),
      'dictionaries': snap.dictionaries,
    };
  }
}
