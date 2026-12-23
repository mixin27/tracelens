import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tracelens_devtools/src/data/controller.dart';
import 'package:tracelens_devtools/src/model/view_model.dart';
import 'package:tracelens_devtools/src/platform/file_picker.dart';
import 'package:tracelens_devtools/src/ui/panel.dart';

import 'support.dart';

Future<void> pumpPanel(
  WidgetTester tester,
  PanelController c, {
  FilePicker? pick,
  ThemeMode mode = ThemeMode.light,
  String tab = 'Queries',
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      themeMode: mode,
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      home: Scaffold(
        body: TracelensPanel(controller: c, pickFile: pick ?? () async => null),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final tabFinder = find.widgetWithText(Tab, tab);
  if (tabFinder.evaluate().isNotEmpty) {
    await tester.tap(tabFinder);
    await tester.pumpAndSettle();
  }
}

Future<PanelController> importedController() async {
  final lens = testLens();
  await feedWorkload(lens);
  final c = PanelController();
  c.importBytes(
    'feed.tracelens.json',
    utf8.encode(jsonEncode(lens.snapshot().toJson())),
  );
  return c;
}

void main() {
  testWidgets('empty state offers import; bad file shows problems', (
    tester,
  ) async {
    final c = PanelController();
    addTearDown(c.dispose);
    await pumpPanel(
      tester,
      c,
      pick: () async => (name: 'bad.json', bytes: utf8.encode('{"x":1}')),
    );
    expect(find.text('Not connected'), findsOneWidget);
    await tester.tap(find.text('Import .tracelens.json'));
    await tester.pumpAndSettle();
    expect(find.text('The file was not imported:'), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('The file was not imported:'), findsNothing);
  });

  testWidgets('grouped table sorts by total, filters and opens detail', (
    tester,
  ) async {
    final c = await importedController();
    addTearDown(c.dispose);
    await pumpPanel(tester, c);
    expect(find.text('Imported'), findsOneWidget);
    expect(
      find.text('2 groups · all observed calls, including evicted ones'),
      findsOneWidget,
    );
    // The N+1 label query (12 calls) and the page query are both listed.
    final labelShape = queryRows(
      c.summary!,
    ).firstWhere((r) => r.summary.count == 12).summary.label;
    expect(find.text(labelShape), findsOneWidget);

    await tester.enterText(find.byKey(const Key('query-search')), 'label');
    await tester.pumpAndSettle();
    expect(
      find.text('1 groups · all observed calls, including evicted ones'),
      findsOneWidget,
    );

    await tester.tap(find.text(labelShape));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('query-detail')), findsOneWidget);
    expect(find.textContaining('possible N+1 (Q02)'), findsOneWidget);
    expect(find.textContaining('Q02 Possible N+1'), findsOneWidget);
    expect(find.textContaining('calling isolate'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('PlanProbe', findRichText: true),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('query-detail')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      find.textContaining('never sends SQL', findRichText: true),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.byTooltip('Close detail'),
      -200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('query-detail')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byTooltip('Close detail'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('query-detail')), findsNothing);
  });

  testWidgets('arrow keys move the selection', (tester) async {
    final c = await importedController();
    addTearDown(c.dispose);
    await pumpPanel(tester, c);
    final rows = queryRows(c.summary!);
    await tester.tap(find.text(rows.first.summary.label));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final detail = find.byKey(const Key('query-detail'));
    expect(
      find.descendant(
        of: detail,
        matching: find.text('${rows[1].summary.kind} · ${rows[1].group}'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('calls mode lists retained calls', (tester) async {
    final c = await importedController();
    addTearDown(c.dispose);
    await pumpPanel(tester, c);
    await tester.tap(find.text('Calls'));
    await tester.pumpAndSettle();
    expect(find.text('13 retained calls'), findsOneWidget);
    expect(find.byKey(const Key('calls-table')), findsOneWidget);
  });

  testWidgets('timeline shows lanes, honest totals and a text view', (
    tester,
  ) async {
    final c = await importedController();
    addTearDown(c.dispose);
    await pumpPanel(tester, c, mode: ThemeMode.dark);
    await tester.tap(find.text('Timeline'));
    await tester.pumpAndSettle();
    expect(find.text('feed.load'), findsWidgets);
    expect(find.textContaining('DB in flight'), findsWidgets);
    expect(find.byKey(const Key('timeline-chart')), findsOneWidget);
    await tester.tap(find.text('Text view'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timeline-text')), findsOneWidget);
  });

  testWidgets('detail "Timeline" jumps to the parent trace', (tester) async {
    final c = await importedController();
    addTearDown(c.dispose);
    await pumpPanel(tester, c);
    final label = queryRows(
      c.summary!,
    ).firstWhere((r) => r.summary.count == 12).summary.label;
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Timeline').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('trace-list')), findsOneWidget);
  });

  testWidgets('live session: freeze and resume from the header', (
    tester,
  ) async {
    final lens = testLens();
    await feedWorkload(lens, labels: 2);
    final c = PanelController(pollInterval: const Duration(hours: 1));
    addTearDown(c.dispose);
    await tester.runAsync(() => c.connect(bridgeCall(lens)));
    await pumpPanel(tester, c);
    expect(find.text('Live'), findsOneWidget);
    await tester.tap(find.text('Freeze view'));
    await tester.pumpAndSettle();
    expect(find.text('Frozen view'), findsOneWidget);
    expect(find.textContaining('The app keeps recording'), findsOneWidget);
    await tester.runAsync(() async {
      await feedWorkload(lens, labels: 2);
      await c.resume();
    });
    await tester.pumpAndSettle();
    expect(find.text('Live'), findsOneWidget);
    expect(find.textContaining('8 events retained'), findsOneWidget);
  });

  testWidgets('findings tab ranks findings and opens the query with its plan', (
    tester,
  ) async {
    final lens = testLens();
    await feedWorkload(lens, plan: true);
    final c = PanelController();
    addTearDown(c.dispose);
    c.importBytes('f.json', utf8.encode(jsonEncode(lens.snapshot().toJson())));
    await pumpPanel(tester, c, tab: 'none');

    expect(find.textContaining('Findings ('), findsOneWidget);
    expect(find.byKey(const Key('findings-list')), findsOneWidget);
    expect(find.text('Possible N+1 · feed.load'), findsOneWidget);
    // The top finding is selected and explained.
    final detail = find.byKey(const Key('finding-detail'));
    expect(detail, findsOneWidget);
    expect(
      find.descendant(of: detail, matching: find.textContaining('Limitations')),
      findsOneWidget,
    );

    await tester.tap(find.text('Table scan in plan'));
    await tester.pumpAndSettle();
    expect(find.textContaining('full scan of label'), findsWidgets);

    await tester.tap(find.text('Open query'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('query-detail')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('query-plan')),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('query-detail')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.textContaining('PlanProbe "labels.by_issue"'), findsOneWidget);
    expect(find.text('SCAN label'), findsOneWidget);
  });
}
