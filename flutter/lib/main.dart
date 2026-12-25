import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'data/app_state.dart';
import 'design/screen_reader_stub.dart' if (dart.library.js_interop) 'design/screen_reader_web.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  rememberScreenReader();
  final state = AppState();
  // The web preview opens on sample data so the dashboards have something to show. Phones,
  // Windows and the hosted web app start with onboarding.
  await state.load(seedSampleIfEmpty: kIsWeb && !AppState.webApp);
  runApp(FitTrackApp(state: state));
}
