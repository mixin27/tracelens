/// Core of tracelens: traces, spans, bounded capture, session export and the
/// read-only VM service bridge used by the DevTools extension.
///
/// ```dart
/// final lens = TraceLens.local();
/// final items = await lens.trace('feed.load', () async {
///   final rows = await repository.fetchPage();
///   return lens.traceSync('feed.map', () => rows.map(toItem).toList());
/// });
/// ```
library;

export 'session.dart';
export 'src/build_mode.dart' show kProductBuild;
export 'src/labels.dart' show isSafeLabel, invalidLabel;
export 'src/lens.dart'
    show
        TraceLens,
        LocalConfig,
        SpanToken,
        TraceContext,
        tracelensVersion,
        appSpanKind,
        overflowGroup,
        maxKeyedTextLength,
        errorTypeName;
export 'src/stream_observer.dart'
    show streamSubscriptionKind, streamEmissionKind, streamErrorKind;
