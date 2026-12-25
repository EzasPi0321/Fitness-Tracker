import 'dart:convert';

import 'package:fittrack/app.dart';
import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/design/keyboard_space.dart';
import 'package:fittrack/design/next_field.dart';
import 'package:fittrack/design/tokens.dart';
import 'package:fittrack/models/body_fat.dart';
import 'package:fittrack/models/food.dart';
import 'package:fittrack/models/nutrients.dart';
import 'package:fittrack/models/profile.dart';
import 'package:fittrack/models/util.dart';
import 'package:fittrack/screens/log/log_flows.dart';
import 'package:fittrack/screens/log/manual_entry_screen.dart';
import 'package:fittrack/screens/progress/body_fat.dart';
import 'package:fittrack/screens/progress/progress_screen.dart';
import 'package:fittrack/screens/today/edit_entry_sheet.dart';
import 'package:fittrack/screens/today/today_screen.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:fittrack/widgets/backup.dart';
import 'package:fittrack/widgets/common.dart';
import 'package:fittrack/widgets/sleep_card.dart';
import 'package:fittrack/widgets/steps_card.dart';
import 'package:fittrack/widgets/water_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

AppState _bare() => AppState(store: MemoryStore(), health: UnsupportedHealthService());

FoodEntry _entry({String id = 'e', DateTime? at, List<FoodComponent>? parts}) => FoodEntry(
  id: id,
  name: 'Porridge',
  meal: MealType.breakfast,
  source: EntrySource.manual,
  consumedAt: at ?? DateTime.now(),
  quantity: 100,
  unit: 'g',
  grams: 100,
  nutrients: const Nutrients(calories: 200, protein: 10, carbs: 30, fat: 5),
  components: parts,
);

Finder _number(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is NumberInput && w.label == label),
  matching: find.byType(TextField),
);

