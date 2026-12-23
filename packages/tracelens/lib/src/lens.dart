import 'dart:async';
import 'dart:math';

import 'package:meta/meta.dart';

import 'aggregate.dart';
import 'build_mode.dart';
import 'event.dart';
import 'labels.dart';
import 'outcome.dart';
import 'ring_buffer.dart';
import 'session.dart';
import 'vm_bridge.dart';

/// Version of this package, written into exports.
const String tracelensVersion = '0.1.0-dev.1';

/// Kind used for spans created with [TraceLens.trace] and [TraceLens.traceSync].
const String appSpanKind = 'app.span';

/// Group key used once a lens has reached [LocalConfig.maxGroups].
const String overflowGroup = '__overflow__';

/// Limits and options for local capture. Defaults follow docs/architecture.md.
final class LocalConfig {
  /// Creates a configuration.
  const LocalConfig({
    this.maxEvents = 4096,
    this.maxBytes = 2 * 1024 * 1024,
    this.maxGroups = 512,
    this.maxActiveSpans = 256,
    this.maxDictionaryEntries = 512,
    this.maxAttrStringLength = 256,
    this.isolate = 'main',
    this.exposeVmService = true,
    this.metadata = const {},
  });

  /// Maximum retained events.
  final int maxEvents;

  /// Maximum estimated size of retained events.
  final int maxBytes;

  /// Maximum aggregate groups; further groups fold into [overflowGroup].
  final int maxGroups;

  /// Maximum spans in flight; further begins are not recorded.
  final int maxActiveSpans;

  /// Maximum entries per dictionary.
  final int maxDictionaryEntries;

  /// Longer string attributes are truncated.
  final int maxAttrStringLength;

  /// Isolate label written into exports (must be a safe label).
  final String isolate;

  /// Whether to register the read-only `ext.tracelens.*` VM service methods.
  final bool exposeVmService;

  /// Run metadata (scenario, fixture revision...). Keys and values must be
  /// safe labels; others are dropped.
  final Map<String, String> metadata;
}

/// An operation in flight. Pass it back to [TraceLens.end].
final class SpanToken {
  SpanToken._(
    this._lens,
    this._generation,
    this.span,
    this.trace,
    this.parent,
    this.kind,
    this.name,
    this.group,
    this._attrs,
    this._startUs,
  );

  final TraceLens _lens;
  final int _generation;
  final int _startUs;
  final Map<String, AttrValue> _attrs;
  bool _ended = false;

  /// Span ID.
  final String span;

  /// Trace ID, or null when not inside a trace.
  final String? trace;

  /// Parent span ID.
  final String? parent;

  /// Event kind.
  final String kind;

  /// Label.
  final String? name;

  /// Aggregation group.
  final String? group;
}

/// Records traces, spans and module events for one isolate.
///
/// Create one per isolate at your app's composition root and pass it to
/// adapters. Capture is **off** unless created with [TraceLens.local], and it
/// refuses to start in release/product builds.
final class TraceLens {
  TraceLens._(this._config, {required bool enabled, this.refusedReason})
    : _enabled = enabled {
    if (enabled) {
      _session = 'local-${_randomHex()}';
      _clock = Stopwatch()..start();
      _buffer = EventRingBuffer(
        maxEvents: _config.maxEvents,
        maxBytes: _config.maxBytes,
      );
      if (_config.exposeVmService) VmBridge.attach(this);
    }
  }

  /// A lens that records nothing. Every call delegates directly.
  factory TraceLens.off() => TraceLens._(const LocalConfig(), enabled: false);

  /// Local development capture.
  ///
  /// In a product build (`dart.vm.product`, which includes Flutter release)
  /// this returns a disabled lens with [refusedReason] set, whatever the
  /// arguments say.
  factory TraceLens.local({LocalConfig config = const LocalConfig()}) =>
      TraceLens.localForTesting(config: config, productBuild: kProductBuild);

  /// Like [TraceLens.local], with the build mode supplied by a test.
  @visibleForTesting
  factory TraceLens.localForTesting({
    LocalConfig config = const LocalConfig(),
    required bool productBuild,
  }) {
    if (productBuild) {
      return TraceLens._(
        config,
        enabled: false,
        refusedReason: 'Local capture is disabled in release/product builds.',
      );
    }
    return TraceLens._(config, enabled: true);
  }

  final LocalConfig _config;
  bool _enabled;

  /// Why capture was refused, or null.
  final String? refusedReason;

