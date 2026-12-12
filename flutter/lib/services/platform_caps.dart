import 'package:flutter/foundation.dart';

/// What this device can do. The camera features (barcode scanner, meal photo) work on phones,
/// in the phone apps and in a phone's browser. The health store only exists in the phone apps;
/// everywhere else steps are typed in. Desktop gets typed-barcode and file-picker fallbacks.
class PlatformCaps {
  static bool get isPhone =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  /// The web app opened on a phone (Safari or Chrome on iPhone or Android).
  static bool get isMobileWeb =>
      kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  static bool get hasCamera => isPhone || isMobileWeb;

  /// Apple Health needs the app to be signed by a paid developer account (App Store or
  /// TestFlight). The iPhone builds are installed with SideStore or iloader on a free Apple
  /// ID, which iOS doesn't allow to use Health at all, so it's switched off there. A
  /// TestFlight build turns it back on with --dart-define=FITTRACK_IOS_HEALTH=true.
  static const iosHealthAllowed = bool.fromEnvironment('FITTRACK_IOS_HEALTH');

  static bool get hasHealthStore => isPhone && (defaultTargetPlatform == TargetPlatform.android || iosHealthAllowed);

  /// No health store here: say nothing about Health at all, rather than offer a Connect
  /// button that can't work. Steps are typed in instead.
  static bool get hideHealth => !hasHealthStore;

  /// The iPhone app can still bring Apple Health steps in through a Shortcuts automation that
  /// opens a fittrack:// link. A browser can't receive that link.
  static bool get stepsShortcut => isPhone && defaultTargetPlatform == TargetPlatform.iOS && !hasHealthStore;
  static bool get isWeb => kIsWeb;
}
