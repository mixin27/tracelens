import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';

TraceLens _lens([LocalConfig config = const LocalConfig()]) =>
    TraceLens.localForTesting(
      config: LocalConfig(
        maxEvents: config.maxEvents,
        maxBytes: config.maxBytes,
        maxGroups: config.maxGroups,
        maxActiveSpans: config.maxActiveSpans,
        maxDictionaryEntries: config.maxDictionaryEntries,
        exposeVmService: false,
      ),
      productBuild: false,
    );

void main() {
  group('build mode guard', () {
    test('product build refuses capture whatever the config says', () async {
      final lens = TraceLens.localForTesting(productBuild: true);
      expect(lens.isEnabled, isFalse);
      expect(lens.refusedReason, contains('release'));
      final r = await lens.trace('feed.load', () async => 42);
      expect(r, 42);
      expect(lens.begin('db.call'), isNull);
      expect(lens.snapshot().events, isEmpty);
      expect(lens.snapshot().mode, 'off');
    });

    test('off lens delegates directly', () {
      final lens = TraceLens.off();
      expect(lens.traceSync('x', () => 'v'), 'v');
      expect(lens.intern('sql.shape', 'SELECT ?'), isNull);
    });

    test('tests run in a non-product build', () {
      expect(kProductBuild, isFalse);
    });
  });

  group('spans and context', () {
    test('nested async spans keep parentage through awaits', () async {
      final lens = _lens();
      await lens.trace('feed.load', () async {
        await Future<void>.delayed(const Duration(milliseconds: 1));
        final t = lens.begin('db.call', group: 'q1');
        await Future<void>.delayed(Duration.zero);
        lens.end(t);
        lens.traceSync('feed.map', () => 1);
      });
      final events = lens.snapshot().events;
      expect(events.map((e) => e.kind), ['db.call', 'app.span', 'app.span']);
      final root = events.last;
      expect(root.name, 'feed.load');
      expect(root.parent, isNull);
      expect(root.trace, isNotNull);
      for (final child in events.take(2)) {
        expect(child.parent, root.span);
        expect(child.trace, root.trace);
      }
    });

    test('concurrent traces do not mix', () async {
      final lens = _lens();
      Future<void> op(String name, int delayMs) => lens.trace(name, () async {
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        lens.end(lens.begin('db.call', name: name));
      });
      await Future.wait([op('a.load', 5), op('b.load', 1)]);
      final events = lens.snapshot().events;
      final roots = {
        for (final e in events.where((e) => e.kind == 'app.span')) e.name: e,
      };
      for (final call in events.where((e) => e.kind == 'db.call')) {
        expect(call.parent, roots[call.name]!.span);
      }
    });

    test('calls outside a trace are unlinked', () {
      final lens = _lens();
      lens.end(lens.begin('db.call'));
      final e = lens.snapshot().events.single;
      expect(e.trace, isNull);
      expect(e.parent, isNull);
    });

    test('errors are recorded by type and rethrown unchanged', () async {
      final lens = _lens();
      final error = StateError('secret-canary-value');
      StackTrace? original;
      Object? caught;
      StackTrace? caughtStack;
      try {
        await lens.trace('failing.op', () async {
          try {
            throw error;
          } catch (_, st) {
            original = st;
            rethrow;
          }
        });
      } catch (e, st) {
        caught = e;
        caughtStack = st;
      }
      expect(identical(caught, error), isTrue);
      expect(caughtStack.toString(), original.toString());
      final e = lens.snapshot().events.single;
      expect(e.outcome, Outcome.error);
      expect(e.errorType, 'StateError');
      expect(jsonEncode(lens.snapshot().toJson()), isNot(contains('canary')));
    });

    test('sync errors propagate from traceSync', () {
      final lens = _lens();
      expect(
        () => lens.traceSync<int>('x', () => throw const FormatException()),
        throwsFormatException,
      );
      expect(lens.snapshot().events.single.outcome, Outcome.error);
    });
  });

  group('privacy guards', () {
    test('unsafe labels and attribute values are replaced or dropped', () {
      final lens = _lens();
      final t = lens.begin(
        'db.call',
        name: 'user alice@example.com',
        attrs: {
          'ok': 'main',
          'n': 3,
          'obj': Object(),
          'list': [1, 2],
          'nan': double.nan,
          'bad key!': 'x',
        },
      );
      lens.end(t);
      final e = lens.snapshot().events.single;
      expect(e.name, invalidLabel);
      expect(e.attrs, {'ok': 'main', 'n': 3});
      expect(lens.completeness.invalidLabels, 2);
    });

    test('path-like labels are rejected', () {
      expect(isSafeLabel('/data/user/0/app.db'), isFalse);
      expect(isSafeLabel('C:\\\\db'), isFalse);
      expect(isSafeLabel('feed.load'), isTrue);
      expect(isSafeLabel('main'), isTrue);
    });

    test('long string attributes are truncated and counted', () {
      final lens = _lens();
      lens.end(lens.begin('db.call', attrs: {'s': 'x' * 1000}));
      expect((lens.snapshot().events.single.attrs['s'] as String).length, 256);
      expect(lens.completeness.truncatedFields, 1);
    });
  });

  group('bounds', () {
    test('ring buffer evicts oldest, aggregates stay exact', () {
      final lens = _lens(const LocalConfig(maxEvents: 10));
      for (var i = 0; i < 25; i++) {
        lens.end(lens.begin('db.call', group: 'q1'));
      }
      final snap = lens.snapshot();
      expect(snap.events.length, 10);
      expect(snap.events.first.seq, 16);
      expect(snap.completeness.droppedEvents, 15);
      expect(snap.completeness.isComplete, isFalse);
      expect(snap.aggregates.single.count, 25);
    });

    test('byte limit evicts too', () {
      final lens = _lens(const LocalConfig(maxBytes: 2000));
      for (var i = 0; i < 100; i++) {
        lens.end(lens.begin('db.call', attrs: {'s': 'x' * 200}));
      }
      expect(lens.snapshot().events.length, lessThan(100));
      expect(lens.completeness.droppedEvents, greaterThan(0));
    });

    test('active span limit refuses extra spans and counts them', () {
      final lens = _lens(const LocalConfig(maxActiveSpans: 2));
      final a = lens.begin('db.call');
      final b = lens.begin('db.call');
      expect(lens.begin('db.call'), isNull);
      lens.end(a);
      lens.end(b);
      expect(lens.completeness.activeOverflow, 1);
      expect(lens.begin('db.call'), isNotNull);
    });

    test('group limit folds into overflow group', () {
      final lens = _lens(const LocalConfig(maxGroups: 2));
      for (final g in ['a', 'b', 'c', 'd']) {
        lens.end(lens.begin('db.call', group: g));
      }
      final groups = lens.snapshot().aggregates.map((a) => a.group).toSet();
      expect(groups, {'a', 'b', overflowGroup});
      expect(lens.completeness.groupOverflow, 2);
    });

    test('dictionary interns, dedupes and caps', () {
      final lens = _lens(const LocalConfig(maxDictionaryEntries: 2));
      expect(lens.intern('sql.shape', 'A', prefix: 'q'), 'q1');
      expect(lens.intern('sql.shape', 'A', prefix: 'q'), 'q1');
      expect(lens.intern('sql.shape', 'B', prefix: 'q'), 'q2');
      expect(lens.intern('sql.shape', 'C', prefix: 'q'), isNull);
      expect(lens.completeness.dictionaryOverflow, 1);
    });
  });

  group('lifecycle', () {
    test('late completion after clear is discarded', () {
      final lens = _lens();
      final t = lens.begin('db.call');
      lens.clear();
      lens.end(t);
      expect(lens.snapshot().events, isEmpty);
    });

    test('stop keeps data and ignores new work; calls are idempotent', () {
      final lens = _lens();
      lens.end(lens.begin('db.call'));
      lens.stop();
      lens.stop();
      expect(lens.begin('db.call'), isNull);
      expect(lens.snapshot().events, hasLength(1));
      lens.dispose();
      lens.dispose();
    });

    test('ending a token twice records once', () {
      final lens = _lens();
      final t = lens.begin('db.call');
      lens.end(t);
      lens.end(t);
      expect(lens.snapshot().events, hasLength(1));
    });
  });

  group('session export', () {
    test('round-trips through JSON and validation', () async {
      final lens = _lens();
      final id = lens.intern('sql.shape', 'SELECT ? FROM t', prefix: 'q');
      await lens.trace('feed.load', () async {
        lens.end(lens.begin('db.call', group: id, attrs: {'rows': 50}));
      });
      final json = jsonDecode(jsonEncode(lens.snapshot().toJson()));
      final back = SessionSnapshot.fromJson(json);
      expect(back.events, hasLength(2));
      expect(back.dictionaries['sql.shape'], {'q1': 'SELECT ? FROM t'});
      expect(back.aggregates.map((a) => a.kind).toSet(), {
        'db.call',
        'app.span',
      });
      final summary = SessionSummary.of(back);
      expect(summary.countByKind, {'db.call': 1, 'app.span': 1});
      expect(
        summary.rows.firstWhere((r) => r.kind == 'db.call').label,
        'SELECT ? FROM t',
      );
    });

    test('rejects malformed and unsupported input', () {
      expect(
        () => SessionSnapshot.fromJson([]),
        throwsA(isA<SessionFormatException>()),
      );
      expect(
        () => SessionSnapshot.fromJson({'schema': 99}),
        throwsA(
          isA<SessionFormatException>().having(
            (e) => e.unsupportedVersion,
            'unsupportedVersion',
            isTrue,
          ),
        ),
      );
      final good = _lens().snapshot().toJson();
      final bad = Map<String, Object?>.of(good)
        ..['events'] = [
          {'seq': 1, 'span': 's1', 'kind': 'db.call', 'offsetUs': -1},
        ];
      expect(
        () => SessionSnapshot.fromJson(bad),
        throwsA(isA<SessionFormatException>()),
      );
    });
  });

  group('aggregate quantiles', () {
    test('report bucket intervals, not exact values', () {
      final a = Aggregate('db.call', 'q1');
      for (final us in [50, 60, 70, 3000]) {
        a.add(us, error: false);
      }
      expect(a.quantileBucket(0.5), (0, 100));
      expect(a.quantileBucket(0.95), (2500, 5000));
      a.add(5000000, error: true);
      expect(a.quantileBucket(1), (1000000, null));
      expect(a.errors, 1);
    });
  });

  test('annotate stores keyed data that is never used as a label', () {
    final lens = TraceLens.localForTesting(
      config: const LocalConfig(maxDictionaryEntries: 2),
      productBuild: false,
    );
    addTearDown(lens.dispose);
    final id = lens.intern('sql.shape', 'SELECT ?', prefix: 'q')!;
    // A plan stored before any label must not become the label.
    expect(lens.annotate('#sql.plan', id, '{"v":1}'), isTrue);
    expect(lens.annotate('#sql.plan', id, '{"v":2}'), isTrue); // replaces
    lens.end(lens.begin('db.call', group: id));
    final snap = lens.snapshot();
    expect(snap.dictionaries['#sql.plan'], {id: '{"v":2}'});
    expect(SessionSummary.of(snap).rows.single.label, 'SELECT ?');
    expect(lens.annotate('#sql.plan', 'q9', 'x'), isTrue);
    expect(lens.annotate('#sql.plan', 'q10', 'x'), isFalse); // full
    expect(lens.annotate('#sql.plan', '/bad', 'x'), isFalse);
    expect(lens.annotate('#sql.plan', 'q1', 'x' * 5000), isFalse);
    expect(() => lens.annotate('sql.plan', 'q1', 'x'), throwsArgumentError);
    final c = lens.completeness;
    expect(c.dictionaryOverflow, 1);
    expect(c.invalidLabels, 1);
    expect(c.truncatedFields, 1);
    expect(TraceLens.off().annotate('#x', 'k', 'v'), isFalse);
  });
}
