import 'dart:convert';

import 'package:test/test.dart';
import 'package:tracelens/src/vm_bridge.dart';
import 'package:tracelens/tracelens.dart';

void main() {
  test('read pages by afterSeq with hard limits and gap detection', () {
    final lens = TraceLens.localForTesting(
      config: const LocalConfig(maxEvents: 300),
      productBuild: false,
    );
    addTearDown(lens.dispose);
    for (var i = 0; i < 500; i++) {
      lens.end(lens.begin('db.call'));
    }
    // Events 1..200 were evicted; reader starting at 0 sees a gap.
    final first = VmBridge.read(lens, afterSeq: 0, limit: 1000);
    expect((first['events'] as List).length, maxPageEvents);
    expect(first['more'], isTrue);
    expect(first['gap'], isTrue);
    expect(first['nextSeq'], 400);

    final second = VmBridge.read(lens, afterSeq: 400);
    expect((second['events'] as List).length, 100);
    expect(second['more'], isFalse);
    expect(second['gap'], isFalse);

    final empty = VmBridge.read(lens, afterSeq: 500);
    expect(empty['events'], isEmpty);
    expect(empty['nextSeq'], 500);
  });

  test('hello lists attached sessions; attach is idempotent', () {
    final a = TraceLens.localForTesting(productBuild: false);
    final b = TraceLens.localForTesting(productBuild: false);
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    VmBridge.attach(a);
    final sessions = (VmBridge.hello()['sessions'] as List)
        .map((s) => (s as Map)['session'])
        .toList();
    expect(sessions, containsAll([a.session, b.session]));
    expect(VmBridge.lenses.where((l) => l == a), hasLength(1));
    a.dispose();
    expect(VmBridge.lenses, isNot(contains(a)));
  });

  test('summary includes rows and dictionaries', () {
    final lens = TraceLens.localForTesting(productBuild: false);
    addTearDown(lens.dispose);
    final id = lens.intern('sql.shape', 'SELECT ?', prefix: 'q');
    lens.end(lens.begin('db.call', group: id));
    final s = VmBridge.summary(lens);
    expect((s['rows'] as List).single, containsPair('label', 'SELECT ?'));
    expect(s['dictionaries'], {
      'sql.shape': {'q1': 'SELECT ?'},
    });
  });

  test('state plus paged reads rebuild the same snapshot as an export', () {
    final lens = TraceLens.localForTesting(productBuild: false);
    addTearDown(lens.dispose);
    for (var i = 0; i < 450; i++) {
      final id = lens.intern('sql.shape', 'SELECT ${i % 3}', prefix: 'q');
      lens.end(lens.begin('db.call', group: id, attrs: {'returnedRows': i}));
    }
    final state = VmBridge.state(lens);
    expect(state['events'], isEmpty);
    expect(state['lastSeq'], 450);
    final doc = Map<String, Object?>.of(state)
      ..remove('generation')
      ..remove('firstSeq')
      ..remove('lastSeq');
    final events = <Object?>[];
    var after = 0;
    while (true) {
      final page = VmBridge.read(lens, afterSeq: after);
      events.addAll(page['events'] as List);
      after = page['nextSeq'] as int;
      if (page['more'] != true) break;
    }
    doc['events'] = events;
    final rebuilt = SessionSnapshot.fromJson(jsonDecode(jsonEncode(doc)));
    expect(jsonEncode(rebuilt.toJson()), jsonEncode(lens.snapshot().toJson()));
  });
}
