import 'package:tracelens/tracelens.dart';

import 'plan.dart';
import 'recorder.dart';
import 'sanitizer.dart';

/// Runs `EXPLAIN QUERY PLAN` on the app's own connection and returns the rows
/// as `(id, parent, detail)`. Adapters provide one (for example
/// `driftExplain(db)` or `sqfliteExplain(db)`).
typedef ExplainRunner =
    Future<List<(int, int, String)>> Function(String sql, List<Object?> args);

/// Result of [PlanProbe.capture].
enum PlanCaptureStatus {
  /// The plan was captured and stored in the session.
  captured,

  /// Capture is off (release build, disabled lens).
  disabled,

  /// No query is registered under that name.
  unknownName,

  /// Called inside a transaction or another recorded database operation,
  /// where a second statement could re-enter the driver. Nothing ran.
  reentrant,

  /// The plan did not fit the session (dictionary full or too long).
  notStored,

  /// The driver refused the `EXPLAIN` statement. Error text is not kept.
  failed,
}

/// Captures query plans for **trusted, app-registered** read queries.
///
/// The app registers a query under a name and later asks for its plan with
/// the arguments it is about to use. The probe runs `EXPLAIN QUERY PLAN`
/// once, on the app's own connection, outside timed work, and stores only
/// sanitized plan nodes keyed by the query's SQL shape ID, so tools can show
/// the plan next to that shape. Arguments are used for that one call and
/// never kept. The original statement is never executed by the probe, and
/// tools (CLI, DevTools) can never submit SQL.
///
/// ```dart
/// final probe = PlanProbe(lens, explain: driftExplain(db))
///   ..register('feed.first_page', firstPageSql);
/// await probe.capture('feed.first_page', [team]);
/// ```
final class PlanProbe {
  /// Creates a probe that stores plans in [lens].
  ///
  /// [sqliteVersion] is optional provenance shown next to the plan.
  PlanProbe(
    this.lens, {
    required ExplainRunner explain,
    String? sqliteVersion,
    SqlSanitizer? sanitizer,
  }) : _explain = explain,
       _sqliteVersion =
           sqliteVersion != null &&
               RegExp(r'^[0-9.]{1,16}$').hasMatch(sqliteVersion)
           ? sqliteVersion
           : null,
       _sanitizer = sanitizer ?? SqlSanitizer();

  /// The lens that receives plans.
  final TraceLens lens;

  final ExplainRunner _explain;
  final String? _sqliteVersion;
  final SqlSanitizer _sanitizer;
  final Map<String, (String, String)> _queries = {};

  /// Registered query names.
  Iterable<String> get names => _queries.keys;

  /// Registers [sql] under [name] (a safe label such as `feed.first_page`).
  ///
  /// Only a single `SELECT` (or `WITH … SELECT`) is accepted: writes, schema
  /// changes, PRAGMAs, multi-statement and opaque SQL throw [ArgumentError].
  void register(String name, String sql) {
    if (!isSafeLabel(name)) {
      throw ArgumentError.value(name, 'name', 'must be a safe label');
    }
    final shape = _sanitizer.sanitize(sql);
    if (shape.operation != SqlOperation.select ||
        shape.isOpaque ||
        shape.multiStatement ||
        shape.truncated) {
      throw ArgumentError.value(
        name,
        'sql',
        'plan probes accept a single, recognizable SELECT only',
      );
    }
    _queries[name] = (sql, shape.text!);
  }

  /// Captures the plan of the query registered as [name] with [args].
  ///
  /// Never throws for driver errors: it returns [PlanCaptureStatus.failed]
  /// without keeping the error. Call it outside timed work (for example
  /// once after a screen loads, or from a debug action).
  Future<PlanCaptureStatus> capture(
    String name, [
    List<Object?> args = const [],
  ]) async {
    if (!lens.isEnabled) return PlanCaptureStatus.disabled;
    final query = _queries[name];
    if (query == null) return PlanCaptureStatus.unknownName;
    if (insideRecordedOperation(lens)) return PlanCaptureStatus.reentrant;
    final (sql, shapeText) = query;
    final List<(int, int, String)> rows;
    try {
      // Marked as nested so adapters do not record the EXPLAIN as a call.
      rows = await runUnrecorded(
        lens,
        () => _explain('EXPLAIN QUERY PLAN $sql', List.of(args)),
      );
    } on Object {
      return PlanCaptureStatus.failed;
    }
    final shapeId = lens.intern(sqlShapeDictionary, shapeText, prefix: 'q');
    if (shapeId == null) return PlanCaptureStatus.notStored;
    final plan = QueryPlan.parse(
      rows,
      name: name,
      sqliteVersion: _sqliteVersion,
      capturedAtUs: lens.elapsedUs,
    );
    return lens.annotate(sqlPlanDictionary, shapeId, plan.encode())
        ? PlanCaptureStatus.captured
        : PlanCaptureStatus.notStored;
  }
}
