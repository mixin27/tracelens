import 'package:drift/native.dart';
import 'package:flutter_issue_feed/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('shows the capture status (recording in test builds)', (
    tester,
  ) async {
    await tester.pumpWidget(
      IssueFeedApp(openDatabase: () => FeedDb(NativeDatabase.memory())),
    );
    final status = tester.widget<Text>(find.byKey(const Key('lens-status')));
    expect(status.data, startsWith('tracelens: recording'));
  });
}