  final Object _zoneKey = Object();
  late final String _session;
  late final Stopwatch _clock;
  late final EventRingBuffer _buffer;
  final Map<String, Aggregate> _aggregates = {};
  final Map<String, Map<String, String>> _dictionaries = {};
  final Map<String, Map<String, String>> _dictionaryIds = {};
  int _generation = 0;
  int _seq = 0;
  int _nextSpan = 0;
  int _nextTrace = 0;
  int _active = 0;
  int _activeOverflow = 0;
  int _groupOverflow = 0;
  int _dictionaryOverflow = 0;
  int _truncated = 0;
  int _invalidLabels = 0;

  /// Whether this lens records anything.
  bool get isEnabled => _enabled;

  /// Session ID, or null when disabled.
  String? get session => _enabled || _generation > 0 ? _session : null;

  /// Runs [body] as a named span. Database calls and nested spans inside it,
  /// including in async continuations, become its children.
  ///
  /// [name] must be a code constant such as `feed.load`.
  Future<T> trace<T>(String name, Future<T> Function() body) {
    if (!_enabled) return body();
    final token = begin(appSpanKind, name: name);
    if (token == null) return body();
    return runZoned(() async {
      try {
        final result = await body();
        end(token);
        return result;
      } catch (e) {
        end(token, outcome: Outcome.error, error: e);
        rethrow;
      }
    }, zoneValues: {_zoneKey: token});
  }

  /// Synchronous version of [trace], e.g. for mapping rows to models.
  T traceSync<T>(String name, T Function() body) {
    if (!_enabled) return body();
    final token = begin(appSpanKind, name: name);
    if (token == null) return body();
    return runZoned(() {
      try {
        final result = body();
        end(token);
        return result;
      } catch (e) {
        end(token, outcome: Outcome.error, error: e);
        rethrow;
      }
    }, zoneValues: {_zoneKey: token});
  }

  /// The innermost span of this lens in the current zone, if any.
  SpanToken? get currentSpan {
    final v = Zone.current[_zoneKey];
    return v is SpanToken && v._lens == this ? v : null;
  }

  /// Starts recording an operation. For adapters and modules.
  ///
  /// The parent is [parent] if given, otherwise [currentSpan]. Returns null
  /// when disabled or when too many spans are in flight; [end] accepts null.
  /// Attribute values must already be safe (no user data).
  SpanToken? begin(
    String kind, {
    String? name,
    String? group,
    Map<String, Object?>? attrs,
    SpanToken? parent,
  }) {
    if (!_enabled) return null;
    if (_active >= _config.maxActiveSpans) {
      _activeOverflow++;
      return null;
    }
    final p = (parent != null && parent._lens == this) ? parent : currentSpan;
    _active++;
    final safeKind = _label(kind);
    return SpanToken._(
      this,
      _generation,
      's${++_nextSpan}',
      p?.trace ?? (safeKind == appSpanKind ? 't${++_nextTrace}' : null),
      p?.span,
      safeKind,
      name == null ? null : _label(name),
      group == null ? null : _label(group),
      _attrs(attrs),
      _clock.elapsedMicroseconds,
    );
  }

  /// Finishes an operation started with [begin].
  ///
  /// Only the runtime type name of [error] is recorded, never its message.
  /// Late completions after [clear], [stop] or [dispose] are discarded.
  void end(
    SpanToken? token, {
    Outcome outcome = Outcome.ok,
    Object? error,
    Map<String, Object?>? attrs,
  }) {
    if (token == null || token._ended || token._lens != this) return;
    token._ended = true;
    if (!_enabled || token._generation != _generation) return;
    _active--;
    final now = _clock.elapsedMicroseconds;
    final elapsed = now - token._startUs;
    final merged = attrs == null
        ? token._attrs
        : ({...token._attrs, ..._attrs(attrs)});
    final failed = outcome == Outcome.error;
    _buffer.add(
      TraceEvent(
        seq: ++_seq,
        trace: token.trace,
        span: token.span,
        parent: token.parent,
        kind: token.kind,
        name: token.name,
        group: token.group,
        offsetUs: token._startUs,
        elapsedUs: elapsed,
        outcome: outcome,
        errorType: failed && error != null ? errorTypeName(error) : null,
        attrs: merged,
      ),
    );
    _aggregate(
      token.kind,
      token.group ?? token.name ?? '',
    ).add(elapsed, error: failed);
  }

  /// Interns [text] in the named dictionary and returns its short ID, or null
  /// when the dictionary is full or the lens is disabled.
  ///
  /// Only put sanitized, privacy-safe text here (e.g. SQL shapes).
  String? intern(String dictionary, String text, {String prefix = 'd'}) {
    if (!_enabled) return null;
    final ids = _dictionaryIds.putIfAbsent(dictionary, () => {});
    final existing = ids[text];
    if (existing != null) return existing;
    if (ids.length >= _config.maxDictionaryEntries) {
      _dictionaryOverflow++;
      return null;
    }
    final id = '$prefix${ids.length + 1}';
    ids[text] = id;
    _dictionaries.putIfAbsent(dictionary, () => {})[id] = text;
    return id;
  }

