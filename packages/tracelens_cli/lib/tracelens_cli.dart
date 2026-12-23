/// Command-line tool for tracelens session files.
///
/// Exit codes: 0 valid / ok, 1 regression (reserved for `compare`),
/// 2 invalid input or usage, 3 incompatible or insufficient evidence.
library;

export 'src/cli.dart' show runCli, ExitCodes;
export 'src/format.dart' show formatDuration;
