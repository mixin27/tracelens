import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:tracelens/session.dart';

import 'format.dart';

/// Process exit codes.
abstract final class ExitCodes {
  /// Valid input / command succeeded.
  static const int ok = 0;

  /// A regression budget was exceeded (reserved for `compare`).
  static const int regression = 1;

  /// Invalid input or usage.
  static const int invalid = 2;

  /// Incompatible version or insufficient evidence.
  static const int inconclusive = 3;
}

/// Largest session file the CLI will read.
const int maxSessionFileBytes = 64 * 1024 * 1024;

const String _version = '0.1.0-dev.1';

ArgParser _parser() {
  final parser = ArgParser()
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show usage.')
    ..addFlag('version', negatable: false, help: 'Print the tool version.');
  parser.addCommand('validate');
  parser.addCommand('report')
    ..addOption(
      'format',
      allowed: ['text', 'json'],
      defaultsTo: 'text',
      help: 'Output format.',
    )
    ..addOption('top', defaultsTo: '15', help: 'Rows to show (text format).');
  return parser;
}

String _usage(ArgParser p) =>
    '''
tracelens $_version: validate and summarize exported tracelens sessions.

Usage:
  tracelens validate <session.tracelens.json>
  tracelens report <session.tracelens.json> [--format text|json] [--top N]

${p.usage}

Exit codes: 0 ok, 2 invalid input, 3 incompatible or incomplete evidence.''';

/// Runs the CLI and returns the exit code. Never touches the network.
Future<int> runCli(
  List<String> arguments, {
  required StringSink out,
  required StringSink err,
}) async {
  final parser = _parser();
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    err.writeln(e.message);
    err.writeln(_usage(parser));
    return ExitCodes.invalid;
  }
  if (args.flag('version')) {
    out.writeln(_version);
    return ExitCodes.ok;
  }
  final cmd = args.command;
  if (args.flag('help') || cmd == null) {
    (cmd == null && !args.flag('help') ? err : out).writeln(_usage(parser));
    return args.flag('help') ? ExitCodes.ok : ExitCodes.invalid;
  }
  if (cmd.rest.length != 1) {
    err.writeln('Expected exactly one session file.');
    return ExitCodes.invalid;
  }

  final loaded = await _load(cmd.rest.single, err);
  if (loaded.code != null) return loaded.code!;
  final snapshot = loaded.snapshot!;

  switch (cmd.name) {
    case 'validate':
      final c = snapshot.completeness;
      out.writeln(
        'valid: schema $sessionSchemaVersion, ${snapshot.events.length} events, '
        '${snapshot.aggregates.length} groups, '
        'complete: ${c.isComplete ? 'yes' : 'no'}',
      );
      return ExitCodes.ok;
    case 'report':
      final summary = SessionSummary.of(snapshot);
      if (cmd.option('format') == 'json') {
        out.writeln(
          const JsonEncoder.withIndent('  ').convert(summary.toJson()),
        );
      } else {
        final top = int.tryParse(cmd.option('top') ?? '') ?? 15;
        _writeText(summary, out, top: top);
      }
      return ExitCodes.ok;
  }
  return ExitCodes.invalid;
}

final class _Loaded {
  _Loaded.ok(this.snapshot) : code = null;
  _Loaded.fail(this.code) : snapshot = null;
  final SessionSnapshot? snapshot;
  final int? code;
}

Future<_Loaded> _load(String path, StringSink err) async {
  final file = File(path);
  if (!file.existsSync()) {
    err.writeln('File not found: $path');
    return _Loaded.fail(ExitCodes.invalid);
  }
  if (file.lengthSync() > maxSessionFileBytes) {
    err.writeln(
      'File is larger than ${maxSessionFileBytes ~/ (1024 * 1024)} MiB.',
    );
    return _Loaded.fail(ExitCodes.invalid);
  }
  final Object? json;
  try {
    json = jsonDecode(await file.readAsString());
  } on FormatException catch (e) {
    err.writeln('Not valid JSON: ${e.message}');
    return _Loaded.fail(ExitCodes.invalid);
  }
  try {
    return _Loaded.ok(SessionSnapshot.fromJson(json));
  } on SessionFormatException catch (e) {
    err.writeln(
      e.unsupportedVersion ? 'Incompatible session:' : 'Invalid session:',
    );
    for (final p in e.problems.take(50)) {
      err.writeln('  $p');
    }
    if (e.problems.length > 50) {
      err.writeln('  ... and ${e.problems.length - 50} more');
    }
    return _Loaded.fail(
      e.unsupportedVersion ? ExitCodes.inconclusive : ExitCodes.invalid,
    );
  }
}

void _writeText(SessionSummary summary, StringSink out, {required int top}) {
  final s = summary.snapshot;
  final c = s.completeness;
  out.writeln(
    'tracelens report · session ${s.session} · tool ${s.toolVersion}',
  );
  if (s.metadata.isNotEmpty) {
    out.writeln(
      'Metadata: ${s.metadata.entries.map((e) => '${e.key}=${e.value}').join(', ')}',
    );
  }
  if (c.isComplete) {
    out.writeln('Data: complete');
  } else {
    final parts = [
      if (c.droppedEvents > 0)
        '${c.droppedEvents} events evicted (totals still include them)',
      if (c.activeOverflow > 0) '${c.activeOverflow} operations not recorded',
      if (c.groupOverflow > 0) '${c.groupOverflow} folded into overflow group',
      if (c.dictionaryOverflow > 0) '${c.dictionaryOverflow} shapes not stored',
    ];
    out.writeln('Data: INCOMPLETE: ${parts.join('; ')}');
  }
  final counts = summary.countByKind.entries
      .map((e) => '${e.key} ${e.value}')
      .join(', ');
  out.writeln('Operations: ${counts.isEmpty ? 'none' : counts}');
  if (summary.rows.isEmpty) return;
  out.writeln();
  out.writeln(
    'Top ${top.clamp(1, summary.rows.length)} by total time '
    '(sum of durations; overlapping calls can exceed wall time)',
  );
  final header = [
    'total'.padLeft(9),
    'count'.padLeft(6),
    'mean'.padLeft(9),
    'p95'.padLeft(9),
    'max'.padLeft(9),
    'err'.padLeft(4),
    '  ${'kind'.padRight(15)}',
    'shape / name',
  ].join(' ');
  out.writeln(header);
  for (final r in summary.rows.take(top.clamp(1, summary.rows.length))) {
    final label = r.label.length > 90
        ? '${r.label.substring(0, 89)}…'
        : r.label;
    out.writeln(
      [
        formatDuration(r.totalUs).padLeft(9),
        '${r.count}'.padLeft(6),
        formatDuration(r.meanUs).padLeft(9),
        formatBucket(r.p95).padLeft(9),
        formatDuration(r.maxUs).padLeft(9),
        '${r.errors}'.padLeft(4),
        '  ${r.kind.padRight(15)}',
        label,
      ].join(' '),
    );
  }
  out.writeln();
  out.writeln('p95 is a histogram bucket bound, not an exact value.');
}
