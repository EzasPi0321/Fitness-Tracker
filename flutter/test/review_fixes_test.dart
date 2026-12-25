import 'package:fittrack/data/app_state.dart';
import 'package:fittrack/data/storage.dart';
import 'package:fittrack/models/util.dart';
import 'package:fittrack/services/health_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A health store that records what FitTrack writes and deletes.
class _RecordingHealth extends UnsupportedHealthService {
  final saved = <DateTime>[];
  final deleted = <DateTime>[];

  @override
  bool get isSupported => true;

  @override
  Future<bool> saveWater(double ml, DateTime at) async {
    saved.add(at);
    return true;
  }

  @override
  Future<void> deleteWater(DateTime at) async => deleted.add(at);
}

void main() {
  test('clock times keep a visible space before AM/PM', () {
    final t = clockTime(DateTime(2026, 12, 5, 22, 55));
    expect(t, isNot(contains(' ')));
    expect(t.replaceAll(' ', ' '), '10:55 PM');
  });

  test('removing a drink takes it out of the health store too; Undo puts it back', () async {
    final h = _RecordingHealth();
    final s = AppState(store: MemoryStore(), health: h)..healthEnabled = true;
    final morning = DateTime(2026, 12, 5, 8);
    await s.addWater(250, morning);
    await s.addWater(500, DateTime(2026, 12, 5, 12));
    final removed = s.removeWater(s.waterOn(morning).first.id)!;
    expect(h.deleted, [morning]);
    s.restoreWater(removed);
    expect(h.saved.where((t) => t == morning).length, 2); // first add, then the Undo
    s.removeWater(s.waterOn(morning).last.id);
    expect(h.deleted.last, DateTime(2026, 12, 5, 12));
  });

  test('nothing goes to the health store when sync is off', () async {
    final h = _RecordingHealth();
    final s = AppState(store: MemoryStore(), health: h);
    await s.addWater(250, DateTime(2026, 12, 5, 8));
    s.removeWater(s.water.single.id);
    expect(h.deleted, isEmpty);
  });
}
