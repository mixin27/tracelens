import 'aggregate.dart';
import 'event.dart';
import 'labels.dart';
import 'outcome.dart';

/// Current export schema version.
const int sessionSchemaVersion = 1;

/// Limits applied when reading untrusted session JSON.
const int maxImportedEvents = 1000000;
const int _maxImportedString = 4096;
const int _maxImportedAttrs = 32;

/// Data quality counters. Analysis must take these into account: missing data
/// is inconclusive, never a pass.
final class Completeness {
  /// Creates completeness counters.
  const Completeness({
    this.droppedEvents = 0,
    this.activeOverflow = 0,
    this.groupOverflow = 0,
    this.dictionaryOverflow = 0,
    this.truncatedFields = 0,
    this.invalidLabels = 0,
  });

  /// Events evicted from the ring buffer (aggregates still include them).
  final int droppedEvents;

  /// Operations not recorded because too many spans were in flight.
  final int activeOverflow;

  /// Operations folded into the overflow aggregate group.
  final int groupOverflow;

  /// Dictionary entries refused because a dictionary was full.
  final int dictionaryOverflow;

  /// String attributes that were truncated.
  final int truncatedFields;

  /// Labels replaced because they were not safe constants.
  final int invalidLabels;

  /// Whether every operation is fully represented.
  bool get isComplete =>
      droppedEvents == 0 &&
      activeOverflow == 0 &&
      groupOverflow == 0 &&
      dictionaryOverflow == 0;

  /// JSON representation.
  Map<String, Object?> toJson() => {
    'droppedEvents': droppedEvents,
    'activeOverflow': activeOverflow,
    'groupOverflow': groupOverflow,
    'dictionaryOverflow': dictionaryOverflow,
    'truncatedFields': truncatedFields,
    'invalidLabels': invalidLabels,
  };
}

/// A complete, privacy-safe capture that can be exported, imported, validated
/// and summarized. Shared by the runtime, the CLI and the DevTools extension.
final class SessionSnapshot {
  /// Creates a snapshot.
  const SessionSnapshot({
    required this.session,
    required this.isolate,
    required this.clockDomain,
    required this.toolVersion,
    required this.mode,
    required this.events,
    required this.aggregates,
    required this.dictionaries,
    required this.completeness,
    this.metadata = const {},
  });

  /// Random session ID (not a device or user identifier).
  final String session;

  /// Isolate label supplied by the host.
  final String isolate;

  /// Identifies the clock that `offsetUs` values refer to.
  final String clockDomain;

  /// Version of tracelens that produced the snapshot.
  final String toolVersion;

  /// Capture mode, e.g. `local`.
  final String mode;

  /// Retained events, oldest first.
  final List<TraceEvent> events;

  /// Aggregates over all observed operations, including evicted ones.
  final List<Aggregate> aggregates;

  /// Safe dictionaries, e.g. `sql.shape` → {id: sanitized shape}.
  final Map<String, Map<String, String>> dictionaries;

  /// Data quality counters.
  final Completeness completeness;

  /// Run metadata supplied by the host (scenario, fixture revision...).
  /// Values must be safe labels.
  final Map<String, String> metadata;

  /// JSON representation (the `.tracelens.json` format).
  Map<String, Object?> toJson() => {
    'schema': sessionSchemaVersion,
    'tool': 'tracelens',
    'toolVersion': toolVersion,
    'session': session,
    'isolate': isolate,
    'clockDomain': clockDomain,
    'mode': mode,
    'metadata': metadata,
    'completeness': completeness.toJson(),
    'dictionaries': dictionaries,
    'aggregates': [for (final a in aggregates) a.toJson()],
    'events': [for (final e in events) e.toJson()],
  };

  /// Parses and validates untrusted JSON (already decoded).
  ///
  /// Throws [SessionFormatException] with all problems found.
  static SessionSnapshot fromJson(Object? json) => _SessionReader().read(json);
}

/// Thrown when session JSON is invalid or unsupported.
final class SessionFormatException implements Exception {
  /// Creates the exception.
  SessionFormatException(this.problems, {this.unsupportedVersion = false});

  /// Human-readable problems, each prefixed with a JSON path.
  final List<String> problems;

