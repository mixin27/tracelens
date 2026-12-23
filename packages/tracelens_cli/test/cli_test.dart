import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_cli/tracelens_cli.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tracelens_cli'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(int, String, String)> run(List<String> args) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(args, out: out, err: err);
    return (code, out.toString(), err.toString());
  }

  String writeSession({int maxEvents = 4096}) {
    final lens = TraceLens.localForTesting(
      config: LocalConfig(maxEvents: maxEvents, exposeVmService: false),
      productBuild: false,
    );
    final q = lens.intern(
      'sql.shape',
      'SELECT * FROM t WHERE id = ?',
      prefix: 'q',
    );
    for (var i = 0; i < 20; i++) {
      lens.end(lens.begin('db.call', group: q, attrs: {'operation': 'select'}));
    }
    lens.end(lens.begin('app.span', name: 'feed.load'));
    final f = File('${dir.path}/run.tracelens.json')
      ..writeAsStringSync(jsonEncode(lens.snapshot().toJson()));
    return f.path;
  }

  test('validate accepts a session', () async {
    final (code, out, _) = await run(['validate', writeSession()]);
    expect(code, ExitCodes.ok);
    expect(out, contains('valid: schema 1, 21 events'));
    expect(out, contains('complete: yes'));
  });

  test('report text shows shapes and incompleteness', () async {
    final (code, out, _) = await run(['report', writeSession(maxEvents: 5)]);
    expect(code, ExitCodes.ok);
    expect(out, contains('SELECT * FROM t WHERE id = ?'));
    expect(out, contains('Data: INCOMPLETE'));
    expect(out, contains('db.call 20'));
  });

  test('report json is machine readable', () async {
    final (code, out, _) = await run([
      'report',
      writeSession(),
      '--format',
      'json',
    ]);
    expect(code, ExitCodes.ok);
    final json = jsonDecode(out) as Map<String, Object?>;
    expect(json['countByKind'], {'db.call': 20, 'app.span': 1});
    expect(json['complete'], isTrue);
  });

  test('invalid JSON, invalid session and unsupported version', () async {
    final bad = File('${dir.path}/bad.json')..writeAsStringSync('{not json');
    expect((await run(['validate', bad.path])).$1, ExitCodes.invalid);

    final wrong = File('${dir.path}/wrong.json')
      ..writeAsStringSync(jsonEncode({'schema': 1, 'tool': 'tracelens'}));
    final (code, _, err) = await run(['validate', wrong.path]);
    expect(code, ExitCodes.invalid);
    expect(err, contains(r'$.events'));

    final future = File('${dir.path}/future.json')
      ..writeAsStringSync(jsonEncode({'schema': 2}));
    expect((await run(['validate', future.path])).$1, ExitCodes.inconclusive);
  });

  test('usage errors', () async {
    expect((await run([])).$1, ExitCodes.invalid);
    expect((await run(['report'])).$1, ExitCodes.invalid);
    expect(
      (await run(['validate', '${dir.path}/missing.json'])).$1,
      ExitCodes.invalid,
    );
    expect((await run(['--help'])).$1, ExitCodes.ok);
  });

  test('formatDuration', () {
    expect(formatDuration(850), '850us');
    expect(formatDuration(1500), '1.50ms');
    expect(formatDuration(12345), '12.3ms');
    expect(formatDuration(2500000), '2.50s');
  });

  String writeNPlusOne() {
    final lens = TraceLens.localForTesting(
      config: const LocalConfig(exposeVmService: false),
      productBuild: false,
    );
    final q = lens.intern(
      'sql.shape',
      'SELECT name FROM l WHERE id = ?',
      prefix: 'q',
    );
    final parent = lens.begin('app.span', name: 'feed.labels');
    for (var i = 0; i < 12; i++) {
      lens.end(
        lens.begin(
          'db.call',
          group: q,
          parent: parent,
          attrs: {'operation': 'select', 'shape': q!},
        ),
      );
    }
    lens.end(parent);
    final f = File('${dir.path}/n1.tracelens.json')
      ..writeAsStringSync(jsonEncode(lens.snapshot().toJson()));
    return f.path;
  }

  test('findings reports rules in text and json', () async {
    final path = writeNPlusOne();
    final (code, out, _) = await run(['findings', path]);
    expect(code, ExitCodes.ok);
    expect(out, contains('Q02 Possible N+1'));
    expect(out, contains('feed.labels'));
    expect(out, contains('Skipped Q04'));

    final (jcode, json, _) = await run(['findings', path, '--format', 'json']);
    expect(jcode, ExitCodes.ok);
    final decoded = jsonDecode(json) as Map<String, Object?>;
    expect((decoded['findings']! as List).single, containsPair('rule', 'Q02'));
  });

  test('findings honors and validates a rule config', () async {
    final path = writeNPlusOne();
    final cfg = File('${dir.path}/rules.json')
      ..writeAsStringSync('{"expectedLoops": ["feed.labels"]}');
    final (code, out, _) = await run(['findings', path, '--config', cfg.path]);
    expect(code, ExitCodes.ok);
    expect(out, contains('No findings.'));

    cfg.writeAsStringSync('{"minRepeats": -1, "typo": 1}');
    final (bad, _, err) = await run(['findings', path, '--config', cfg.path]);
    expect(bad, ExitCodes.invalid);
    expect(err, contains(r'$.minRepeats'));
    expect(err, contains(r'$.typo'));
  });
}
