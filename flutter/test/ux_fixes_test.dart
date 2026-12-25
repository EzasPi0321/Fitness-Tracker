import 'dart:convert';

import 'package:fittrack/app.dart';
import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/common_foods.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/design/motion.dart';
import 'package:fittrack/design/tokens.dart';
import 'package:fittrack/models/food.dart';
import 'package:fittrack/models/gym.dart';
import 'package:fittrack/models/nutrients.dart';
import 'package:fittrack/models/profile.dart';
import 'package:fittrack/models/util.dart';
import 'package:fittrack/screens/progress/progress_screen.dart';
import 'package:fittrack/screens/today/today_screen.dart';
import 'package:fittrack/services/ai_vision.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:fittrack/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fill_body.dart';

/// A store that can run out of room, like a browser's.
class FullStore extends MemoryStore {
  bool full = false;
  @override
  Future<void> write(String json) async {
    if (full) throw Exception('QuotaExceededError');
    await super.write(json);
  }
}

Future<AppState> state({DocumentStore? store, bool profile = true}) async {
  final s = AppState(store: store ?? MemoryStore(), health: UnsupportedHealthService());
  await s.load(seedSampleIfEmpty: false);
  if (profile) s.completeOnboarding(UserProfile()..targets = UserProfile().plan.targets);
  await settle();
  return s;
}

/// Saves are grouped, so give one time to land.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 700));

FoodEntry food(String name, {double kcal = 300, MealType meal = MealType.lunch, DateTime? at}) => FoodEntry(
  id: newId(),
  name: name,
  meal: meal,
  source: EntrySource.manual,
  consumedAt: at ?? DateTime.now(),
  quantity: 1,
  unit: 'serving',
  nutrients: Nutrients(calories: kcal, protein: 10, carbs: 20, fat: 5),
);

Future<void> pumpApp(WidgetTester tester, AppState s, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(FitTrackApp(state: s));
  await tester.pumpAndSettle();
}

