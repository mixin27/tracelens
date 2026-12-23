import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

void main() {
  late TraceLens lens;
  late SqlRecorder rec;
  setUp(() {
    lens = TraceLens.localForTesting(
      config: const LocalConfig(exposeVmService: false),
      productBuild: false,
    );
    rec = SqlRecorder(lens, adapter: 'test', database: 'main');
  });

  test(
    'call records shape, rows and parent; returns result unchanged',
    () async {
      final result = await lens.trace('feed.load', () async {
        return rec.call(
          'SELECT id FROM issue WHERE team = 2',
          () async => [1, 2, 3],
          argCount: 0,
          returnedRows: (r) => r.length,
        );
      });
      expect(result, [1, 2, 3]);
      final snap = lens.snapshot();
      final call = snap.events.firstWhere((e) => e.kind == dbCallKind);
      final root = snap.events.firstWhere((e) => e.kind == 'app.span');
      expect(call.parent, root.span);
      expect(call.attrs['operation'], 'select');
      expect(call.attrs['returnedRows'], 3);
      expect(call.attrs['shape'], call.group);
      expect(
        snap.dictionaries[sqlShapeDictionary]![call.group],
        'SELECT id FROM issue WHERE team = ?',
      );
    },
  );

  test('same shape with different literals shares a group', () async {
    for (var i = 0; i < 5; i++) {
      await rec.call('SELECT * FROM t WHERE id = $i', () async => null);
    }
    final agg = lens.snapshot().aggregates.single;
    expect(agg.count, 5);
  });

  test('opaque SQL groups by operation and has no shape', () async {
    await rec.call("SELECT 'unterminated", () async => null);
    final e = lens.snapshot().events.single;
    expect(e.group, 'op:select');
    expect(e.attrs['opaque'], 'unterminated-string');
    expect(e.attrs.containsKey('shape'), isFalse);
  });

  test('errors are rethrown with the original object', () async {
    final err = ArgumentError('x');
    await expectLater(
      rec.call<void>('DELETE FROM t', () async => throw err),
      throwsA(same(err)),
    );
    final e = lens.snapshot().events.single;
    expect(e.outcome, Outcome.error);
    expect(e.errorType, 'ArgumentError');
  });

  test('transaction and batch spans', () async {
    final tx = rec.beginTransaction();
    await rec.call(
      'UPDATE t SET a = 1',
      () async => 4,
      parent: tx,
      affectedRows: (n) => n,
    );
    await rec.batch(3, () async {}, parent: tx);
    rec.endTransaction(tx, committed: false);
    final events = lens.snapshot().events;
    final txe = events.last;
    expect(txe.kind, dbTransactionKind);
    expect(txe.attrs['committed'], isFalse);
    expect(txe.outcome, Outcome.ok);
    expect(events.where((e) => e.parent == txe.span), hasLength(2));
    expect(
      events.firstWhere((e) => e.kind == dbBatchKind).attrs['statements'],
      3,
    );
    expect(events.first.attrs['affectedRows'], 4);
  });

  test('disabled lens delegates without recording', () async {
    final off = SqlRecorder(TraceLens.off(), adapter: 'test', database: 'main');
    expect(await off.call('SELECT 1', () async => 7), 7);
    expect(off.beginCall('SELECT 1'), isNull);
  });
}
