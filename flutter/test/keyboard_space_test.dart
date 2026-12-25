import 'package:fittrack/app.dart';
import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/design/keyboard_space.dart';
import 'package:fittrack/models/profile.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _size = Size(390, 750);

/// What's left above an iPhone keyboard.
const _visible = 414.0;

void main() {
  void phone(WidgetTester tester) {
    tester.view.physicalSize = _size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('a field low on a form scrolls above the keyboard and keeps its focus', (tester) async {
    phone(tester);
    final visible = ValueNotifier<double?>(null);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => KeyboardSpace(visibleHeight: visible, child: child!),
        home: Scaffold(
          body: ListView(
            children: [
              const SizedBox(height: 600),
              TextField(focusNode: focus),
              const SizedBox(height: 600),
            ],
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    expect(tester.getRect(find.byType(TextField)).bottom, greaterThan(_visible));

    visible.value = _visible;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(TextField)).bottom, lessThanOrEqualTo(_visible));
    expect(focus.hasFocus, isTrue);

    visible.value = null;
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(ListView)).height, _size.height);
  });

  testWidgets('a sheet and its button move above the keyboard', (tester) async {
    phone(tester);
    final visible = ValueNotifier<double?>(null);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => KeyboardSpace(visibleHeight: visible, child: child!),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (c) => Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
                child: const SizedBox(
                  height: 200,
                  child: Align(alignment: Alignment.bottomCenter, child: Text('Save')),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    visible.value = _visible;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Save')).bottom, lessThanOrEqualTo(_visible));
  });

  testWidgets('the food search sits just above the keyboard, not a keyboard higher', (tester) async {
    phone(tester);
    final s = AppState(store: MemoryStore(), health: UnsupportedHealthService());
    await tester.runAsync(() => s.load(seedSampleIfEmpty: false));
    s.completeOnboarding(UserProfile()..targets = UserProfile().plan.targets);
    await tester.pumpWidget(FitTrackApp(state: s));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Food log').last);
    await tester.pump(const Duration(seconds: 1));

    tester.view.viewInsets = FakeViewPadding(bottom: _size.height - _visible);
    await tester.pump(const Duration(seconds: 1));
    final bar = tester.getRect(find.widgetWithText(TextField, 'Search for a food'));
    expect(bar.bottom, lessThanOrEqualTo(_visible));
    expect(bar.bottom, greaterThan(_visible - 40));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