void main() {
  group('keeping data', () {
    test('a save that fails is reported, and clears once one works', () async {
      final store = FullStore();
      final s = await state(store: store);
      expect(s.saveFailed, isFalse);
      store.full = true;
      s.addWeight(70, DateTime.now());
      await settle();
      expect(s.saveFailed, isTrue);
      store.full = false;
      s.addWeight(71, DateTime.now());
      await settle();
      expect(s.saveFailed, isFalse);
    });

    test('a damaged log is never written over until the person starts again', () async {
      final store = MemoryStore();
      await store.write('{"profile": {"sex": "fem');
      final s = await state(store: store, profile: false);
      expect(s.damagedDocument, startsWith('{"profile"'));
      s.addWeight(70, DateTime.now());
      await settle();
      expect(await store.read(), '{"profile": {"sex": "fem');
      await s.startAfterDamage();
      expect(s.damagedDocument, isNull);
      expect(store.damaged, '{"profile": {"sex": "fem');
    });

    test('a damaged backup changes nothing; a good one can be undone', () async {
      final s = await state();
      await s.logEntries([food('Mine')]);
      final before = s.snapshot();
      final broken = (jsonDecode(s.exportBackup()) as Map<String, dynamic>)..['entries'] = 'oops';
      await expectLater(s.importBackup(jsonEncode(broken)), throwsFormatException);
      expect(s.entries.single.name, 'Mine');

      final other = await state();
      await other.logEntries([food('Theirs')]);
      await s.importBackup(other.exportBackup());
      expect(s.entries.single.name, 'Theirs');
      await s.restoreSnapshot(before);
      expect(s.entries.single.name, 'Mine');
    });
  });

  group('weigh-ins', () {
    test('removing or correcting a mistake moves the profile weight back', () async {
      final s = await state();
      final now = DateTime.now();
      s.addWeight(70, now.subtract(const Duration(days: 1)));
      s.addWeight(78.2, now, id: 'slip');
      final slipped = s.profile!.weightKg; // follows the trend, not the last number
      expect(slipped, greaterThan(70));
      s.updateWeight('slip', kilograms: 70.4, date: now);
      final corrected = s.profile!.weightKg;
      expect(corrected, lessThan(slipped));
      final removed = s.removeWeight('slip')!;
      expect(s.profile!.weightKg, closeTo(70, 0.01));
      s.restoreWeight(removed);
      expect(s.profile!.weightKg, corrected);
    });

    testWidgets('an unlikely weight is questioned, an impossible one refused', (tester) async {
      final s = (await tester.runAsync(state))!;
      s.addWeight(78, DateTime.now().subtract(const Duration(days: 1)));
      final n = s.weights.length;
      await tester.pumpWidget(
        AppScope(
          state: s,
          child: MaterialApp(
            theme: buildTheme(FT.light()),
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(onPressed: () => showLogWeightSheet(c), child: const Text('open')),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '782');
      await tester.pump();
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      await tester.enterText(find.byType(TextField), '87');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(s.weights.length, n, reason: 'asked first');
      await tester.tap(find.text('Yes, save 87.0 kg'));
      await tester.pumpAndSettle();
      expect(s.weights.length, n + 1);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(s.weights.length, n);
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('targets', () {
    test('typed-in targets survive a profile change, with the new plan offered', () async {
      final s = await state();
      s.updateProfile(
        (p) => p
          ..targets = const Nutrients(calories: 1800, protein: 120, carbs: 180, fat: 60)
          ..customTargets = true,
      );
      s.updateProfileAndPlan((p) => p.heightCm = 190);
      expect(s.targets.calories, 1800);
      final offer = s.planOffer!;
      s.acceptPlanOffer();
      expect(s.targets.calories, offer.calories);
      expect(s.planOffer, isNull);
      expect(s.profile!.customTargets, isFalse);
    });

    test('resetting to the plan can be undone', () async {
      final s = await state();
      s.updateProfile(
        (p) => p
          ..targets = const Nutrients(calories: 1800, protein: 120, carbs: 180, fat: 60)
          ..customTargets = true,
      );
      final undo = s.resetToPlan();
      expect(s.targets.calories, isNot(1800));
      undo();
      expect(s.targets.calories, 1800);
      expect(s.profile!.customTargets, isTrue);
    });
  });

  group('number fields', () {
    Future<List<double?>> pump(WidgetTester tester, {double? min, double? max, bool empty = true}) async {
      final got = <double?>[];
      double? value = 78;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(FT.light()),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, set) => Column(
                children: [
                  NumberInput(
                    label: 'Weight',
                    value: value,
                    unit: 'kg',
                    min: min,
                    max: max,
                    emptyAllowed: empty,
                    onChanged: (v) => set(() => got.add(value = v)),
                  ),
                  const TextField(key: ValueKey('other')),
                ],
              ),
            ),
          ),
        ),
      );
      return got;
    }

    testWidgets('focusing selects the old number, so typing replaces it', (tester) async {
      await pump(tester);
      await tester.tap(find.byType(TextField).first);
      await tester.pumpAndSettle();
      final sel = tester.state<EditableTextState>(find.byType(EditableText).first).textEditingValue.selection;
      expect((sel.start, sel.end), (0, 2));
    });

    testWidgets('out of range is not handed back, and leaving restores the last good number', (tester) async {
      final got = await pump(tester, min: 30, max: 350, empty: false);
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '782');
      expect(got.where((v) => v == 782), isEmpty);
      await tester.tap(find.byKey(const ValueKey('other')));
      await tester.pumpAndSettle();
      expect(find.text('78'), findsOneWidget);
      expect(find.text('30–350 kg'), findsOneWidget);
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '');
      await tester.tap(find.byKey(const ValueKey('other')));
      await tester.pumpAndSettle();
      expect(find.text('78'), findsOneWidget);
    });
  });

  testWidgets('Enter and Space both press a custom button', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(FT.light()),
        home: Squishy(onTap: () => taps++, child: const SizedBox(width: 60, height: 60)),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(taps, 2);
  });

  test('search puts words that start with the query before ones that only contain it', () {
    expect(matchRank('Boiled egg', 'egg'), 0);
    expect(matchRank('Veggie Burrito', 'egg'), 1);
    expect(matchRank('Toast', 'egg'), isNull);
    expect(matchRank('Crème brûlée', 'brûl'), 0);
    expect(searchCommonFoods('egg').first.name.toLowerCase(), contains('egg'));
  });

  test('water shows every 50 ml past a litre', () {
    expect(Volume.format(1250, metric: true), '1.25 L');
    expect(Volume.format(1500, metric: true), '1.5 L');
    expect(Volume.format(2000, metric: true), '2 L');
    expect(Volume.format(10000, metric: true), '10 L');
    expect(Volume.format(999.6, metric: true), '1 L');
    expect(Volume.format(750, metric: true), '750 ml');
  });

  test('recent foods: this meal first, each once', () async {
    final s = await state();
    final t = DateTime.now();
    await s.logEntries([
      food('Soup', at: t.subtract(const Duration(days: 2))),
      food('Porridge', meal: MealType.breakfast, at: t.subtract(const Duration(days: 1))),
      food('Soup', at: t.subtract(const Duration(days: 3))),
    ]);
    expect(s.recentFoods(MealType.lunch).map((e) => e.name), ['Soup', 'Porridge']);
  });

  test('day labels shrink to a letter where columns are narrow', () {
    final d = DateTime(2026, 12, 14); // a Monday
    expect(axisDayLabel(d, week: true, isToday: true, slot: 30), 'M');
    expect(axisDayLabel(d, week: true, isToday: true, slot: 50), 'Today');
    expect(axisDayLabel(d, week: false, isToday: false, slot: 5), '14 Dec');
  });

  test('a workout edited keeps its identity', () async {
    final s = await state();
    final g = s.logGym(TrainingType.push, DateTime.now());
    s.logGym(g.type, g.at, minutes: 45, replaceId: g.id);
    expect(s.gym.single.id, g.id);
    expect(s.gym.single.minutes, 45);
  });

  test('testing an API key: accepted, refused, or unreachable', () async {
    Future<String?> check(int status, {VisionProvider p = VisionProvider.claude}) async {
      try {
        await AIVisionService.checkKey(
          p,
          'k',
          client: MockClient((r) async {
            expect(r.method, 'GET');
            return http.Response('{}', status);
          }),
        );
        return null;
      } on VisionException catch (e) {
        return e.message;
      }
    }

    expect(await check(200), isNull);
    expect(await check(401), contains('didn’t accept'));
    expect(await check(400, p: VisionProvider.gemini), contains('didn’t accept'));
    expect(await check(503), contains('503'));
  });

  group('on screen', () {
    // The app's own fonts: the test font is far wider, so it overflows where the app doesn't.
    setUpAll(() async {
      for (final (family, files) in [
        ('Inter', ['Inter-400', 'Inter-500', 'Inter-600', 'Inter-700']),
        ('InterTight', ['InterTight-600', 'InterTight-700']),
      ]) {
        final l = FontLoader(family);
        for (final f in files) {
          l.addFont(rootBundle.load('assets/fonts/$f.ttf'));
        }
        await l.load();
      }
    });
    final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

    for (final size in const [Size(320, 640), Size(390, 844)]) {
      testWidgets('nothing overflows at ${size.width.round()} px on any tab', (tester) async {
        final s = AppState(store: MemoryStore(), health: UnsupportedHealthService());
        await s.load(seedSampleIfEmpty: true);
        await pumpApp(tester, s, size);
        for (final tab in ['Food log', 'Progress', 'You', 'Today']) {
          await tester.tap(find.text(tab).last);
          await tester.pumpAndSettle();
          for (var i = 0; i < 12; i++) {
            await tester.dragFrom(Offset(size.width / 2, size.height * 0.7), const Offset(0, -350));
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull, reason: tab);
        }
      }, variant: desktop);
    }

    testWidgets('a failed save stays on screen with a way to back up', (tester) async {
      final store = FullStore();
      final s = (await tester.runAsync(() => state(store: store)))!;
      await pumpApp(tester, s, const Size(390, 844));
      expect(find.textContaining('wasn’t saved'), findsNothing);
      store.full = true;
      await tester.runAsync(() async {
        s.addWeight(70, DateTime.now());
        await settle();
      });
      await tester.pumpAndSettle();
      expect(find.textContaining('wasn’t saved'), findsOneWidget);
      expect(find.text('Back up'), findsWidgets);
    }, variant: desktop);

    testWidgets('a damaged log opens the recovery screen, not onboarding', (tester) async {
      final store = MemoryStore();
      await store.write('not json');
      final s = (await tester.runAsync(() => state(store: store, profile: false)))!;
      await pumpApp(tester, s, const Size(390, 844));
      expect(find.text('Restore a backup'), findsOneWidget);
      expect(find.text('Set up my plan'), findsNothing);
    }, variant: desktop);

    testWidgets('yesterday’s meal and recent foods log again in one tap, with Undo', (tester) async {
      final s = (await tester.runAsync(state))!;
      final y = addDays(startOfDay(DateTime.now()), -1).add(const Duration(hours: 12));
      await s.logEntries([food('Soup', at: y), food('Bread', at: y)]);
      await pumpApp(tester, s, const Size(390, 1600));
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Add to Lunch')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy yesterday’s lunch'));
      await tester.pumpAndSettle();
      expect(s.entriesOn(DateTime.now()).map((e) => e.name), ['Soup', 'Bread']);
      expect(s.entries.map((e) => e.id).toSet().length, 4);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(s.entriesOn(DateTime.now()), isEmpty);
      await tester.pump(const Duration(seconds: 10));
    }, variant: desktop);

    testWidgets('one tap logs a workout, another says how long', (tester) async {
      final s = (await tester.runAsync(state))!;
      await pumpApp(tester, s, const Size(390, 1600));
      await tester.tap(find.text('Push'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('45 min'));
      await tester.pumpAndSettle();
      expect(s.gym.single.minutes, 45);
      expect(find.text('How long was it?'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    }, variant: desktop);

    testWidgets('the central + logs from any tab', (tester) async {
      final s = (await tester.runAsync(state))!;
      await pumpApp(tester, s, const Size(390, 844));
      await tester.tap(find.text('Progress').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log').last);
      await tester.pumpAndSettle();
      for (final o in ['Food', 'Water', 'Weight', 'Workout']) {
        expect(find.text(o), findsOneWidget);
      }
      await tester.tap(find.text('Workout'));
      await tester.pumpAndSettle();
      expect(find.text('Log workout'), findsOneWidget);
    }, variant: desktop);

    testWidgets('onboarding progress never goes backwards', (tester) async {
      final s = (await tester.runAsync(() => state(profile: false)))!;
      await pumpApp(tester, s, const Size(390, 1200));
      await tester.tap(find.text('Set up my plan'));
      await tester.pumpAndSettle();
      await fillBody(tester);
      expect(find.text('Step 1 of 5'), findsOneWidget);
      expect(find.text('Back'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Step 3 of 5'), findsOneWidget);
      await tester.tap(find.text('Lose weight'));
      await tester.pumpAndSettle();
      expect(find.text('Step 3 of 5'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Step 4 of 5'), findsOneWidget);
    }, variant: desktop);

    testWidgets('the arrow keys move between days from one Tab stop', (tester) async {
      final s = (await tester.runAsync(state))!;
      await pumpApp(tester, s, const Size(1400, 900));
      final yesterday = addDays(startOfDay(DateTime.now()), -1);
      bool onStrip() => primaryFocus?.context?.findAncestorWidgetOfExactType<DayCarousel>() != null;
      var stops = 0;
      for (var i = 0; i < 40; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        if (onStrip()) stops++;
        if (stops > 0 && !onStrip()) break;
      }
      expect(stops, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text(dayTitle(yesterday)), findsOneWidget);
    }, variant: desktop);
  });
}
