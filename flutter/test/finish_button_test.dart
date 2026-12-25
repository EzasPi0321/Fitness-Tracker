import 'package:fittrack/app.dart';
import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/common_foods.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/models/food.dart';
import 'package:fittrack/models/nutrients.dart';
import 'package:fittrack/models/profile.dart';
import 'package:fittrack/screens/log/log_flows.dart';
import 'package:fittrack/screens/log/product_sheet.dart';
import 'package:fittrack/screens/log/voice_entry_screen.dart';
import 'package:fittrack/screens/today/edit_entry_sheet.dart';
import 'package:fittrack/screens/today/today_screen.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:fittrack/widgets/gym_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The button that finishes the job stays in reach while a field on the same screen is typed in.
void main() {
  final day = DateTime.now();
  final entry = FoodEntry(
    id: 'e',
    name: 'Porridge',
    meal: MealType.breakfast,
    source: EntrySource.manual,
    consumedAt: day,
    quantity: 100,
    unit: 'g',
    grams: 100,
    nutrients: const Nutrients(calories: 200, protein: 10, carbs: 30, fat: 5),
  );

  final screens = <String, (void Function(BuildContext), String)>{
    'portion sheet': ((c) => showProductSheet(c, searchCommonFoods('banana').first, day: day), 'Log '),
    'edit entry': ((c) => showEditEntrySheet(c, entry), 'Save changes'),
    'manual entry': ((c) => openManualEntry(c, day: day), 'Add a name'),
    'describe': (
      (c) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => VoiceEntryScreen(day: day))),
      'Find the foods',
    ),
    'workout': ((c) => showGymSheet(c, day: day), 'Save'),
  };

  // The app's own area on a large and a small iPhone, and what the keyboard covers of it.
  for (final (size, keyboard) in [(const Size(390, 763), 346.0), (const Size(375, 647), 291.0)]) {
    for (final MapEntry(key: name, value: (open, label)) in screens.entries) {
      testWidgets('$name at ${size.width.toInt()} wide', (tester) async {
        Future<void> settle() async {
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 60));
          }
        }

        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final s = AppState(store: MemoryStore(), health: UnsupportedHealthService());
        await tester.runAsync(() => s.load(seedSampleIfEmpty: false));
        s.completeOnboarding(UserProfile()..targets = UserProfile().plan.targets);
        await tester.pumpWidget(FitTrackApp(state: s));
        await settle();
        open(tester.element(find.byType(TodayScreen)));
        await settle();

        final top = size.height - keyboard;
        final field = find.byType(EditableText).last;
        await tester.ensureVisible(field);
        await settle();
        tester.widget<EditableText>(field).focusNode.requestFocus();
        await settle();
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await settle();
        await settle();

        final button = tester.getRect(
          find.widgetWithText(FilledButton, label).evaluate().isEmpty
              ? find.ancestor(of: find.textContaining(label), matching: find.byType(FilledButton)).last
              : find.widgetWithText(FilledButton, label).last,
        );
        expect(button.bottom, lessThanOrEqualTo(top), reason: 'button above the keyboard');
        // The line being typed on; a tall field is judged by its last line.
        expect(tester.getRect(field).bottom, lessThanOrEqualTo(button.top), reason: 'field above the button');
        expect(tester.widget<EditableText>(field).focusNode.hasFocus, isTrue);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
      });
    }
  }
}
