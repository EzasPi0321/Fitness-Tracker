import 'package:fittrack/app.dart';
import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/models/body_fat.dart';
import 'package:fittrack/models/food.dart';
import 'package:fittrack/models/nutrients.dart';
import 'package:fittrack/models/profile.dart';
import 'package:fittrack/models/util.dart';
import 'package:fittrack/screens/log/food_log_screen.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fixes from the review of the second audit's changes.
void main() {
  FoodEntry food(String id) => FoodEntry(
    id: id,
    name: id,
    meal: MealType.lunch,
    source: EntrySource.manual,
    consumedAt: DateTime(2026, 12, 5, 12),
    quantity: 1,
    unit: 'serving',
    nutrients: const Nutrients(calories: 100),
  );

  group('two tabs on one log', () {
    Future<(AppState, AppState, MemoryStore)> open() async {
      final store = MemoryStore();
      final first = AppState(store: store, health: UnsupportedHealthService());
      await first.load();
      first.completeOnboarding(UserProfile());
      await first.logEntries([food('old')]);
      await first.flush();
      final second = AppState(store: store, health: UnsupportedHealthService());
      await second.load();
      return (first, second, store);
    }

    Future<List<String>> saved(MemoryStore store) async {
      final s = AppState(store: store, health: UnsupportedHealthService());
      await s.load();
      return [for (final e in s.entries) e.id];
    }

    test('hiding an older tab leaves what the newer one logged', () async {
      final (first, second, store) = await open();
      await second.logEntries([food('new')]);
      await second.flush();
      await first.flush();
      expect(await saved(store), ['old', 'new']);
    });

    test('coming back to the older tab shows the newer log, and adds to it', () async {
      final (first, second, store) = await open();
      await second.logEntries([food('new')]);
      await second.flush();
      await first.refreshShared();
      expect(first.entries.map((e) => e.id), ['old', 'new']);
      await first.logEntries([food('third')]);
      await first.flush();
      expect(await saved(store), ['old', 'new', 'third']);
    });

    test('an edit open while the log was read again is kept', () async {
      final (first, second, store) = await open();
      final editing = first.entries.single;
      await second.logEntries([food('new')]);
      await second.flush();
      await first.refreshShared();
      editing.name = 'corrected';
      await first.updateEntry(editing, previousTime: editing.consumedAt);
      await first.flush();
      expect(await saved(store), ['old', 'new']);
      expect(first.entries.first.name, 'corrected');
    });

    test('a change not saved yet, or a file that can’t be read, leaves this tab as it is', () async {
      final (first, _, store) = await open();
      store.value = '{not json';
      await first.refreshShared();
      expect(first.entries.single.id, 'old');
      await first.logEntries([food('mine')]);
      store.value = '{"v":2}';
      await first.refreshShared();
      expect(first.entries, hasLength(2));
      await first.flush();
    });
  });

  test('undoing a report that brought the only weigh-in puts the profile weight back', () async {
    final s = AppState(store: MemoryStore(), health: UnsupportedHealthService());
    s.completeOnboarding(UserProfile(weightKg: 80));
    s.weights.clear();
    final reading = BodyFatEntry(id: 'x', at: DateTime.now(), percent: 20, source: BodyFatSource.values.first);
    await s.logBodyFat(reading, weightKg: 60);
    expect(s.profile!.weightKg, 60);
    s.undoBodyFat('x');
    expect(s.profile!.weightKg, 80);
    await s.flush();
  });

  testWidgets('a search from an hour’s + stays on the Food log, after one left from Today', (tester) async {
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    tester.view.physicalSize = const Size(390, 763);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final s = AppState(store: MemoryStore(), health: UnsupportedHealthService());
    await tester.runAsync(() => s.load(seedSampleIfEmpty: false));
    s.completeOnboarding(UserProfile()..targets = UserProfile().plan.targets);
    await tester.pumpWidget(FitTrackApp(state: s));
    await settle();
    final day = startOfDay(DateTime.now());
    s.foodSearchRequest.value = (day: day, at: day.add(const Duration(hours: 8)));
    await settle();
    final box = find.descendant(of: find.byType(FoodLogScreen), matching: find.byType(TextField));
    await tester.enterText(box, 'banana');
    await settle();
    await tester.tapAt(const Offset(195, 4)); // beside the results
    await settle();

    final plus = find.byWidgetPredicate((w) => w is Semantics && (w.properties.label ?? '').startsWith('Add food at'));
    await tester.tap(plus.first);
    await settle();
    await tester.tap(find.text('Search foods'));
    await settle();
    await tester.enterText(box, 'apple');
    await settle();
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('results')), matching: find.text('Apple')).first);
    await settle();
    await tester.tap(find.byType(FilledButton).last);
    await settle();
    expect(s.entries, hasLength(1));
    expect(find.byType(FoodLogScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