  /// True when the schema version is not supported (rather than malformed).
  final bool unsupportedVersion;

  @override
  String toString() =>
      'SessionFormatException: ${problems.take(20).join('; ')}'
      '${problems.length > 20 ? ' (+${problems.length - 20} more)' : ''}';
}

final class _SessionReader {
  final problems = <String>[];

  Never _fail({bool unsupported = false}) =>
      throw SessionFormatException(problems, unsupportedVersion: unsupported);

  SessionSnapshot read(Object? json) {
    if (json is! Map<String, Object?>) {
      problems.add(r'$: expected an object');
      _fail();
    }
    final schema = json['schema'];
    if (schema is! int) {
      problems.add(r'$.schema: expected an integer');
      _fail();
    }
    if (schema != sessionSchemaVersion) {
      problems.add(
        '\$.schema: version $schema is not supported '
        '(supported: $sessionSchemaVersion)',
      );
      _fail(unsupported: true);
    }
    if (json['tool'] != 'tracelens') {
      problems.add(r'$.tool: expected "tracelens"');
    }

    final session = _str(json, 'session', r'$') ?? '';
    final isolate = _str(json, 'isolate', r'$') ?? '';
    final clock = _str(json, 'clockDomain', r'$') ?? '';
    final version = _str(json, 'toolVersion', r'$') ?? '';
    final mode = _str(json, 'mode', r'$') ?? '';

    final metadata = <String, String>{};
    final rawMeta = json['metadata'];
    if (rawMeta is Map) {
      rawMeta.forEach((k, v) {
        if (k is String && v is String && isSafeLabel(k) && isSafeLabel(v)) {
          metadata[k] = v;
        } else {
          problems.add('\$.metadata.$k: keys and values must be safe labels');
        }
      });
    } else if (rawMeta != null) {
      problems.add(r'$.metadata: expected an object');
    }

    final c = json['completeness'];
    Completeness completeness = const Completeness();
    if (c is Map<String, Object?>) {
      int n(String k) => _nonNegInt(c[k], '\$.completeness.$k') ?? 0;
      completeness = Completeness(
        droppedEvents: n('droppedEvents'),
        activeOverflow: n('activeOverflow'),
        groupOverflow: n('groupOverflow'),
        dictionaryOverflow: n('dictionaryOverflow'),
        truncatedFields: n('truncatedFields'),
        invalidLabels: n('invalidLabels'),
      );
    } else {
      problems.add(r'$.completeness: expected an object');
    }

    final dictionaries = <String, Map<String, String>>{};
    final d = json['dictionaries'];
    if (d is Map) {
      d.forEach((name, entries) {
        if (name is! String || entries is! Map) {
          problems.add('\$.dictionaries.$name: expected an object');
          return;
        }
        final m = <String, String>{};
        entries.forEach((id, text) {
          if (id is String &&
              text is String &&
              text.length <= _maxImportedString) {
            m[id] = text;
          } else {
            problems.add('\$.dictionaries.$name.$id: expected a short string');
          }
        });
        dictionaries[name] = m;
      });
    } else {
      problems.add(r'$.dictionaries: expected an object');
    }

    final aggregates = <Aggregate>[];
    final a = json['aggregates'];
    if (a is List) {
      for (var i = 0; i < a.length; i++) {
        final agg = _aggregate(a[i], '\$.aggregates[$i]');
        if (agg != null) aggregates.add(agg);
      }
    } else {
      problems.add(r'$.aggregates: expected a list');
    }

    final events = <TraceEvent>[];
    final e = json['events'];
    if (e is List) {
      if (e.length > maxImportedEvents) {
        problems.add('\$.events: more than $maxImportedEvents events');
        _fail();
      }
      var lastSeq = 0;
      for (var i = 0; i < e.length; i++) {
        final ev = _event(e[i], '\$.events[$i]');
        if (ev == null) continue;
        if (ev.seq <= lastSeq) {
          problems.add('\$.events[$i].seq: must increase');
        }
        lastSeq = ev.seq;
        events.add(ev);
      }
    } else {
      problems.add(r'$.events: expected a list');
    }

    if (problems.isNotEmpty) _fail();
    return SessionSnapshot(
      session: session,
      isolate: isolate,
      clockDomain: clock,
      toolVersion: version,
      mode: mode,
      events: events,
      aggregates: aggregates,
      dictionaries: dictionaries,
      completeness: completeness,
      metadata: metadata,
    );
  }

