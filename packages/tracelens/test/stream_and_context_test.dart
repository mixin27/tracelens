import 'dart:async';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';

TraceLens _lens() => TraceLens.localForTesting(
  config: const LocalConfig(exposeVmService: false),
  productBuild: false,
);

void main() {
  group('observeStream', () {
    test(
      'records subscription, emissions with item counts, and done',
      () async {
        final lens = _lens();
        final values = await lens.trace('feed.watch', () {
          return lens
              .observeStream(
                'feed.items',
                Stream.fromIterable([
                  [1, 2],
                  [1, 2, 3],
                ]),
              )
              .toList();
        });
        expect(values, [
          [1, 2],
          [1, 2, 3],
        ]);
        final events = lens.snapshot().events;
        final sub = events.firstWhere((e) => e.kind == streamSubscriptionKind);
        final root = events.firstWhere((e) => e.kind == 'app.span');
        expect(sub.parent, root.span);
        expect(sub.outcome, Outcome.ok);
        expect(sub.attrs['emissions'], 2);
        final emissions = events.where((e) => e.kind == streamEmissionKind);
        expect(emissions.map((e) => e.attrs['items']), [2, 3]);
        expect(emissions.map((e) => e.attrs['index']), [0, 1]);
        expect(emissions.every((e) => e.parent == sub.span), isTrue);
      },
    );

    test('cancel is recorded as cancelled; pauses are counted', () async {
      final lens = _lens();
      final controller = StreamController<int>();
      final sub = lens.observeStream('ticks', controller.stream).listen((_) {});
      controller.add(1);
      await Future<void>.delayed(Duration.zero);
      sub.pause();
      sub.resume();
      await sub.cancel();
      final e = lens.snapshot().events.firstWhere(
        (e) => e.kind == streamSubscriptionKind,
      );
      expect(e.outcome, Outcome.cancelled);
      expect(e.attrs['pauses'], 1);
      expect(e.attrs['emissions'], 1);
      await controller.close();
    });

    test(
      'broadcast: one subscription span per listener, no hidden listener',
      () async {
        final lens = _lens();
        var listens = 0;
        final controller = StreamController<int>.broadcast(
          onListen: () => listens++,
        );
        final observed = lens.observeStream('shared', controller.stream);
        expect(observed.isBroadcast, isTrue);
        expect(listens, 0); // wrapping alone does not subscribe
        final a = observed.listen((_) {});
        final b = observed.listen((_) {});
        controller.add(1);
        await Future<void>.delayed(Duration.zero);
        await a.cancel();
        await b.cancel();
        final subs = lens
            .snapshot()
            .events
            .where((e) => e.kind == streamSubscriptionKind)
            .toList();
        expect(subs, hasLength(2));
        expect(subs.every((e) => e.attrs['emissions'] == 1), isTrue);
        await controller.close();
      },
    );

    test('errors are recorded by type and delivered unchanged', () async {
      final lens = _lens();
      final error = StateError('secret');
      final got = <Object>[];
      final done = Completer<void>();
      lens
          .observeStream('failing', Stream<int>.error(error))
          .listen(
            (_) {},
            onError: (Object e) => got.add(e),
            onDone: done.complete,
          );
      await done.future;
      expect(got.single, same(error));
      final err = lens.snapshot().events.firstWhere(
        (e) => e.kind == streamErrorKind,
      );
      expect(err.errorType, 'StateError');
    });

    test('handlers replaced after listen still receive events', () async {
      final lens = _lens();
      final controller = StreamController<int>();
      final got = <int>[];
      final sub = lens.observeStream('s', controller.stream).listen(null);
      sub.onData(got.add);
      controller.add(7);
      await Future<void>.delayed(Duration.zero);
      expect(got, [7]);
      expect(
        lens.snapshot().events.where((e) => e.kind == streamEmissionKind),
        hasLength(1),
      );
      await sub.cancel();
      await controller.close();
    });

    test('asFuture completes and records done', () async {
      final lens = _lens();
      await lens
          .observeStream('s', Stream.fromIterable([1, 2]))
          .listen(null)
          .asFuture<void>();
      final e = lens.snapshot().events.firstWhere(
        (e) => e.kind == streamSubscriptionKind,
      );
      expect(e.outcome, Outcome.ok);
      expect(e.attrs['emissions'], 2);
    });

    test('disabled lens returns the source stream itself', () {
      final source = Stream<int>.empty();
      expect(
        identical(TraceLens.off().observeStream('x', source), source),
        isTrue,
      );
    });
  });

  group('context tokens', () {
    test('export, serialize and continue a trace in another lens', () async {
      final a = _lens();
      final b = _lens();
      TraceContext? ctx;
      await a.trace('job.enqueue', () async {
        ctx = a.exportContext();
      });
      final message = ctx!.toJson();
      final parsed = TraceContext.tryParse(message);
      await b.runWithContext(parsed, () async {
        await b.trace('job.process', () async {});
      });
      final child = b.snapshot().events.single;
      final root = a.snapshot().events.single;
      expect(child.parent, '${a.session}:${root.span}');
      expect(child.trace, '${a.session}:${root.trace}');
    });

    test('works across a real isolate boundary', () async {
      final a = _lens();
      late Map<String, String> msg;
      await a.trace('isolate.send', () async {
        msg = a.exportContext()!.toJson();
      });
      final result = await Isolate.run(() async {
        final worker = TraceLens.localForTesting(
          config: const LocalConfig(isolate: 'worker', exposeVmService: false),
          productBuild: false,
        );
        await worker.runWithContext(TraceContext.tryParse(msg), () async {
          worker.end(worker.begin('db.call'));
        });
        final e = worker.snapshot().events.single;
        return [e.parent, e.trace];
      });
      final root = a.snapshot().events.single;
      expect(result, [
        '${a.session}:${root.span}',
        '${a.session}:${root.trace}',
      ]);
    });

    test('untrusted context messages are rejected', () {
      expect(TraceContext.tryParse(null), isNull);
      expect(TraceContext.tryParse({'session': 's', 'trace': 't'}), isNull);
      expect(
        TraceContext.tryParse({
          'session': '/data/x',
          'trace': 't1',
          'span': 's1',
        }),
        isNull,
      );
    });

    test(
      'no context outside a span; null context runs body unchanged',
      () async {
        final lens = _lens();
        expect(lens.exportContext(), isNull);
        expect(await lens.runWithContext(null, () async => 3), 3);
        expect(lens.runWithContextSync(null, () => 4), 4);
      },
    );
  });

  test('instant events have zero duration and a parent', () async {
    final lens = _lens();
    await lens.trace('x', () async => lens.instant('marker', name: 'ready'));
    final m = lens.snapshot().events.firstWhere((e) => e.kind == 'marker');
    expect(m.elapsedUs, lessThan(1000));
    expect(m.parent, isNotNull);
  });
}