void main() {
  Future<AppState> app(WidgetTester tester, {Size size = const Size(390, 763), bool sample = false}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = _bare();
    await tester.runAsync(() => s.load(seedSampleIfEmpty: sample));
    if (!sample) s.completeOnboarding(UserProfile()..targets = UserProfile().plan.targets);
    await tester.pumpWidget(FitTrackApp(state: s));
    await tester.pumpAndSettle();
    return s;
  }

  BuildContext context(WidgetTester tester) => tester.element(find.byType(TodayScreen));

  group('Nothing is lost', () {
    testWidgets('Undo on water takes back the drink just added, not the latest by time', (tester) async {
      final s = _bare()..profile = UserProfile();
      final yesterday = addDays(startOfDay(DateTime.now()), -1);
      s.addWater(500, yesterday.add(const Duration(hours: 20)));
      await tester.pumpWidget(
        AppScope(
          state: s,
          child: MaterialApp(
            theme: buildTheme(FT.light()),
            home: Scaffold(
              body: SingleChildScrollView(child: WaterCard(day: yesterday)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('250 ml'));
      await tester.pumpAndSettle();
      expect(s.waterTotalOn(yesterday), 750);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(s.waterOn(yesterday).single.ml, 500);
    });

    test('a cleared food log comes back, next to anything logged since', () {
      final s = _bare();
      s.entries.addAll([_entry(id: 'a'), _entry(id: 'b')]);
      final removed = s.deleteAllLogs();
      expect(s.entries, isEmpty);
      s.entries.add(_entry(id: 'c'));
      s.restoreAllLogs(removed);
      expect({for (final e in s.entries) e.id}, {'a', 'b', 'c'});
      s.dispose();
    });

    test('a backup with no profile is refused, and the contents of a real one are told', () async {
      final s = _bare()..profile = UserProfile();
      s.entries.add(_entry());
      final j = jsonDecode(s.exportBackup()) as Map<String, dynamic>;
      expect(backupContents(jsonEncode(j)), startsWith('1 food log, 0 weigh-ins · saved '));
      j.remove('profile');
      await expectLater(s.importBackup(jsonEncode(j)), throwsFormatException);
      expect(s.entries, hasLength(1));
      s.dispose();
    });

    test('undoing a body fat report puts the profile weight back', () async {
      final s = _bare()..profile = (UserProfile()..weightKg = 70);
      await s.addWeight(70, DateTime.now().subtract(const Duration(days: 3)));
      final before = s.profile!.weightKg;
      await s.logBodyFat(
        BodyFatEntry(id: 'r', at: DateTime.now(), percent: 20, source: BodyFatSource.report),
        weightKg: 75,
      );
      expect(s.profile!.weightKg, isNot(before));
      s.undoBodyFat('r');
      expect(s.profile!.weightKg, before);
      s.dispose();
    });

    testWidgets('going back from a typed food asks first', (tester) async {
      await app(tester);
      openManualEntry(context(tester), day: DateTime.now());
      await tester.pumpAndSettle();
      // Untouched: straight out.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ManualEntryScreen), findsNothing);

      openManualEntry(context(tester), day: DateTime.now());
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Soup');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Discard this food?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('Soup'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(ManualEntryScreen), findsNothing);
    });

    testWidgets('logging a typed food doesn’t ask', (tester) async {
      final s = await app(tester);
      openManualEntry(context(tester), day: DateTime.now());
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Soup');
      await tester.enterText(_number('Calories'), '150');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log 150 kcal'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Discard'), findsNothing);
      expect(s.entries.single.name, 'Soup');
    });

    testWidgets('the search survives closing a food and tapping beside the results', (tester) async {
      await app(tester);
      await tester.tap(find.text('Food log'));
      await tester.pumpAndSettle();
      final box = find.byWidgetPredicate((w) => w is TextField && w.textInputAction == TextInputAction.search);
      await tester.enterText(box, 'banana');
      await tester.pumpAndSettle();
      final result = find.textContaining('Banana').hitTestable().first;
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(find.textContaining('Log ').hitTestable(), findsWidgets);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop(); // close the sheet, nothing logged
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(box).controller!.text, 'banana');
      expect(find.textContaining('Banana').hitTestable(), findsWidgets);

      await tester.tapAt(const Offset(4, 200));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('results')), findsNothing);
      expect(tester.widget<TextField>(box).controller!.text, 'banana');
      await tester.tap(box);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('results')), findsOneWidget);
    });
  });

  group('Typing', () {
    testWidgets('dragging inside the text keeps the keyboard; dragging the page closes it', (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final text = TextEditingController(text: List.filled(30, 'line').join('\n'));
      addTearDown(text.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(FT.light()),
          builder: (_, child) => KeyboardDismisser(child: child!),
          home: Scaffold(
            body: ListView(
              children: [
                TextField(controller: text, focusNode: focus, maxLines: 4),
                const SizedBox(height: 2000),
              ],
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.drag(find.byType(TextField), const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isTrue);
      await tester.dragFrom(const Offset(200, 500), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('Next goes down the form a field at a time, past the buttons', (tester) async {
      await app(tester);
      openManualEntry(context(tester), day: DateTime.now());
      await tester.pumpAndSettle();
      await tester.showKeyboard(find.byType(TextField).first);
      final seen = <String>[];
      for (var i = 0; i < 12; i++) {
        final n = primaryFocus?.context?.findAncestorWidgetOfExactType<NumberInput>();
        if (n != null) seen.add(n.label);
        if (fieldAfterThisOne() == null) break;
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pumpAndSettle();
      }
      expect(seen, ['Serving weight', 'Servings eaten', 'Calories', 'Protein', 'Carbs', 'Fat', 'Fibre', 'Sugars']);
    });

    testWidgets('an iPhone number pad gets Next and Done, and the page leaves room for them', (tester) async {
      tester.view.physicalSize = const Size(390, 750);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final visible = ValueNotifier<double?>(null);
      final a = <double?>[null, null];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(FT.light()),
          builder: (_, child) => KeyboardSpace(visibleHeight: visible, child: child!),
          home: Scaffold(
            body: Column(
              children: [
                const TextField(),
                for (final (i, l) in ['One', 'Two'].indexed)
                  NumberInput(label: l, value: a[i], onChanged: (v) => a[i] = v),
              ],
            ),
          ),
        ),
      );
      await tester.showKeyboard(find.byType(TextField).first);
      visible.value = 414;
      await tester.pumpAndSettle();
      expect(find.text('Next'), findsNothing); // a letter keyboard has its own
      await tester.tap(_number('One'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Next')).bottom, lessThan(414));
      expect(MediaQuery.viewInsetsOf(tester.element(find.byType(Scaffold))).bottom, 750 - 414 + 48);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(primaryFocus?.context?.findAncestorWidgetOfExactType<NumberInput>()?.label, 'Two');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Next'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('Correcting', () {
    testWidgets('a logged food’s name and calories can be corrected', (tester) async {
      final s = await app(tester);
      final e = _entry();
      s.entries.add(e);
      showEditEntrySheet(context(tester), e);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Correct the name or numbers'));
      await tester.tap(find.text('Correct the name or numbers'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Oats');
      await tester.enterText(_number('Calories'), '350');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(e.name, 'Oats');
      expect(e.nutrients.calories, 350);
      expect(e.nutrients.protein, 10); // not touched
    });

    testWidgets('a food in My Foods can be corrected', (tester) async {
      final s = await app(tester);
      final f = s.upsertCustomFood(
        name: 'Bar',
        serving: 'bar',
        perServing: const Nutrients(calories: 100, protein: 5, carbs: 10, fat: 3),
      );
      showEditFoodSheet(context(tester), f);
      await tester.pumpAndSettle();
      await tester.enterText(_number('Protein'), '20');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(s.customFoods.single.perServing.protein, 20);
      expect(s.customFoods.single.perServing.calories, 100);
    });

    testWidgets('a huge amount can’t be saved, and a big one is checked', (tester) async {
      final s = await app(tester);
      final e = _entry();
      s.entries.add(e);
      showEditEntrySheet(context(tester), e);
      await tester.pumpAndSettle();
      await tester.enterText(_number('Portion'), '999999');
      await tester.pumpAndSettle();
      expect(find.text('At most 5,000 g'), findsOneWidget);
      await tester.enterText(_number('Portion'), '4000');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Log 8,000 kcal?'), findsOneWidget);
      await tester.tap(find.text('Change it'));
      await tester.pumpAndSettle();
      expect(e.quantity, 100);
    });
  });

  group('Fits', () {
    final sheets = <String, void Function(BuildContext)>{
      'weight': (c) => showLogWeightSheet(c),
      'body fat': (c) => showBodyFatSheet(c),
      'steps': (c) => showStepsSheet(c, day: DateTime.now()),
      'sleep': (c) => showSleepSheet(c, day: DateTime.now()),
    };
    for (final MapEntry(key: name, value: open) in sheets.entries) {
      testWidgets('$name on a small phone, large text, keyboard up', (tester) async {
        final s = await app(tester, size: const Size(320, 548));
        s.setTextScale(1.3);
        await tester.pumpAndSettle();
        open(context(tester));
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    for (final width in [320.0, 390.0]) {
      testWidgets('every tab at the largest text, $width wide', (tester) async {
        final s = await app(tester, size: Size(width, 763), sample: true);
        s.setTextScale(1.3);
        await tester.pumpAndSettle();
        for (final tab in ['Food log', 'Progress', 'You', 'Today']) {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
          for (var i = 0; i < 8; i++) {
            await tester.dragFrom(Offset(width / 2, 500), const Offset(0, -400));
            await tester.pumpAndSettle();
            final e = tester.takeException();
            expect(e, isNull, reason: '$tab\n${e is FlutterError ? e.toStringDeep() : ''}');
          }
        }
      });
    }

    testWidgets('day buttons grow at twice the text size', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        AppScope(
          state: _bare(),
          child: MaterialApp(
            theme: buildTheme(FT.light()),
            home: Scaffold(
              body: Column(
                children: [DayCarousel(selected: DateTime.now(), onSelect: (_) {})],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('meals come straight after the calories', (tester) async {
    await app(tester, sample: true, size: const Size(390, 3000));
    expect(
      tester.getTopLeft(find.text('Breakfast').first).dy,
      lessThan(tester.getTopLeft(find.text('Water').first).dy),
    );
  });

  testWidgets('onboarding waits for your own details', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = _bare();
    await tester.runAsync(() => s.load(seedSampleIfEmpty: false));
    await tester.pumpWidget(FitTrackApp(state: s));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set up my plan'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue')).onPressed, isNull);
    expect(find.text('Fill in all four to work out your plan.'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  test('the text size is kept', () async {
    final store = MemoryStore();
    final s = AppState(store: store, health: UnsupportedHealthService())..setTextScale(1.3);
    await s.flush();
    final again = AppState(store: store, health: UnsupportedHealthService());
    await again.load();
    expect(again.textScale, 1.3);
  });
}
