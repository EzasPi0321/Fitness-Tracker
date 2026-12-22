import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/tokens.dart';
import '../../models/food.dart';
import '../../models/util.dart';
import '../../widgets/common.dart';
import '../../widgets/gym_card.dart';
import '../../widgets/water_card.dart';
import '../progress/progress_screen.dart' show showLogWeightSheet;
import 'add_menu.dart';

/// The central +: the four things people log, for today, from any tab.
Future<void> showQuickAdd(BuildContext context) async {
  HapticFeedback.selectionClick();
  final meal = MealType.suggested(DateTime.now());
  final choice = await showModalBottomSheet<String>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 520),
    builder: (c) {
      Widget option(String value, IconData icon, String label, [String? sub]) => FRow(
        leading: FIcon(icon, color: FT.of(c).fg, weight: FontWeight.w500),
        label: label,
        sub: sub,
        onTap: () => Navigator.pop(c, value),
      );
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(S.lg, 0, S.lg, S.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenTitle('Log for today', style: Theme.of(c).textTheme.headlineSmall),
            const SizedBox(height: S.lg),
            FGroup(
              children: [
                option('food', Symbols.restaurant_menu, 'Food', 'Goes to ${meal.title.toLowerCase()}'),
                option('water', Symbols.water_drop, 'Water'),
                option('weight', Symbols.monitor_weight, 'Weight'),
                option('workout', Symbols.fitness_center, 'Workout'),
              ],
            ),
          ],
        ),
      );
    },
  );
  if (choice == null || !context.mounted) return;
  final today = startOfDay(DateTime.now());
  switch (choice) {
    case 'food':
      await showMealAddSheet(context, day: today, meal: meal);
    case 'water':
      showWaterSheet(context, day: today);
    case 'weight':
      await showLogWeightSheet(context);
    case 'workout':
      await showGymSheet(context, day: today);
  }
}
