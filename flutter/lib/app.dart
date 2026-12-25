import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'data/app_state.dart';
import 'design/keyboard_space.dart';
import 'design/motion.dart';
import 'design/page_colors.dart';
import 'design/tokens.dart';
import 'screens/log/food_log_screen.dart';
import 'screens/onboarding/onboarding_screen.dart';
import 'screens/progress/progress_screen.dart';
import 'screens/today/quick_add.dart';
import 'screens/today/today_screen.dart';
import 'screens/you/you_screen.dart';
import 'services/platform_caps.dart';
import 'widgets/common.dart';
import 'widgets/save_status.dart';

class FitTrackApp extends StatefulWidget {
  const FitTrackApp({super.key, required this.state});
  final AppState state;

  @override
  State<FitTrackApp> createState() => _FitTrackAppState();
}

class _FitTrackAppState extends State<FitTrackApp> with WidgetsBindingObserver {
  StreamSubscription<Uri>? _links;
  Timer? _midnight;

  /// Moves the app on to the new day a moment after midnight.
  void _watchMidnight() {
    _midnight?.cancel();
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1, 0, 0, 1);
    _midnight = Timer(next.difference(now), () {
      widget.state.checkDay();
      _watchMidnight();
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _watchMidnight();
    // fittrack://steps?count=… from a Shortcuts automation that reads Apple Health. The
    // stream also delivers the link that opened the app.
    if (PlatformCaps.isPhone) {
      _links = AppLinks().uriLinkStream.listen(widget.state.handleLink, onError: (_) {});
    }
  }

  /// Coming back to the app: another tab's changes first, so nothing below works from an old log.
  Future<void> _catchUp() async {
    await widget.state.refreshShared();
    if (!mounted) return;
    widget.state.refreshHealth();
    // This is when a new release should appear, not only at launch.
    unawaited(widget.state.checkForUpdates());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // "hidden" too: a web app swiped away may never get as far as "paused".
    if (s == AppLifecycleState.hidden || s == AppLifecycleState.paused || s == AppLifecycleState.detached) {
      widget.state.flush();
    }
    // Samsung Health copies steps into Health Connect every so often: read again on return.
    if (s == AppLifecycleState.resumed) {
      // Timers sleep with the phone, so the day may have changed while it was away.
      widget.state.checkDay();
      _watchMidnight();
      _catchUp();
    }
  }

  @override
  void dispose() {
    _links?.cancel();
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: widget.state,
      child: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) => MaterialApp(
          title: 'FitTrack',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(FT.light()),
          darkTheme: buildTheme(FT.darkTheme()),
          themeMode: widget.state.appearance,
          scrollBehavior: kIsWeb ? const _WebScrollBehavior() : null,
          builder: (context, child) => _PageColors(
            child: _TextSize(
              scale: widget.state.textScale,
              child: KeyboardSpace(child: KeyboardDismisser(child: child!)),
            ),
          ),
          home: const _Root(),
        ),
      ),
    );
  }
}

/// The text size picked in Settings, on top of the device's.
class _TextSize extends StatelessWidget {
  const _TextSize({required this.scale, required this.child});
  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: scale == 1 ? media : media.copyWith(textScaler: TextScaler.linear(media.textScaler.scale(16) / 16 * scale)),
      child: child,
    );
  }
}

/// Keeps the web page behind the app in the theme's colours.
class _PageColors extends StatelessWidget {
  const _PageColors({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final rgb = (t.bg.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
    setPageColors(dark: t.dark, background: '#$rgb');
    return child;
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.loaded) return const Scaffold();
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.slow),
      switchInCurve: Motion.enter,
      child: state.damagedDocument != null
          ? const RecoveryScreen(key: ValueKey('recovery'))
          : state.profile == null
          ? const OnboardingScreen(key: ValueKey('onboarding'))
          : const Shell(key: ValueKey('shell')),
    );
  }
}

