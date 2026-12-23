import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

import 'interceptor_test.dart' show TestDb;

void main() {
  test('watchTraced records subscription, emission and the select', () async {
    final lens = TraceLens.localForTesting(
      config: const LocalConfig(exposeVmService: false),
      productBuild: false,
    );
    final db = TestDb(
      NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
    );
    await db.customStatement('CREATE TABLE t (id INTEGER PRIMARY KEY)');
    await db.customInsert('INSERT INTO t (id) VALUES (1), (2)');
    // Without generated tables nothing triggers a re-run, so this checks the
    // first emission; re-run timing is Drift's own behavior.
    final counts = <int>[];
    final sub = db
        .customSelect('SELECT id FROM t')
        .watchTraced(lens, 'feed.items')
        .listen((rows) => counts.add(rows.length));
    await pumpEventQueue();
    await sub.cancel();
    await db.close();

    expect(counts, [2]);
    final events = lens.snapshot().events;
    final subscription = events.singleWhere(
      (e) => e.kind == streamSubscriptionKind,
    );
    expect(subscription.name, 'feed.items');
    expect(subscription.outcome, Outcome.cancelled);
    final emission = events.singleWhere((e) => e.kind == streamEmissionKind);
    expect(emission.attrs['items'], 2);
    expect(emission.parent, subscription.span);
    expect(
      events.where(
        (e) => e.kind == dbCallKind && e.attrs['operation'] == 'select',
      ),
      isNotEmpty,
    );
  });
}
