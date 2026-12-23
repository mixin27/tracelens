// M0 probe: is sqflite_common's built-in SqfliteDatabaseFactoryLogger enough
// for tracelens, or do we need our own decorators?
// Questions:
//  1. Which operations produce events (CRUD, raw, txn, batch, cursor)?
//  2. Is timing (Stopwatch) per event available, and does it include the txn id?
//  3. Do zone values from the caller reach the log callback (trace context)?
//  4. Are errors and rollback preserved?
// Synthetic data only.
import 'dart:async';

import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _traceKey = Object();

Future<void> main() async {
  sqfliteFfiInit();
  final events = <String>[];
  var traced = 0;
  var total = 0;

  final factory = SqfliteDatabaseFactoryLogger(
    databaseFactoryFfi,
    options: SqfliteLoggerOptions(
      type: SqfliteDatabaseFactoryLoggerType.all,
      log: (event) {
        total++;
        final trace = Zone.current[_traceKey];
        if (trace != null) traced++;
        final us = event.sw?.elapsedMicroseconds;
        final err = event.error == null
            ? ''
            : ' error=${event.error.runtimeType}';
        String detail;
        if (event is SqfliteLoggerSqlEvent) {
          detail =
              'sql type=${event.type.name} txn=${event.transactionId} '
              'result=${_short(event.result)}';
        } else if (event is SqfliteLoggerBatchEvent) {
          detail =
              'batch ops=${event.operations.length} txn=${event.transactionId}';
        } else if (event is SqfliteLoggerInvokeEvent) {
          detail = 'invoke method=${event.method}';
        } else {
          detail = event.runtimeType.toString();
        }
        events.add(
          '${event.name.padRight(10)} ${us.toString().padLeft(6)}us '
          'trace=$trace $detail$err',
        );
      },
    ),
  );

  final db = await factory.openDatabase(inMemoryDatabasePath);
  await runZoned(zoneValues: {_traceKey: 'feed.load'}, () async {
    await db.execute(
      'CREATE TABLE issue(id INTEGER PRIMARY KEY, team INTEGER, '
      'closed INTEGER, updated INTEGER, title TEXT)',
    );
    await db.transaction((txn) async {
      for (var i = 1; i <= 100; i++) {
        await txn.insert('issue', {
          'id': i,
          'team': i % 4,
          'closed': i % 5 == 0 ? 1 : 0,
          'updated': i ~/ 10,
          'title': 'Item $i',
        });
      }
    });
    await db.query('issue', where: 'team = ?', whereArgs: [2], limit: 10);
    await db.rawQuery('SELECT count(*) FROM issue');
    await db.update('issue', {'closed': 1}, where: 'team = ?', whereArgs: [3]);
    final batch = db.batch()
      ..update('issue', {'updated': 1}, where: 'id = ?', whereArgs: [1])
      ..delete('issue', where: 'id = ?', whereArgs: [2]);
    await batch.commit(noResult: true);

    // Cursor: partial consumption with early exit.
    final cursor = await db.rawQueryCursor(
      'SELECT id FROM issue',
      null,
      bufferSize: 10,
    );
    var consumed = 0;
    while (await cursor.moveNext()) {
      consumed++;
      if (consumed == 25) break;
    }
    await cursor.close();
    print('cursor consumed $consumed rows (early exit)');
  });

  // Error + rollback.
  final before = (await db.rawQuery('SELECT count(*) c FROM issue')).first['c'];
  Object? caught;
  try {
    await runZoned(zoneValues: {_traceKey: 'failing.write'}, () async {
      await db.transaction((txn) async {
        await txn.insert('issue', {'id': 5000, 'title': 'x'});
        await txn.execute('INSERT INTO nope VALUES (1)');
      });
    });
  } catch (e) {
    caught = e;
  }
  final after = (await db.rawQuery('SELECT count(*) c FROM issue')).first['c'];
  print(
    'error type preserved: ${caught.runtimeType}; rolled back: '
    '${before == after} ($before -> $after)',
  );
  await db.close();

  final inserts = events.where((e) => e.contains('type=insert')).length;
  print('\n--- logger events ($total, $inserts inserts hidden) ---');
  for (final e in events.where((e) => !e.contains('type=insert'))) {
    print(e);
  }
  print('events with zone trace context: $traced/$total');
}

String _short(Object? r) {
  if (r is List) return 'List(len=${r.length})';
  return '$r';
}