class _Dest {
  const _Dest(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _dests = [
  _Dest('Today', Symbols.donut_large),
  _Dest('Food log', Symbols.restaurant_menu),
  _Dest('Progress', Symbols.monitoring),
  _Dest('You', Symbols.person),
];

/// Where the + sits in the phone's bottom bar: the middle, under the thumb.
const _addSlot = 2;

/// Four top-level places (Hick's law: a glance) and a central + to log from any of them. Phones
/// get the bottom bar people already know; wide windows get a side rail (Jakob's law). Tabs are
/// switched constantly, so they don't animate (frequency of use).
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;
  ValueNotifier<({DateTime day, DateTime at})?>? _searchRequest;
  ValueNotifier<int>? _showToday;

  void _onShowToday() => setState(() => _index = 0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final today = AppScope.read(context).showToday;
    if (today != _showToday) {
      _showToday?.removeListener(_onShowToday);
      _showToday = today..addListener(_onShowToday);
    }
    final r = AppScope.read(context).foodSearchRequest;
    if (r != _searchRequest) {
      _searchRequest?.removeListener(_onSearchRequest);
      _searchRequest = r..addListener(_onSearchRequest);
    }
  }

  /// A meal's "Search foods" lives on the Food log tab.
  void _onSearchRequest() {
    if (_searchRequest?.value != null && _index != 1) setState(() => _index = 1);
  }

  @override
  void dispose() {
    _searchRequest?.removeListener(_onSearchRequest);
    _showToday?.removeListener(_onShowToday);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 840;
    toastLift = _index == 1 ? 72 : 0; // clear of the food log's search bar
    // Tab goes through the page as one block, rather than hopping between it and the menu.
    final pages = FocusTraversalGroup(
      child: Column(
        children: [
          const SaveFailedBanner(),
          Expanded(
            child: NoEntrance(
              // The Scaffold's own context: this one still counts the keyboard, which the Scaffold
              // has already made room for, and the search box would rise by it twice.
              child: Builder(
                builder: (context) => MediaQuery.removePadding(
                  context: context,
                  // The banner already clears the status bar when it's up.
                  removeTop: AppScope.of(context).saveFailed,
                  child: IndexedStack(
                    index: _index,
                    children: const [TodayScreen(), FoodLogScreen(), ProgressScreen(), YouScreen()],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (wide) {
      final extended = MediaQuery.sizeOf(context).width >= 1180;
      return Scaffold(
        body: Row(
          children: [
            Container(
              decoration: BoxDecoration(
                color: t.surface,
                border: Border(right: BorderSide(color: t.border)),
              ),
              child: FocusTraversalGroup(
                child: SafeArea(
                  child: NavigationRail(
                    extended: extended,
                    minExtendedWidth: 220,
                    selectedIndex: _index,
                    onDestinationSelected: (i) => setState(() => _index = i),
                    leading: Padding(
                      padding: const EdgeInsets.symmetric(vertical: S.lg),
                      child: Column(
                        children: [
                          _Brand(extended: extended),
                          const SizedBox(height: S.lg),
                          if (extended)
                            SizedBox(
                              width: 188,
                              child: FilledButton.icon(
                                onPressed: () => showQuickAdd(context),
                                icon: const FIcon(Symbols.add, weight: FontWeight.w600),
                                label: const Text('Log'),
                              ),
                            )
                          else
                            IconButton.filled(
                              tooltip: 'Log',
                              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                              onPressed: () => showQuickAdd(context),
                              icon: FIcon(Symbols.add, color: t.onAccent, weight: FontWeight.w600),
                            ),
                        ],
                      ),
                    ),
                    destinations: [
                      for (var i = 0; i < _dests.length; i++)
                        NavigationRailDestination(
                          icon: FIcon(_dests[i].icon, size: 24, weight: FontWeight.w500),
                          selectedIcon: FIcon(
                            _dests[i].icon,
                            size: 24,
                            weight: FontWeight.w600,
                            fill: true,
                            color: t.fg,
                          ),
                          label: Text(_dests[i].label),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(child: pages),
          ],
        ),
      );
    }

    return Scaffold(
      body: pages,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: t.border)),
        ),
        child: NavigationBar(
          selectedIndex: _index < _addSlot ? _index : _index + 1,
          onDestinationSelected: (i) =>
              i == _addSlot ? showQuickAdd(context) : setState(() => _index = i < _addSlot ? i : i - 1),
          animationDuration: Motion.fast,
          destinations: [
            for (final (i, d) in _dests.indexed) ...[
              if (i == _addSlot)
                NavigationDestination(
                  icon: Container(
                    width: 48,
                    height: 32,
                    decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(16)),
                    child: Center(
                      child: FIcon(Symbols.add, size: 24, color: t.onAccent, weight: FontWeight.w600),
                    ),
                  ),
                  label: 'Log',
                ),
              NavigationDestination(
                icon: FIcon(d.icon, size: 24, weight: FontWeight.w500),
                selectedIcon: FIcon(d.icon, size: 24, weight: FontWeight.w600, fill: true, color: t.fg),
                label: d.label,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.extended});
  final bool extended;

  @override
  Widget build(BuildContext context) {
    final mark = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: FT.of(context).accent),
      child: Center(
        child: FIcon(Symbols.donut_large, size: 22, color: FT.of(context).onAccent, weight: FontWeight.w700),
      ),
    );
    if (!extended) return mark;
    return SizedBox(
      width: 188,
      child: Row(
        children: [
          mark,
          const SizedBox(width: S.md),
          Flexible(
            child: Text(
              'FitTrack',
              style: Theme.of(context).textTheme.titleLarge,
              overflow: TextOverflow.fade,
              softWrap: false,
            ),
          ),
        ],
      ),
    );
  }
}

/// The web build ships without shader assets, so no stretch overscroll (it needs one).
class _WebScrollBehavior extends MaterialScrollBehavior {
  const _WebScrollBehavior();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}

/// The iPhone number pad has no Done key, so a field could never be left. Tapping anywhere
/// outside a field, or starting to scroll, puts the keyboard away. Taps on fields and buttons
/// still go to them: their own gestures win over this one.
class KeyboardDismisser extends StatelessWidget {
  const KeyboardDismisser({super.key, required this.child});
  final Widget child;

  static void _dismiss() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _dismiss,
      child: NotificationListener<ScrollStartNotification>(
        onNotification: (n) {
          // A finger drag, not a programmatic scroll, and not one through the text being written.
          final inField = n.context?.findAncestorWidgetOfExactType<EditableText>() != null;
          if (n.dragDetails != null && !inField) _dismiss();
          return false;
        },
        child: child,
      ),
    );
  }
}
