import 'dart:convert';

import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/models/profile.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:flutter_test/flutter_test.dart';

AppState _state() => AppState(store: MemoryStore(), health: UnsupportedHealthService());

void main() {
  test('a backup restores weights, water and the profile on another device', () async {
    final from = _state();
    from.profile = UserProfile()..name = 'Dan';
    final day = DateTime(2026, 12, 1, 8);
    await from.addWeight(83.0, day);
    await from.addWater(500, day);
    final file = from.exportBackup();
    expect(jsonDecode(file)['app'], 'FitTrack');

    final to = _state();
    await to.importBackup(file);
    expect(to.profile?.name, 'Dan');
    expect(to.weights.single.kilograms, 83.0);
    expect(to.water.single.ml, 500);
  });

  test('a file that isn’t a FitTrack backup is refused and changes nothing', () async {
    final s = _state();
    await s.addWater(250, DateTime(2026, 12, 1, 9));
    for (final bad in ['not json', '{"entries": []}', '[1, 2]']) {
      await expectLater(s.importBackup(bad), throwsA(isA<FormatException>()));
    }
    expect(s.water, hasLength(1));
  });

  test('restoring saves straight away', () async {
    final store = MemoryStore();
    final from = _state()..profile = UserProfile();
    await from.addWater(330, DateTime(2026, 12, 2, 10));
    final to = AppState(store: store, health: UnsupportedHealthService());
    await to.importBackup(from.exportBackup());
    expect(store.value, contains('330'));
  });
}
