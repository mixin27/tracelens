// Micro-profile of the per-call capture path (not a benchmark gate).
import 'dart:async';

import 'package:tracelens/tracelens.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

Future<void> main() async {
  // ignore: invalid_use_of_visible_for_testing_member
  final lens = TraceLens.localForTesting(
    config: const LocalConfig(exposeVmService: false),
    productBuild: false,
  );
  final rec = SqlRecorder(lens, adapter: 'drift', database: 'main');
  final san = SqlSanitizer();
  const sql = 'SELECT title FROM issue WHERE id = ?';
  const n = 200000;

  double time(String label, void Function() f) {
    for (var i = 0; i < 20000; i++) {
      f();
    }
    final sw = Stopwatch()..start();
    for (var i = 0; i < n; i++) {
      f();
    }
    final us = sw.elapsedMicroseconds / n;
    print('${label.padRight(28)} ${us.toStringAsFixed(3)} µs');
    return us;
  }

  time('sanitize', () => san.sanitize(sql));
  time(
    'intern',
    () => lens.intern(
      sqlShapeDictionary,
      'SELECT title FROM issue WHERE id = ?',
      prefix: 'q',
    ),
  );
  time(
    'begin+end (no attrs)',
    () => lens.end(lens.begin('db.call', group: 'q1')),
  );
  time(
    'beginCall+endCall',
    () => rec.endCall(rec.beginCall(sql, argCount: 1), returnedRows: 1),
  );
  final attrs = {
    'adapter': 'drift',
    'database': 'main',
    'operation': 'select',
    'shape': 'q1',
    'normalizer': 1,
    'argCount': 1,
  };
  time(
    'begin(attrs)+end',
    () => lens.end(lens.begin('db.call', group: 'q1', attrs: attrs)),
  );
  time(
    'begin(attrs)+end(attrs)',
    () => lens.end(
      lens.begin('db.call', group: 'q1', attrs: attrs),
      attrs: {'returnedRows': 1},
    ),
  );
  time('beginCall only', () => rec.beginCall(sql, argCount: 1));
  time('runZoned', () => runZoned(() => 1, zoneValues: {#k: 1}));
  Future<int> op() async => 1;
  final sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    await op();
  }
  print(
    '${'await plain op'.padRight(28)} ${(sw.elapsedMicroseconds / n).toStringAsFixed(3)} µs',
  );
  sw
    ..reset()
    ..start();
  for (var i = 0; i < n; i++) {
    await rec.call(sql, op, argCount: 1);
  }
  print(
    '${'await rec.call'.padRight(28)} ${(sw.elapsedMicroseconds / n).toStringAsFixed(3)} µs',
  );
}
