import 'package:fittrack/app.dart';
import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fill_body.dart';

Future<AppState> _state({bool sample = false}) async {
  final s = AppState(store: MemoryStore(), health: UnsupportedHealthService());
  await s.load(seedSampleIfEmpty: sample);
  return s;
}

Future<void> _pump(WidgetTester tester, AppState s, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(FitTrackApp(state: s));
  await tester.pumpAndSettle();
}

final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  testWidgets('first run shows onboarding and finishes into Today', (tester) async {
    final s = await _state();
    await _pump(tester, s, const Size(400, 860));

    expect(find.text('Set up my plan'), findsOneWidget);
    await tester.tap(find.text('Set up my plan'));
    await tester.pumpAndSettle();
    await fillBody(tester);
    expect(find.text('About you'), findsOneWidget);

    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }
    expect(find.text('Your plan'), findsOneWidget);
    await tester.tap(find.text('Start tracking'));
    await tester.pumpAndSettle();

    expect(s.profile, isNotNull);
    expect(find.text('Today'), findsWidgets);
    expect(find.text('Breakfast'), findsOneWidget);
  }, variant: desktop);

  testWidgets('sample data dashboard on a phone, then Progress and You', (tester) async {
    final s = await _state(sample: true);
    await _pump(tester, s, const Size(400, 860));

    expect(find.textContaining('sample data'), findsOneWidget);
    expect(find.text('Calories left'), findsOneWidget);
    expect(find.text('Food score'), findsOneWidget); // its own gauge beside the macros
    expect(find.textContaining('Priya · '), findsOneWidget); // the line above Today uses the profile name
    // Water: one tap adds a glass.
    await tester.ensureVisible(find.text('250 ml'));
    await tester.pumpAndSettle();
    final before = s.waterTotalOn(DateTime.now());
    await tester.tap(find.text('250 ml'));
    await tester.pumpAndSettle();
    expect(s.waterTotalOn(DateTime.now()), before + 250);
    expect(find.text('Protein'), findsWidgets);

    await tester.tap(find.text('Progress').last);
    await tester.pumpAndSettle();
    expect(find.text('Calorie intake'), findsOneWidget);
    await tester.tap(find.text('30D'));
    await tester.pumpAndSettle();
    expect(find.textContaining('/30'), findsWidgets); // days logged, and nights logged on the sleep chart

    await tester.tap(find.text('You').last);
    await tester.pumpAndSettle();
    expect(find.text('Priya Nair'), findsWidgets); // the sample profile's name
    expect(find.text('PN'), findsOneWidget); // initials avatar
    expect(find.text('Lose'), findsOneWidget);
    await tester.tap(find.text('Lose'));
    await tester.pumpAndSettle();
    expect(s.profile!.goal.name, 'lose');
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    // No health store on a desktop: the Health section is left out rather than shown dead.
    await tester.scrollUntilVisible(find.text('Back up my data'), 300, scrollable: find.byType(Scrollable).last);
    expect(find.text('Phone only'), findsNothing);
  }, variant: desktop);

  testWidgets('a meal\'s Add offers every way to log, and manual entry logs into that meal', (tester) async {
    final s = await _state(sample: true);
    await _pump(tester, s, const Size(400, 860));
    final before = s.entries.length;
    final addSnack = find.bySemanticsLabel(RegExp(r'^Add to Snacks'));

    await tester.ensureVisible(addSnack);
    await tester.pumpAndSettle();
    await tester.tap(addSnack);
    await tester.pumpAndSettle();
    expect(find.text('Add to snacks'), findsOneWidget);
    expect(find.text('Search foods'), findsOneWidget);
    expect(find.text('Manual entry'), findsOneWidget);
    expect(find.text('Enter barcode'), findsOneWidget); // desktop/test: no camera
    expect(find.text('Photo estimate'), findsOneWidget);
    expect(find.text('Describe your meal'), findsOneWidget); // no microphone here

    // Tapping outside closes it.
    await tester.tapAt(const Offset(200, 40));
    await tester.pumpAndSettle();
    expect(find.text('Manual entry'), findsNothing);
    await tester.tap(addSnack);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Manual entry'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Granola');
    // Calories field accepts messy input (Postel's law).
    await tester.scrollUntilVisible(find.text('Calories'), 200, scrollable: find.byType(Scrollable).last);
    final calories = find.ancestor(of: find.text('Calories'), matching: find.byType(Row)).first;
    await tester.enterText(find.descendant(of: calories, matching: find.byType(TextField)), '210 kcal');
    await tester.pump();
    await tester.tap(find.text('Log 210 kcal'));
    await tester.pumpAndSettle();

    expect(s.entries.length, before + 1);
    expect(s.entries.last.nutrients.calories, 210);
    expect(s.entries.last.meal.name, 'snack');
    expect(find.textContaining('Logged Granola'), findsOneWidget);
  }, variant: desktop);

  testWidgets('typing in Food log search keeps the field focused', (tester) async {
    final s = await _state(sample: true);
    await _pump(tester, s, const Size(400, 860));
    await tester.tap(find.text('Food log'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField).last;
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'd');
    await tester.pumpAndSettle();
    expect(find.text('Recently added').evaluate().isNotEmpty || find.byType(TextField).evaluate().isNotEmpty, isTrue);
    expect(tester.testTextInput.hasAnyClients, isTrue);
    final editable = tester.state<EditableTextState>(find.byType(EditableText).last);
    expect(editable.widget.focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField).last, 'du');
    await tester.pumpAndSettle();
    expect(tester.state<EditableTextState>(find.byType(EditableText).last).widget.focusNode.hasFocus, isTrue);
  }, variant: desktop);

  testWidgets('Search foods from a meal opens the Food log search', (tester) async {
    final s = await _state(sample: true);
    await _pump(tester, s, const Size(400, 860));
    final addSnack = find.bySemanticsLabel(RegExp(r'^Add to Snacks'));
    await tester.ensureVisible(addSnack);
    await tester.pumpAndSettle();
    await tester.tap(addSnack);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search foods'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Search · logs at'), findsOneWidget);
    expect(s.foodSearchRequest.value, isNull);
  }, variant: desktop);

  testWidgets('wide window uses the side rail and two-column Today', (tester) async {
    final s = await _state(sample: true);
    await _pump(tester, s, const Size(1400, 900));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('FitTrack'), findsOneWidget);
  }, variant: desktop);

  testWidgets('Food log shows the hourly timeline and finds past foods by search', (tester) async {
    final s = await _state(sample: true);
    await _pump(tester, s, const Size(420, 900));
    await tester.tap(find.text('Food log').last);
    await tester.pumpAndSettle();

    expect(find.text('Search for a food'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Add food at')), findsWidgets);

    await tester.enterText(find.byType(TextField).last, 'yog');
    await tester.pump(); // local results appear without waiting for the network
    expect(find.text('Greek Yogurt'), findsWidgets);
  }, variant: desktop);
}
