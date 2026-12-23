/// Session data model, validation and summaries.
///
/// This library has no dependency on `dart:io`, `dart:developer` or Flutter,
/// so the CLI and the DevTools extension (web) can both use it.
library;

export 'src/aggregate.dart' show Aggregate, histogramBoundsUs;
export 'src/format.dart' show formatDuration, formatBucket;
export 'src/event.dart' show TraceEvent, AttrValue;
export 'src/outcome.dart' show Outcome;
export 'src/session.dart'
    show
        SessionSnapshot,
        SessionFormatException,
        Completeness,
        sessionSchemaVersion,
        maxImportedEvents;
export 'src/summary.dart' show SessionSummary, SummaryRow;