  String? _str(
    Map<String, Object?> m,
    String key,
    String path, {
    bool optional = false,
  }) {
    final v = m[key];
    if (v == null && optional) return null;
    if (v is! String || v.length > _maxImportedString) {
      problems.add('$path.$key: expected a string');
      return null;
    }
    return v;
  }

  int? _nonNegInt(Object? v, String path) {
    if (v is int && v >= 0) return v;
    problems.add('$path: expected a non-negative integer');
    return null;
  }

  Aggregate? _aggregate(Object? raw, String path) {
    if (raw is! Map<String, Object?>) {
      problems.add('$path: expected an object');
      return null;
    }
    final kind = _str(raw, 'kind', path);
    final group = _str(raw, 'group', path);
    final count = _nonNegInt(raw['count'], '$path.count');
    final errors = _nonNegInt(raw['errors'], '$path.errors');
    final total = _nonNegInt(raw['totalUs'], '$path.totalUs');
    final min = _nonNegInt(raw['minUs'], '$path.minUs');
    final max = _nonNegInt(raw['maxUs'], '$path.maxUs');
    final b = raw['buckets'];
    List<int>? buckets;
    if (b is List &&
        b.length == histogramBoundsUs.length + 1 &&
        b.every((x) => x is int && x >= 0)) {
      buckets = b.cast<int>().toList();
    } else {
      problems.add(
        '$path.buckets: expected ${histogramBoundsUs.length + 1} '
        'non-negative integers',
      );
    }
    if ([kind, group, count, errors, total, min, max, buckets].contains(null)) {
      return null;
    }
    if (errors! > count!) problems.add('$path.errors: exceeds count');
    if (buckets!.fold<int>(0, (s, x) => s + x) != count) {
      problems.add('$path.buckets: sum does not match count');
    }
    return Aggregate.restore(
      kind: kind!,
      group: group!,
      count: count,
      errors: errors,
      totalUs: total!,
      minUs: min!,
      maxUs: max!,
      buckets: buckets,
    );
  }

  TraceEvent? _event(Object? raw, String path) {
    if (raw is! Map<String, Object?>) {
      problems.add('$path: expected an object');
      return null;
    }
    final before = problems.length;
    final seq = _nonNegInt(raw['seq'], '$path.seq');
    final span = _str(raw, 'span', path);
    final kind = _str(raw, 'kind', path);
    final offset = _nonNegInt(raw['offsetUs'], '$path.offsetUs');
    final elapsed = _nonNegInt(raw['elapsedUs'], '$path.elapsedUs');
    final rawOutcome = raw['outcome'];
    final outcome = Outcome.tryParse(rawOutcome is String ? rawOutcome : null);
    if (outcome == null) problems.add('$path.outcome: unknown value');
    final trace = _str(raw, 'trace', path, optional: true);
    final parent = _str(raw, 'parent', path, optional: true);
    final name = _str(raw, 'name', path, optional: true);
    final group = _str(raw, 'group', path, optional: true);
    final errorType = _str(raw, 'errorType', path, optional: true);
    final attrs = <String, AttrValue>{};
    final ra = raw['attrs'];
    if (ra is Map) {
      if (ra.length > _maxImportedAttrs) {
        problems.add('$path.attrs: too many attributes');
      }
      ra.forEach((k, v) {
        final ok =
            k is String &&
            ((v is String && v.length <= _maxImportedString) ||
                v is int ||
                v is bool ||
                (v is double && v.isFinite));
        if (ok) {
          attrs[k] = v as Object;
        } else {
          problems.add('$path.attrs.$k: unsupported value');
        }
      });
    } else if (ra != null) {
      problems.add('$path.attrs: expected an object');
    }
    if (problems.length != before) return null;
    return TraceEvent(
      seq: seq!,
      span: span!,
      kind: kind!,
      offsetUs: offset!,
      elapsedUs: elapsed!,
      outcome: outcome!,
      trace: trace,
      parent: parent,
      name: name,
      group: group,
      errorType: errorType,
      attrs: attrs,
    );
  }
}