  /// A privacy-safe copy of everything captured so far.
  SessionSnapshot snapshot() {
    if (!_enabled && _generation == 0) {
      return SessionSnapshot(
        session: 'off',
        isolate: _config.isolate,
        clockDomain: 'none',
        toolVersion: tracelensVersion,
        mode: 'off',
        events: const [],
        aggregates: const [],
        dictionaries: const {},
        completeness: const Completeness(),
      );
    }
    return SessionSnapshot(
      session: _session,
      isolate: isSafeLabel(_config.isolate) ? _config.isolate : invalidLabel,
      clockDomain: 'stopwatch:$_session',
      toolVersion: tracelensVersion,
      mode: 'local',
      events: _buffer.toList(),
      aggregates: _aggregates.values.toList(),
      dictionaries: {
        for (final e in _dictionaries.entries) e.key: Map.of(e.value),
      },
      completeness: completeness,
      metadata: {
        for (final e in _config.metadata.entries)
          if (isSafeLabel(e.key) && isSafeLabel(e.value)) e.key: e.value,
      },
    );
  }

  /// Current data quality counters.
  Completeness get completeness => Completeness(
    droppedEvents: _enabled || _generation > 0 ? _buffer.dropped : 0,
    activeOverflow: _activeOverflow,
    groupOverflow: _groupOverflow,
    dictionaryOverflow: _dictionaryOverflow,
    truncatedFields: _truncated,
    invalidLabels: _invalidLabels,
  );

  /// Discards captured data. Operations in flight are discarded when they end.
  void clear() {
    if (!_enabled) return;
    _generation++;
    _active = 0;
    _buffer.clear();
    _aggregates.clear();
    _dictionaries.clear();
    _dictionaryIds.clear();
    _activeOverflow = 0;
    _groupOverflow = 0;
    _dictionaryOverflow = 0;
    _truncated = 0;
    _invalidLabels = 0;
  }

  /// Stops recording. Captured data stays available to [snapshot].
  void stop() {
    if (!_enabled) return;
    _enabled = false;
    _generation++;
    _active = 0;
  }

  /// Stops recording and detaches from the VM service bridge.
  void dispose() {
    stop();
    VmBridge.detach(this);
  }

  /// Retained events after [afterSeq]. Used by the VM bridge.
  @internal
  Iterable<TraceEvent> eventsAfter(int afterSeq) =>
      _enabled || _generation > 0 ? _buffer.after(afterSeq) : const [];

  /// Oldest retained sequence number. Used by the VM bridge.
  @internal
  int? get firstSeq => _enabled || _generation > 0 ? _buffer.firstSeq : null;

  /// Latest sequence number assigned.
  @internal
  int get lastSeq => _seq;

  /// Generation counter, bumped by [clear] and [stop].
  @internal
  int get generation => _generation;

  Aggregate _aggregate(String kind, String group) {
    final key = '$kind\u0000$group';
    final existing = _aggregates[key];
    if (existing != null) return existing;
    if (_aggregates.length >= _config.maxGroups) {
      _groupOverflow++;
      return _aggregates.putIfAbsent(
        '$kind\u0000$overflowGroup',
        () => Aggregate(kind, overflowGroup),
      );
    }
    return _aggregates[key] = Aggregate(kind, group);
  }

  String _label(String value) {
    if (isSafeLabel(value)) return value;
    _invalidLabels++;
    return invalidLabel;
  }

  Map<String, AttrValue> _attrs(Map<String, Object?>? raw) {
    if (raw == null || raw.isEmpty) return const {};
    final out = <String, AttrValue>{};
    raw.forEach((k, v) {
      if (!isSafeLabel(k)) {
        _invalidLabels++;
        return;
      }
      switch (v) {
        case final String s:
          if (s.length > _config.maxAttrStringLength) {
            _truncated++;
            out[k] = s.substring(0, _config.maxAttrStringLength);
          } else {
            out[k] = s;
          }
        case final int i:
          out[k] = i;
        case final double d when d.isFinite:
          out[k] = d;
        case final bool b:
          out[k] = b;
        default:
        // Other values (objects, lists, null) are never stored.
      }
    });
    return out;
  }
}

/// The error's runtime type name, restricted to identifier characters.
/// Messages and fields are never read.
String errorTypeName(Object error) {
  final raw = error.runtimeType.toString();
  final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9_<>,.$ ]'), '');
  return cleaned.length > 96 ? cleaned.substring(0, 96) : cleaned;
}

String _randomHex() {
  final r = Random();
  return List.generate(8, (_) => r.nextInt(16).toRadixString(16)).join();
}
