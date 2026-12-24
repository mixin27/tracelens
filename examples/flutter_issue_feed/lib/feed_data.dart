// Schema, synthetic data and queries of the issue feed.
import 'package:drift/drift.dart';

const firstPageSql =
    'SELECT id, updated, title FROM issue WHERE team = ? AND closed = 0 '
    'ORDER BY updated DESC, id DESC LIMIT 50';
const nextPageSql =
    'SELECT id, updated, title FROM issue WHERE team = ? AND closed = 0 '
    'AND (updated, id) < (?, ?) ORDER BY updated DESC, id DESC LIMIT 50';
const labelsSql = 'SELECT name FROM issue_label WHERE issue_id = ?';

/// Creates the schema and imports 12,000 synthetic issues with two labels
/// each, unless already present.
Future<void> ensureFeedData(GeneratedDatabase db) async {
  await db.customStatement(
    'CREATE TABLE IF NOT EXISTS issue(id INTEGER PRIMARY KEY, '
    'team INTEGER NOT NULL, closed INTEGER NOT NULL, '
    'updated INTEGER NOT NULL, title TEXT NOT NULL)',
  );
  await db.customStatement(
    'CREATE TABLE IF NOT EXISTS issue_label('
    'issue_id INTEGER NOT NULL, name TEXT NOT NULL)',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS issue_feed '
    'ON issue(team, closed, updated DESC, id DESC)',
  );
  final count = await db
      .customSelect('SELECT count(*) AS c FROM issue')
      .getSingle();
  if (count.read<int>('c') > 0) return;
  await db.batch((b) {
    for (var i = 1; i <= 12000; i++) {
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
