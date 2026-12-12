import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/models/food.dart';
import 'package:fittrack/models/nutrients.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:fittrack/screens/log/food_log_screen.dart';
import 'package:fittrack/widgets/backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('timelineRows', () {
    test('folds a run of empty hours, keeps hours with food and the current hour', () {
      final rows = timelineRows(hoursWithFood: {8, 13}, nowHour: 15, openGaps: {}, first: 6, last: 22);
      expect(rows.where((r) => !r.isGap).map((r) => r.from), containsAll([8, 13, 15]));
      final gaps = rows.where((r) => r.isGap).toList();
      expect(gaps.first.from, 6);
      expect(gaps.first.to, 7);
      // Every hour is covered exactly once, in order.
      var next = 6;
      for (final r in rows) {
        expect(r.from, next);
        next = r.to + 1;
      }
      expect(next, 23);
    });

    test('a single empty hour shows as a normal row, and an opened gap unfolds', () {
      final single = timelineRows(hoursWithFood: {8, 10}, nowHour: null, openGaps: {}, first: 8, last: 10);
      expect(single.every((r) => !r.isGap), isTrue);
      final opened = timelineRows(hoursWithFood: {8}, nowHour: null, openGaps: {9}, first: 8, last: 12);
      expect(opened.where((r) => r.isGap), isEmpty);
      expect(opened.length, 5);
    });
  });

  group('backup reminder', () {
    test('lastBackupText', () {
      final now = DateTime(2026, 12, 12, 10);
      expect(lastBackupText(null, now), 'Never backed up yet');
      expect(lastBackupText(DateTime(2026, 12, 12, 1), now), 'Last backup today');
      expect(lastBackupText(DateTime(2026, 12, 11, 23), now), 'Last backup yesterday');
      expect(lastBackupText(DateTime(2026, 12, 2, 9), now), 'Last backup 10 days ago');
    });

    test('due after 30 days with a real log, quiet after a backup or a snooze', () async {
      final s = AppState(store: MemoryStore(), health: UnsupportedHealthService());
      await s.load(seedSampleIfEmpty: false);
      final start = DateTime(2026, 11, 1, 9);
      await s.logEntries([
        for (var i = 0; i < 12; i++)
          FoodEntry(
            id: 'e$i',
            name: 'Toast',
            meal: MealType.breakfast,
            source: EntrySource.manual,
            consumedAt: start.add(Duration(days: i)),
            quantity: 1,
            unit: 'slice',
            nutrients: const Nutrients(calories: 100),
          ),
      ]);
      expect(s.backupDueAt(DateTime(2026, 11, 20)), isFalse);
      expect(s.backupDueAt(DateTime(2026, 12, 12)), isTrue);
      s.markBackedUp();
      expect(s.backupDueAt(DateTime.now()), isFalse);
      expect(s.backupDueAt(DateTime.now().add(const Duration(days: 31))), isTrue);
    });
  });
}
