import 'package:fittrack/app.dart';
import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/models/profile.dart';
import 'package:fittrack/models/util.dart';
import 'package:fittrack/screens/log/food_log_screen.dart';
import 'package:fittrack/screens/log/log_flows.dart';
import 'package:fittrack/screens/log/manual_entry_screen.dart';
import 'package:fittrack/screens/log/voice_entry_screen.dart';
import 'package:fittrack/screens/today/today_screen.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// What was typed isn't lost to a tap on back, or beside the search results.
void main() {
  final day = startOfDay(DateTime.now());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<AppState> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 763);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = AppState(store: MemoryStore(), health: UnsupportedHealthService());
    await tester.runAsync(() => s.load(seedSampleIfEmpty: false));
    s.completeOnboarding(UserProfile()..targets = UserProfile().plan.targets);
    await tester.pumpWidget(FitTrackApp(state: s));
    await settle(tester);
    return s;
  }

  Future<void> end(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  final screens = <String, (Type, void Function(BuildContext))>{
    'manual entry': (ManualEntryScreen, (c) => openManualEntry(c, day: day)),
    'describe': (
      VoiceEntryScreen,
      (c) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => VoiceEntryScreen(day: day))),
    ),
  };
  for (final MapEntry(key: name, value: (screen, open)) in screens.entries) {
    testWidgets('$name asks before discarding what was typed', (tester) async {
      await start(tester);
      open(tester.element(find.byType(TodayScreen)));
      await settle(tester);
      await tester.enterText(find.byType(EditableText).first, 'Two eggs on toast');
      await settle(tester);

      await back(tester);
      await tester.tap(find.text('Keep editing'));
      await settle(tester);
      expect(find.byType(screen), findsOneWidget);
      expect(find.text('Two eggs on toast'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await settle(tester);
      await tester.tap(find.text('Discard'));
      await settle(tester);
      expect(find.byType(screen), findsNothing);
      await end(tester);
    });

    testWidgets('$name goes straight back when nothing was typed', (tester) async {
      await start(tester);
      open(tester.element(find.byType(TodayScreen)));
      await settle(tester);
      await back(tester);
      expect(find.byType(screen), findsNothing);
      expect(find.text('Keep editing'), findsNothing);
      await end(tester);
    });
  }

  testWidgets('manual entry notices a number alone, and logging does not ask', (tester) async {
    final s = await start(tester);
    openManualEntry(tester.element(find.byType(TodayScreen)), day: day);
    await settle(tester);
    final calories = find.descendant(
      of: find.bySemanticsLabel(RegExp('^(Calories|Energy)')),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(calories.first);
    await tester.enterText(calories.first, '200');
    await settle(tester);
    await back(tester);
    await tester.tap(find.text('Keep editing'));
    await settle(tester);

    await tester.drag(find.byType(ListView).last, const Offset(0, 1000)); // back up to the name
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Name (required)'), 'Toast');
    await settle(tester);
    await tester.tap(find.byType(FilledButton).last, warnIfMissed: false);
    await settle(tester);
    expect(find.text('Keep editing'), findsNothing);
    expect(find.byType(ManualEntryScreen), findsNothing);
    expect(s.entriesOn(day).single.name, 'Toast');
    await end(tester);
  });

  group('food search', () {
    final box = find.descendant(
      of: find.byType(FoodLogScreen, skipOffstage: false),
      matching: find.byType(TextField, skipOffstage: false),
      skipOffstage: false,
    );
    const results = ValueKey('results');
    String text(WidgetTester tester) => tester.widget<TextField>(box).controller!.text;

    Future<AppState> search(WidgetTester tester) async {
      final s = await start(tester);
      s.foodSearchRequest.value = (day: day, at: day.add(const Duration(hours: 8)));
      await settle(tester);
      await tester.enterText(box, 'banana');
      await settle(tester);
      expect(find.byKey(results), findsOneWidget);
      return s;
    }

    Future<void> pick(WidgetTester tester) async {
      await tester.tap(find.descendant(of: find.byKey(results), matching: find.text('Banana')).first);
      await settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
    }

    testWidgets('is still there after closing a food, and still logs at its hour', (tester) async {
      final s = await search(tester);
      await pick(tester);
      await back(tester);
      expect(find.byType(BottomSheet), findsNothing);
      expect(text(tester), 'banana');
      expect(find.byKey(results), findsOneWidget);

      await pick(tester);
      await tester.tap(find.byType(FilledButton).last);
      await settle(tester);
      expect(s.entriesOn(day).single.consumedAt.hour, 8);
      expect(text(tester), isEmpty);
      await end(tester);
    });

    testWidgets('survives a tap beside the results; the bar brings it back and X clears it', (tester) async {
      await search(tester);
      await tester.tapAt(const Offset(195, 4));
      await settle(tester);
      expect(find.byKey(results), findsNothing);
      expect(find.byKey(const ValueKey('scrim')), findsNothing);
      expect(text(tester), 'banana');

      await tester.tap(box);
      await settle(tester);
      expect(find.byKey(results), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await settle(tester);
      expect(text(tester), isEmpty);
      expect(find.byKey(results), findsNothing);
      await end(tester);
    });

    testWidgets('starts empty when asked for from another meal', (tester) async {
      final s = await search(tester);
      s.foodSearchRequest.value = (day: day, at: day.add(const Duration(hours: 12)));
      await settle(tester);
      expect(text(tester), isEmpty);
      await end(tester);
    });
  });
}
