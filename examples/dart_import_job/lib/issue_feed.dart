/// Synthetic issue-feed workload (docs/roadmap.md, "Reference workload").
/// No private data: every row is generated from its index.
library;

import 'package:drift/drift.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

/// Database without generated tables; the example uses custom SQL only.
class IssueDb extends GeneratedDatabase {
  IssueDb(super.executor);
  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];
  @override
  int get schemaVersion => 1;
}

/// A mapped feed row.
final class FeedItem {
  const FeedItem(this.id, this.updated, this.title, this.labels);
  final int id;
  final int updated;
  final String title;
  final List<String> labels;
}

/// Results checked against the reference fixture.
final class FeedResult {
  FeedResult(this.firstPage, this.allIds, this.pages);
  final List<FeedItem> firstPage;
  final List<int> allIds;
  final int pages;
}

const _firstPageSql =
    'SELECT id, updated, title FROM issue '
    'WHERE team = 2 AND closed = 0 '
    'ORDER BY updated DESC, id DESC LIMIT 50';

const _nextPageSql =
    'SELECT id, updated, title FROM issue '
    'WHERE team = 2 AND closed = 0 AND (updated, id) < (?, ?) '
    'ORDER BY updated DESC, id DESC LIMIT 50';

const _labelsSql = 'SELECT name FROM issue_label WHERE issue_id = ?';

/// Creates the schema and imports [count] issues plus two labels each.
Future<void> importIssues(IssueDb db, {int count = 12000}) async {
  await db.customStatement(
    'CREATE TABLE issue(id INTEGER PRIMARY KEY, team INTEGER NOT NULL, '
    'closed INTEGER NOT NULL, updated INTEGER NOT NULL, title TEXT NOT NULL)',
  );
  await db.customStatement(
    'CREATE TABLE issue_label(issue_id INTEGER NOT NULL, name TEXT NOT NULL)',
  );
  await db.batch((b) {
    for (var i = 1; i <= count; i++) {
      b.customStatement('INSERT INTO issue VALUES (?, ?, ?, ?, ?)', [
        i,
        i % 4,
        i % 5 == 0 ? 1 : 0,
        i ~/ 10,
        'Item $i',
      ]);
      b.customStatement('INSERT INTO issue_label VALUES (?, ?)', [
        i,
        'l${i % 7}',
      ]);
      b.customStatement('INSERT INTO issue_label VALUES (?, ?)', [
        i,
        'l${i % 3}',
      ]);
    }
  });
}

/// Runs the feed scenarios inside named traces and returns checked results.
///
/// Plans are captured by the app's own [PlanProbe] between scenarios, outside
/// the timed traces.
Future<FeedResult> runFeed(IssueDb db, TraceLens lens) async {
  final probe = PlanProbe(lens, explain: driftExplain(db))
    ..register('feed.first_page', _firstPageSql)
    ..register('feed.next_page', _nextPageSql)
    ..register('feed.labels', _labelsSql);

  // 1. First page without an index: SQLite scans and sorts.
  final firstRows = await lens.trace(
    'feed.first_page',
    () => db.customSelect(_firstPageSql).get(),
  );
  await probe.capture('feed.first_page');

  // 2. N+1: one label query per row on the page.
  final labelsByIssue = await lens.trace('feed.labels.n_plus_one', () async {
    final out = <int, List<String>>{};
    for (final r in firstRows) {
      final id = r.read<int>('id');
      final labels = await db
          .customSelect(_labelsSql, variables: [Variable(id)])
          .get();
      out[id] = [for (final l in labels) l.read<String>('name')];
    }
    return out;
  });
  await probe.capture('feed.labels', [firstRows.first.read<int>('id')]);

  // 3. The fix for N+1: one grouped query.
  final grouped = await lens.trace('feed.labels.grouped', () async {
    final ids = [for (final r in firstRows) r.read<int>('id')];
    final rows = await db
        .customSelect(
          'SELECT issue_id, name FROM issue_label WHERE issue_id IN '
          '(${List.filled(ids.length, '?').join(', ')})',
          variables: [for (final id in ids) Variable(id)],
        )
        .get();
    final out = <int, List<String>>{};
    for (final r in rows) {
      out.putIfAbsent(r.read<int>('issue_id'), () => []).add(r.read('name'));
    }
    return out;
  });
  assert(grouped.length == labelsByIssue.length);

  // 4. Map rows to models (application work, timed separately).
  final firstPage = lens.traceSync(
    'feed.map',
    () => [
      for (final r in firstRows)
        FeedItem(
          r.read<int>('id'),
          r.read<int>('updated'),
          r.read<String>('title'),
          labelsByIssue[r.read<int>('id')] ?? const [],
        ),
    ],
  );

  // 5. Add the index and read every page with keyset pagination.
  await db.customStatement(
    'CREATE INDEX issue_feed ON issue(team, closed, updated DESC, id DESC)',
  );
  final (allIds, pages) = await lens.trace('feed.all_pages', () async {
    final ids = <int>[];
    var page = await db.customSelect(_firstPageSql).get();
    var count = 0;
    while (page.isNotEmpty) {
      count++;
      ids.addAll(page.map((r) => r.read<int>('id')));
      final last = page.last;
      page = await db
          .customSelect(
            _nextPageSql,
            variables: [
              Variable(last.read<int>('updated')),
              Variable(last.read<int>('id')),
            ],
          )
          .get();
    }
    return (ids, count);
  });
  // Negative control: the keyset page uses the new index.
  await probe.capture('feed.next_page', [1175, 11754]);

  return FeedResult(firstPage, allIds, pages);
}
