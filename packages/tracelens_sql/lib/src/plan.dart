/// SQLite query plans: a sanitized, versioned model, a conservative parser
/// for `EXPLAIN QUERY PLAN` rows, and the text encoding stored in sessions.
///
/// Pure Dart (no `dart:io`), shared by the runtime, CLI and DevTools panel.
library;

import 'dart:convert';

/// Keyed-data dictionary that holds plans, keyed by SQL shape ID.
const String sqlPlanDictionary = '#sql.plan';

/// Version of the plan encoding.
const int planEncodingVersion = 1;

/// Most nodes kept per plan; extra nodes are dropped and flagged.
const int maxPlanNodes = 64;

/// Longest node detail kept.
const int maxPlanDetailLength = 200;

/// What a plan node does, as far as the parser can tell.
enum PlanOp {
  /// Full table scan without an index (`SCAN t`).
  scanTable,

  /// Scan in index order (`SCAN t USING [COVERING] INDEX i`).
  scanIndex,

  /// Indexed lookup (`SEARCH t USING ...`).
  search,

  /// Temporary B-tree for ORDER BY, GROUP BY or DISTINCT.
  tempBTree,

  /// Structure: subqueries, co-routines, compound queries, constant rows,
  /// multi-index OR, bloom filters.
  structure,

  /// A detail the parser does not recognize. Dependent rules are skipped.
  unknown,
}

/// Where a plan came from.
enum PlanSource {
  /// Captured by the app's `PlanProbe` on its own executor.
  probe,

  /// Supplied by a user for offline exploration; labeled as such.
  supplied,
}

/// One sanitized plan node.
final class PlanNode {
  /// Creates a node. Prefer [QueryPlan.parse].
  const PlanNode({
    required this.id,
    required this.parent,
    required this.detail,
    required this.op,
    this.table,
    this.index,
    this.covering = false,
  });

  /// Node ID from SQLite.
  final int id;

  /// Parent node ID (0 for top level).
  final int parent;

  /// Sanitized detail text: identifiers kept, literals replaced by `?`.
  final String detail;

  /// Classified operation.
  final PlanOp op;

  /// Table (or alias) the node reads, when known.
  final String? table;

  /// Index used, when known.
  final String? index;

  /// Whether the index covers the query (no table lookups).
  final bool covering;

  /// Whether this node is a scan of a whole table without an index.
  bool get isFullScan => op == PlanOp.scanTable;
}

/// A sanitized query plan for one SQL shape.
final class QueryPlan {
  /// Creates a plan.
  const QueryPlan({
    required this.nodes,
    required this.source,
    this.name,
    this.sqliteVersion,
    this.capturedAtUs,
    this.truncated = false,
  });

  /// Builds a plan from raw `EXPLAIN QUERY PLAN` rows: `(id, parent, detail)`.
  /// Details are sanitized and classified; the raw text is not kept.
  factory QueryPlan.parse(
    Iterable<(int, int, String)> rows, {
    PlanSource source = PlanSource.probe,
    String? name,
    String? sqliteVersion,
    int? capturedAtUs,
  }) {
    final nodes = <PlanNode>[];
    var truncated = false;
    for (final (id, parent, detail) in rows) {
      if (nodes.length >= maxPlanNodes) {
        truncated = true;
        break;
      }
      nodes.add(classifyPlanDetail(id, parent, sanitizePlanDetail(detail)));
    }
    return QueryPlan(
      nodes: nodes,
      source: source,
      name: name,
      sqliteVersion: sqliteVersion,
      capturedAtUs: capturedAtUs,
      truncated: truncated,
    );
  }

  /// Nodes in SQLite order.
  final List<PlanNode> nodes;

  /// Provenance.
  final PlanSource source;

  /// Probe registration name, if captured by a probe.
  final String? name;

  /// SQLite version reported by the app, if known.
  final String? sqliteVersion;

  /// Session offset (µs) when the plan was captured, if known.
  final int? capturedAtUs;

  /// Whether nodes were dropped to stay within [maxPlanNodes].
  final bool truncated;

  /// Whether every node was recognized. Rules that read plans skip plans
  /// with unknown nodes.
  bool get fullyParsed =>
      nodes.isNotEmpty && nodes.every((n) => n.op != PlanOp.unknown);

  /// Full table scans.
  Iterable<PlanNode> get fullScans => nodes.where((n) => n.isFullScan);

  /// Temporary B-trees (sorting or grouping without an index).
  Iterable<PlanNode> get tempBTrees =>
      nodes.where((n) => n.op == PlanOp.tempBTree);

  /// Indented text, one node per line, for display and text equivalents.
  String toText() {
    final depth = <int, int>{0: -1};
    final out = StringBuffer();
    for (final n in nodes) {
      final d = (depth[n.parent] ?? -1) + 1;
      depth[n.id] = d;
      out.writeln('${'  ' * d}${n.detail}');
    }
    return out.toString().trimRight();
  }

  /// Encodes the plan for a keyed-data dictionary (at most 4096 chars; nodes
  /// are dropped from the end and [truncated] set if needed).
  String encode() {
    var keep = nodes.length;
    while (true) {
      final text = jsonEncode({
        'v': planEncodingVersion,
        'source': source.name,
        'name': ?name,
        'sqlite': ?sqliteVersion,
        'atUs': ?capturedAtUs,
        if (truncated || keep < nodes.length) 'truncated': true,
        'nodes': [
          for (final n in nodes.take(keep)) [n.id, n.parent, n.detail],
        ],
      });
      if (text.length <= 4096 || keep == 0) return text;
      keep--;
    }
  }

