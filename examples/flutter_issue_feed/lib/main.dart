// Flutter example: profile a feed screen backed by Drift with tracelens.
//
// Debug and profile builds record a session that the DevTools extension
// (milestone M3) reads over the VM service. Release builds refuse capture,
// which the status banner shows.
import 'package:drift/drift.dart' hide Column, Table;
import 'package:drift/drift.dart' as drift show Table;
import 'package:drift_flutter/drift_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';

/// One lens for the UI isolate, created at the composition root.
final TraceLens lens = TraceLens.local(
  config: const LocalConfig(metadata: {'scenario': 'flutter-issue-feed'}),
);

/// Database without generated tables; the example uses custom SQL only.
class FeedDb extends GeneratedDatabase {
  FeedDb(super.executor);
  @override
  Iterable<TableInfo<drift.Table, dynamic>> get allTables => const [];
  @override
  int get schemaVersion => 1;
}

void main() {
  runApp(const IssueFeedApp());
}

class IssueFeedApp extends StatelessWidget {
  const IssueFeedApp({super.key, this.openDatabase = _openDatabase});

  /// Opens the database; tests can replace it.
  final FeedDb Function() openDatabase;

  static FeedDb _openDatabase() => FeedDb(
    driftDatabase(
      name: 'issue_feed',
    ).interceptWith(TraceLensDriftInterceptor(lens, database: 'main')),
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'tracelens issue feed',
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      home: FeedPage(openDatabase: openDatabase),
    );
  }
}

class FeedPage extends StatefulWidget {
  const FeedPage({super.key, required this.openDatabase});
  final FeedDb Function() openDatabase;

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> {
  FeedDb? _db;
  List<String> _titles = const [];
  bool _busy = false;

  FeedDb get db => _db ??= widget.openDatabase();

  Future<void> _load() async {
    setState(() => _busy = true);
    final titles = await lens.trace('feed.load', () async {
      await _ensureData();
      final rows = await db
          .customSelect(
            'SELECT id, title FROM issue WHERE team = ? AND closed = 0 '
            'ORDER BY updated DESC, id DESC LIMIT 50',
            variables: [Variable(2)],
          )
          .get();
      return lens.traceSync(
        'feed.map',
        () => [for (final r in rows) r.read<String>('title')],
      );
    });
    if (!mounted) return;
    setState(() {
      _titles = titles;
      _busy = false;
    });
  }

  Future<void> _ensureData() async {
    await db.customStatement(
      'CREATE TABLE IF NOT EXISTS issue(id INTEGER PRIMARY KEY, '
      'team INTEGER NOT NULL, closed INTEGER NOT NULL, '
      'updated INTEGER NOT NULL, title TEXT NOT NULL)',
    );
    final count = await db
        .customSelect('SELECT count(*) AS c FROM issue')
        .getSingle();
    if (count.read<int>('c') > 0) return;
    await lens.trace('feed.seed', () async {
      await db.batch((b) {
        for (var i = 1; i <= 12000; i++) {
          b.customStatement('INSERT INTO issue VALUES (?, ?, ?, ?, ?)', [
            i,
            i % 4,
            i % 5 == 0 ? 1 : 0,
            i ~/ 10,
            'Item $i',
          ]);
        }
      });
    });
  }

  @override
  void dispose() {
    _db?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = lens.isEnabled
        ? 'tracelens: recording (${lens.snapshot().events.length} events)'
        : 'tracelens: off (${lens.refusedReason ?? 'disabled'})';
    return Scaffold(
      appBar: AppBar(title: const Text('Issue feed')),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: lens.isEnabled
                ? Colors.green.shade100
                : Colors.grey.shade300,
            child: Text(status, key: const Key('lens-status')),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: _titles.length,
              itemBuilder: (_, i) => ListTile(title: Text(_titles[i])),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('load-feed'),
        onPressed: _busy ? null : _load,
        label: Text(_busy ? 'Loading…' : 'Load feed'),
      ),
    );
  }
}
