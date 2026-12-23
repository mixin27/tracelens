import 'package:dart_import_job/issue_feed.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

void main() {
  test('reference fixture results and expected trace structure', () async {
    final lens = TraceLens.localForTesting(
      config: const LocalConfig(exposeVmService: false),
      productBuild: false,
    );
    final db = IssueDb(
      NativeDatabase.memory().interceptWith(TraceLensDriftInterceptor(lens)),
    );
    await lens.trace('import.issues', () => importIssues(db));
    final r = await runFeed(db, lens);
    await db.close();

    // Fixture values from docs/archive/original-spec.md §9.
    expect(r.firstPage, hasLength(50));
    expect(r.firstPage.last.id, 11754);
    expect(r.firstPage.last.updated, 1175);
    expect(r.allIds, hasLength(2400));
    expect(r.pages, 48);
    expect(r.allIds.toSet(), hasLength(2400));

    final snap = lens.snapshot();
    final spans = {
      for (final e in snap.events.where((e) => e.kind == 'app.span')) e.name: e,
    };
    int callsUnder(String name) => snap.events
        .where((e) => e.kind == dbCallKind && e.parent == spans[name]!.span)
        .length;
    expect(callsUnder('feed.labels.n_plus_one'), 50);
    expect(callsUnder('feed.labels.grouped'), 1);
    expect(callsUnder('feed.all_pages'), 49); // 48 pages + final empty read

    final batch = snap.events.firstWhere((e) => e.kind == dbBatchKind);
    expect(batch.attrs['statements'], 36000);
  });
}