  /// Decodes untrusted text written by [encode]. Details are sanitized and
  /// classified again. Returns null when the text is not a valid plan.
  static QueryPlan? decode(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?> || json['v'] != planEncodingVersion) {
      return null;
    }
    final rawNodes = json['nodes'];
    if (rawNodes is! List) return null;
    final rows = <(int, int, String)>[];
    for (final n in rawNodes) {
      if (n is! List || n.length != 3) return null;
      final [id, parent, detail] = n;
      if (id is! int || parent is! int || detail is! String) return null;
      rows.add((id, parent, detail));
    }
    final map = json;
    String? str(String k) {
      final v = map[k];
      return v is String && v.length <= 64 ? v : null;
    }

    final plan = QueryPlan.parse(
      rows,
      source: json['source'] == 'supplied'
          ? PlanSource.supplied
          : PlanSource.probe,
      name: str('name'),
      sqliteVersion: str('sqlite'),
      capturedAtUs: json['atUs'] is int ? json['atUs'] as int : null,
    );
    return json['truncated'] == true
        ? QueryPlan(
            nodes: plan.nodes,
            source: plan.source,
            name: plan.name,
            sqliteVersion: plan.sqliteVersion,
            capturedAtUs: plan.capturedAtUs,
            truncated: true,
          )
        : plan;
  }
}

/// Plans in a session's dictionaries, keyed by shape ID. Invalid entries are
/// skipped.
Map<String, QueryPlan> plansIn(Map<String, Map<String, String>> dictionaries) {
  final out = <String, QueryPlan>{};
  final dict = dictionaries[sqlPlanDictionary];
  if (dict == null) return out;
  for (final MapEntry(:key, :value) in dict.entries) {
    final plan = QueryPlan.decode(value);
    if (plan != null) out[key] = plan;
  }
  return out;
}

final RegExp _string = RegExp(r"'(?:[^']|'')*'");
final RegExp _blob = RegExp(r"[xX]'[0-9A-Fa-f]*'");
final RegExp _number = RegExp(
  r'(?<![A-Za-z0-9_])[0-9]+(?:\.[0-9]+)?(?![A-Za-z0-9_])',
);
final RegExp _ascii = RegExp(r'^[\x20-\x7e]*$');

/// Replaces literals in a plan detail with `?`. Identifiers (tables, indexes,
/// columns) are kept, like in SQL shapes. Non-ASCII details become an opaque
/// marker.
String sanitizePlanDetail(String detail) {
  final oneLine = detail.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (!_ascii.hasMatch(oneLine)) return '(unrecognized detail)';
  var s = oneLine
      .replaceAll(_blob, '?')
      .replaceAll(_string, '?')
      .replaceAll(_number, '?');
  if (s.length > maxPlanDetailLength) {
    s = '${s.substring(0, maxPlanDetailLength - 1)}…';
  }
  return s;
}

final RegExp _scan = RegExp(
  r'^SCAN (?:TABLE )?([A-Za-z_][\w$]*|"[^"]+")(?: AS [\w$]+)?'
  r'(?: USING (COVERING )?INDEX ([\w$]+|"[^"]+"))?(?: \(.*\))?$',
);
final RegExp _search = RegExp(
  r'^SEARCH (?:TABLE )?([A-Za-z_][\w$]*|"[^"]+")(?: AS [\w$]+)? USING '
  r'(?:(AUTOMATIC )?(COVERING )?INDEX ([\w$]*|"[^"]+")|INTEGER PRIMARY KEY|PRIMARY KEY)'
  r'(?: \(.*\))?$',
);
final RegExp _structure = RegExp(
  r'^(SCAN CONSTANT ROW|(CORRELATED )?(LIST|SCALAR) SUBQUERY\b.*|'
  r'CO-ROUTINE\b.*|MATERIALIZE\b.*|COMPOUND QUERY|LEFT-MOST SUBQUERY|'
  r'UNION ALL|UNION USING TEMP B-TREE|INTERSECT USING TEMP B-TREE|'
  r'EXCEPT USING TEMP B-TREE|MULTI-INDEX OR|INDEX \S+|BLOOM FILTER ON\b.*|'
  r'SCAN \S+ VIRTUAL TABLE\b.*|RIGHT-JOIN\b.*|'
  r'MERGE \((UNION|UNION ALL|INTERSECT|EXCEPT)\)|LEFT|RIGHT)$',
);

/// Classifies one sanitized detail. Unknown formats are kept as text with
/// [PlanOp.unknown].
PlanNode classifyPlanDetail(int id, int parent, String detail) {
  if (_structure.hasMatch(detail)) {
    return PlanNode(
      id: id,
      parent: parent,
      detail: detail,
      op: PlanOp.structure,
    );
  }
  if (detail.startsWith('USE TEMP B-TREE FOR ')) {
    return PlanNode(
      id: id,
      parent: parent,
      detail: detail,
      op: PlanOp.tempBTree,
    );
  }
  final scan = _scan.firstMatch(detail);
  if (scan != null) {
    final index = scan.group(3);
    return PlanNode(
      id: id,
      parent: parent,
      detail: detail,
      op: index == null ? PlanOp.scanTable : PlanOp.scanIndex,
      table: scan.group(1),
      index: index,
      covering: scan.group(2) != null,
    );
  }
  final search = _search.firstMatch(detail);
  if (search != null) {
    final index = search.group(4);
    return PlanNode(
      id: id,
      parent: parent,
      detail: detail,
      op: PlanOp.search,
      table: search.group(1),
      index: index == null || index.isEmpty ? null : index,
      covering: search.group(3) != null,
    );
  }
  return PlanNode(id: id, parent: parent, detail: detail, op: PlanOp.unknown);
}
