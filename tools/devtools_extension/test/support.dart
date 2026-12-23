import 'dart:convert';

// The bridge bodies are visible for testing; using them here exercises the
// real protocol without a VM service connection.
// ignore: implementation_imports
import 'package:tracelens/src/vm_bridge.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_devtools/src/data/live_client.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

TraceLens testLens({int maxEvents = 4096}) => TraceLens.localForTesting(
  config: LocalConfig(maxEvents: maxEvents, exposeVmService: false),
  productBuild: false,
);

/// An [ExtensionCall] backed by [VmBridge] for [lens], with JSON round-trips
/// like the real VM service. Optionally overrides the hello body.
ExtensionCall bridgeCall(TraceLens lens, {Map<String, Object?>? hello}) {
  return (method, args) async {
    final Map<String, Object?> body;
    switch (method) {
      case 'ext.tracelens.hello':
        body =
            hello ??
            {
              'protocol': {'min': 2, 'max': 2},
              'toolVersion': tracelensVersion,
              'sessions': [
                if (lens.session != null)
                  {
                    'session': lens.session,
                    'generation': 0,
                    'enabled': lens.isEnabled,
                  },
              ],
            };
      case 'ext.tracelens.read':
        body = VmBridge.read(
          lens,
          afterSeq: int.parse(args['afterSeq'] ?? '0'),
        );
      case 'ext.tracelens.state':
        body = VmBridge.state(lens);
      default:
        throw StateError('unexpected $method');
    }
    return (jsonDecode(jsonEncode(body)) as Map).cast<String, Object?>();
  };
}

/// A small issue-feed-like workload: a feed trace with an N+1 loop.
///
/// With [plan], a PlanProbe stores a scanning plan for the label query (the
/// EXPLAIN rows are canned; no database is involved).
Future<void> feedWorkload(
  TraceLens lens, {
  int labels = 12,
  bool plan = false,
}) async {
  final rec = SqlRecorder(lens, adapter: 'drift', database: 'main');
  await lens.trace('feed.load', () async {
    await rec.call(
      'SELECT id, title FROM issue WHERE team = ? ORDER BY updated DESC LIMIT 50',
      () async => List.filled(50, 0),
      argCount: 1,
      returnedRows: (r) => r.length,
    );
    for (var i = 0; i < labels; i++) {
      await rec.call(
        'SELECT name FROM label WHERE issue_id = $i',
        () async => [1, 2],
        returnedRows: (r) => r.length,
      );
    }
  });
  if (plan) {
    final probe = PlanProbe(
      lens,
      sqliteVersion: '3.54.0',
      explain: (_, _) async => const [(2, 0, 'SCAN label')],
    )..register('labels.by_issue', 'SELECT name FROM label WHERE issue_id = ?');
    await probe.capture('labels.by_issue', [1]);
  }
}
