/// sqflite adapter for tracelens.
///
/// Wraps `sqflite_common` factories and databases to record statements,
/// transactions, batches and cursors with sanitized SQL shapes. Works with
/// mobile `sqflite` and with `sqflite_common_ffi` on the Dart VM.
library;

export 'src/traced.dart' show TraceLensSqflite;
export 'src/explain.dart' show sqfliteExplain;
