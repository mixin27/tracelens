// Standalone Dart example: profile an import job and a feed with tracelens.
//
//   dart run bin/dart_import_job.dart [output.tracelens.json]
//   dart run tracelens_cli report build/issue_feed.tracelens.json
//
// With --serve, the job keeps running and refreshes the feed every few
// seconds so the DevTools extension can follow it live:
//
//   dart run --observe bin/dart_import_job.dart --serve
//
// No Flutter required. Uses an in-memory SQLite database and synthetic data.
import 'dart:convert';
import 'dart:io';

import 'package:dart_import_job/issue_feed.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';

Future<void> main(List<String> arguments) async {
  final serve = arguments.contains('--serve');
  final args = [
    for (final a in arguments)
      if (a != '--serve') a,
  ];
  final lens = TraceLens.local(
    config: const LocalConfig(
      metadata: {'scenario': 'issue-feed', 'fixture': 'v1'},
    ),
  );
  if (!lens.isEnabled) {
    stderr.writeln(lens.refusedReason);
    exitCode = 3;
    return;
  }

  final db = IssueDb(
    NativeDatabase.memory().interceptWith(
      TraceLensDriftInterceptor(lens, database: 'main'),
    ),
  );
  await lens.trace('import.issues', () => importIssues(db));
  final result = await runFeed(db, lens);

  // The reference fixture: 2,400 open team-2 issues across 48 pages; the
  // 50th row of the first page is id 11754, updated 1175.
  final p50 = result.firstPage.last;
  stdout.writeln(
    'first page: ${result.firstPage.length} rows, last id ${p50.id} '
    '(updated ${p50.updated}); all pages: ${result.allIds.length} rows in '
    '${result.pages} pages',
  );

  final out = File(
    args.isNotEmpty ? args.first : 'build/issue_feed.tracelens.json',
  );
  out.parent.createSync(recursive: true);
  out.writeAsStringSync(jsonEncode(lens.snapshot().toJson()));
  stdout.writeln('session written to ${out.path}');

  if (serve) {
    stdout.writeln('serving: refreshing the feed every 3 s (Ctrl+C to stop)');
    while (true) {
      await Future<void>.delayed(const Duration(seconds: 3));
      // runFeed measures before and after creating the index.
      await db.customStatement('DROP INDEX IF EXISTS issue_feed');
      await runFeed(db, lens);
    }
  }
  await db.close();
  lens.dispose();
}
