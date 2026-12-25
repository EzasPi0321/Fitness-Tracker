import 'package:fittrack/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fills in onboarding's "About you", which starts blank.
Future<void> fillBody(WidgetTester tester) async {
  // Android asks about Health first.
  while (find.text('About you').evaluate().isEmpty) {
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
  }
  final page = find.byType(Scrollable).first;
  await tester.scrollUntilVisible(find.text('Female'), 80, scrollable: page);
  await tester.tap(find.text('Female'));
  await tester.pumpAndSettle();
  for (final (label, value) in [('Age', '30'), ('Height', '170'), ('Weight', '70')]) {
    final field = find.descendant(
      of: find.byWidgetPredicate((w) => w is NumberInput && w.label == label),
      matching: find.byType(TextField),
    );
    await tester.scrollUntilVisible(field, 80, scrollable: page);
    await tester.enterText(field, value);
  }
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}
