import 'dart:async';

import 'package:meta/meta.dart';

import 'lens.dart';
import 'outcome.dart';

/// Event kind for one listener's subscription, from listen to cancel or done.
const String streamSubscriptionKind = 'stream.subscription';

/// Event kind for one data event delivered to a listener.
const String streamEmissionKind = 'stream.emission';

/// Event kind for an error event delivered to a listener.
const String streamErrorKind = 'stream.error';

/// A stream that records subscriptions and emissions. Created by
/// [TraceLens.observeStream].
@internal
final class ObservedStream<T> extends Stream<T> {
  /// Creates the wrapper.
  ObservedStream(this._lens, this._name, this._source, this._itemCount);

  final TraceLens _lens;
  final String _name;
  final Stream<T> _source;
  final int? Function(T value)? _itemCount;

  @override
  bool get isBroadcast => _source.isBroadcast;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final token = _lens.begin(
      streamSubscriptionKind,
      name: _name,
      attrs: {'broadcast': _source.isBroadcast},
    );
    final sub = _ObservedSubscription<T>(_lens, _name, token, _itemCount);
    sub
      ..onData(onData)
      ..onError(onError)
      ..onDone(onDone);
    sub._inner = _source.listen(
      sub._handleData,
      onError: sub._handleError,
      onDone: sub._handleDone,
      cancelOnError: cancelOnError,
    );
    sub._cancelOnError = cancelOnError ?? false;
    return sub;
  }
}

final class _ObservedSubscription<T> implements StreamSubscription<T> {
  _ObservedSubscription(this._lens, this._name, this._token, this._itemCount)
    : _startUs = _now();

  final TraceLens _lens;
  final String _name;
  final SpanToken? _token;
  final int? Function(T value)? _itemCount;
  final int _startUs;
  late final StreamSubscription<T> _inner;
  bool _cancelOnError = false;

  void Function(T)? _onData;
  Function? _onError;
  void Function()? _onDone;
  int _emissions = 0;
  int _pauses = 0;
  bool _finished = false;

  static final Stopwatch _clock = Stopwatch()..start();
  static int _now() => _clock.elapsedMicroseconds;

  void _finish(Outcome outcome, {Object? error}) {
    if (_finished) return;
    _finished = true;
    _lens.end(
      _token,
      outcome: outcome,
      error: error,
      attrs: {'emissions': _emissions, 'pauses': _pauses},
    );
  }

  void _handleData(T value) {
    final index = _emissions++;
    int? items;
    if (_itemCount != null) {
      items = _itemCount(value);
    } else if (value is List) {
      items = value.length;
    }
    _lens.instant(
      streamEmissionKind,
      name: _name,
      parent: _token,
      attrs: {
        'index': index,
        'items': ?items,
        'sinceListenUs': _now() - _startUs,
      },
    );
    _onData?.call(value);
  }

  void _handleError(Object error, StackTrace stackTrace) {
    _lens.instant(
      streamErrorKind,
      name: _name,
      parent: _token,
      outcome: Outcome.error,
      error: error,
    );
    if (_cancelOnError) _finish(Outcome.error, error: error);
    final handler = _onError;
    if (handler == null) {
      Zone.current.handleUncaughtError(error, stackTrace);
    } else if (handler is void Function(Object, StackTrace)) {
      handler(error, stackTrace);
    } else if (handler is void Function(Object)) {
      handler(error);
    } else {
      throw ArgumentError.value(
        handler,
        'onError',
        'must take (Object) or (Object, StackTrace)',
      );
    }
  }

  void _handleDone() {
    _finish(Outcome.ok);
    _onDone?.call();
  }

  @override
  void onData(void Function(T data)? handleData) => _onData = handleData;

  @override
  void onError(Function? handleError) => _onError = handleError;

  @override
  void onDone(void Function()? handleDone) => _onDone = handleDone;

  @override
  void pause([Future<void>? resumeSignal]) {
    _pauses++;
    _inner.pause(resumeSignal);
  }

  @override
  void resume() => _inner.resume();

  @override
  bool get isPaused => _inner.isPaused;

  @override
  Future<void> cancel() {
    _finish(Outcome.cancelled);
    return _inner.cancel();
  }

  @override
  Future<E> asFuture<E>([E? futureValue]) {
    // Route completion through our handlers so the subscription is recorded.
    final completer = Completer<E>();
    _onDone = () => completer.complete(futureValue as E);
    _onError = (Object e, StackTrace st) {
      cancel();
      completer.completeError(e, st);
    };
    return completer.future;
  }
}
