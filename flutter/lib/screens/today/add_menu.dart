import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/app_state.dart';
import '../../design/tokens.dart';
import '../../models/food.dart';
import '../../models/util.dart';
import '../../services/platform_caps.dart';
import '../../widgets/common.dart';
import '../log/log_flows.dart';
import '../log/voice_entry_screen.dart';

/// Every way to log food, opened from a meal's Add. Whatever is picked lands in that meal:
/// search, barcode and photo log at the meal's time, manual entry starts with the meal set.
/// Replaces the old floating button, so there's one place to add and it already knows the meal.
Future<void> showMealAddSheet(BuildContext context, {required DateTime day, required MealType meal}) async {
  HapticFeedback.selectionClick();
  // One of the ways below, or foods to log again as they were.
  final choice = await showModalBottomSheet<Object>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 520),
    builder: (_) => _MealAddSheet(day: startOfDay(day), meal: meal),
  );
  if (choice == null || !context.mounted) return;
  final at = mealTime(day, meal);
  if (choice is List<FoodEntry>) {
    await logAndCelebrate(context, [for (final e in choice) e.again(id: newId(), meal: meal, at: at)]);
    return;
  }
  switch (choice) {
    case 'search':
      AppScope.read(context).requestFoodSearch(day, at);
    case 'barcode':
      PlatformCaps.hasCamera
          ? await openBarcodeScanner(context, day: day, at: at)
          : await openBarcodeEntry(context, day: day, at: at);
    case 'photo':
      await openSnapMeal(context, day: day, at: at);
    case 'voice':
      await openVoiceEntry(context, day: day, meal: meal);
    case 'manual':
      await openManualEntry(context, day: day, meal: meal);
  }
}

class _MealAddSheet extends StatelessWidget {
  const _MealAddSheet({required this.day, required this.meal});
  final DateTime day;
  final MealType meal;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    Widget option(String value, IconData icon, String label) => FRow(
      leading: FIcon(icon, color: t.fg, weight: FontWeight.w500),
      label: label,
      onTap: () => Navigator.pop(context, value),
    );
    final state = AppScope.read(context);
    final recent = state.recentFoods(meal, limit: 4);
    final before = addDays(day, -1);
    final last = state.entriesOn(before).where((e) => e.meal == meal).toList();
    final kcal = last.fold<double>(0, (a, e) => a + e.nutrients.calories);
    final whose = sameDay(day, DateTime.now()) ? 'yesterday’s' : '${DateFormat('EEEE').format(before)}’s';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(S.lg, 0, S.lg, S.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenTitle('Add to ${meal.title.toLowerCase()}', style: tt.headlineSmall),
          const SizedBox(height: S.lg),
          FGroup(
            children: [
              option('search', Symbols.search, 'Search foods'),
              option(
                'barcode',
                PlatformCaps.hasCamera ? Symbols.barcode_scanner : Symbols.keyboard,
                PlatformCaps.hasCamera ? 'Scan barcode' : 'Enter barcode',
              ),
              option('photo', Symbols.photo_camera, PlatformCaps.hasCamera ? 'Snap meal' : 'Photo estimate'),
              // A browser can't listen, so it doesn't promise a microphone.
              PlatformCaps.isPhone
                  ? option('voice', Symbols.mic, 'Voice entry')
                  : option('voice', Symbols.chat, 'Describe your meal'),
              option('manual', Symbols.edit_note, 'Manual entry'),
            ],
          ),
          if (last.isNotEmpty || recent.isNotEmpty) ...[
            const SizedBox(height: S.xl),
            FGroup(
              label: 'Log again',
              children: [
                if (last.isNotEmpty)
                  FRow(
                    leading: FIcon(Symbols.content_copy, color: t.fg, weight: FontWeight.w500),
                    label: 'Copy $whose ${meal.title.toLowerCase()}',
                    sub: '${last.length} ${last.length == 1 ? 'food' : 'foods'} · ${Energy.format(kcal)}',
                    onTap: () => Navigator.pop(context, last),
                  ),
                for (final e in recent)
                  FRow(
                    label: e.name,
                    sub: '${e.portionDescription} · ${Energy.format(e.nutrients.calories)}',
                    trailing: FIcon(Symbols.add, color: t.fg, weight: FontWeight.w600),
                    onTap: () => Navigator.pop(context, [e]),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
