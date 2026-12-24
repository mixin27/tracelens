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
import 'package:tracelens_sql/tracelens_sql.dart';

import 'feed_bench.dart';
import 'feed_data.dart';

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
  const IssueFeedApp({
    super.key,
    this.openDatabase = _openDatabase,
    this.openPlainDatabase = _openPlainDatabase,
  });

  /// Opens the database; tests can replace it.
  final FeedDb Function() openDatabase;

  /// Opens an uninstrumented copy, used only by "Measure overhead".
  final FeedDb Function() openPlainDatabase;

  static FeedDb _openDatabase() => FeedDb(
    driftDatabase(
      name: 'issue_feed',
    ).interceptWith(TraceLensDriftInterceptor(lens, database: 'main')),
  );

  static FeedDb _openPlainDatabase() =>
      FeedDb(driftDatabase(name: 'issue_feed_plain'));

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'tracelens issue feed',
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      home: FeedPage(
        openDatabase: openDatabase,
        openPlainDatabase: openPlainDatabase,
      ),
    );
  }
}

class FeedPage extends StatefulWidget {
  const FeedPage({
    super.key,
    required this.openDatabase,
    required this.openPlainDatabase,
  });
  final FeedDb Function() openDatabase;
  final FeedDb Function() openPlainDatabase;

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> {
  FeedDb? _db;
  List<String> _titles = const [];
  bool _busy = false;

  FeedDb get db => _db ??= widget.openDatabase();

  String? _benchResult;
  PlanProbe? _probe;

  Future<void> _load() async {
    setState(() => _busy = true);
    await ensureFeedData(db);
    final titles = await lens.trace('feed.load', () async {
      final rows = await db
          .customSelect(firstPageSql, variables: [Variable(2)])
          .get();
      // The N+1 the rules flag (Q02): one label query per row.
      await lens.trace('feed.labels', () async {
        for (final r in rows) {
          await db
              .customSelect(labelsSql, variables: [Variable(r.read<int>('id'))])
              .get();
        }
      });
      return lens.traceSync(
        'feed.map',
        () => [for (final r in rows) r.read<String>('title')],
      );
    });
    // Plans are captured by the app itself, outside the timed trace.
    final probe = _probe ??= PlanProbe(lens, explain: driftExplain(db))
      ..register('feed.first_page', firstPageSql)
      ..register('feed.labels', labelsSql);
    await probe.capture('feed.first_page', [2]);
    await probe.capture('feed.labels', [1]);
    if (!mounted) return;
    setState(() {
      _titles = titles;
      _busy = false;
    });
  }

  Future<void> _measure() async {
    setState(() {
      _busy = true;
      _benchResult = 'Measuring…';
    });
    final plain = widget.openPlainDatabase();
    await ensureFeedData(plain);
    await ensureFeedData(db);
    final result = await measureOverhead(plain, db);
    await plain.close();
    debugPrint(result.toString());
    if (!mounted) return;
    setState(() {
      _benchResult = result.toString();
      _busy = false;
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
          if (_benchResult != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_benchResult!, key: const Key('bench-result')),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: _titles.length,
              itemBuilder: (_, i) => ListTile(title: Text(_titles[i])),
            ),
          ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            key: const Key('measure-overhead'),
            heroTag: 'measure',
            onPressed: _busy || !lens.isEnabled ? null : _measure,
            label: const Text('Measure overhead'),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            key: const Key('load-feed'),
            heroTag: 'load',
            onPressed: _busy ? null : _load,
            label: Text(_busy ? 'Working…' : 'Load feed'),
          ),
        ],
      ),
    );
  }
}
