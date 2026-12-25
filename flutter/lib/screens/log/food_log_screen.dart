import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/app_state.dart';
import '../../data/common_foods.dart';
import '../../design/motion.dart';
import '../../design/smooth_scroll.dart';
import '../../design/tokens.dart';
import '../../models/food.dart';
import '../../models/nutrients.dart';
import '../../models/util.dart';
import '../../services/open_food_facts.dart';
import '../../services/platform_caps.dart';
import '../../widgets/score.dart';
import '../../widgets/common.dart';
import '../today/edit_entry_sheet.dart';
import '../today/today_screen.dart' show BackToToday, DayCarousel, DayPickerButton;
import 'log_flows.dart';
import 'product_sheet.dart';
import 'voice_entry_screen.dart' show openVoiceEntry;

/// The day as an hourly timeline: each hour has its own add button, foods sit at the time they
/// were eaten, and a search bar at the bottom finds anything (My Foods, past meals, Open Food
/// Facts) without opening a menu first.
class FoodLogScreen extends StatefulWidget {
  const FoodLogScreen({super.key});

  @override
  State<FoodLogScreen> createState() => _FoodLogScreenState();
}

class _FoodLogScreenState extends State<FoodLogScreen> {
  DateTime _day = startOfDay(DateTime.now());
  final _nowKey = GlobalKey();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  /// When adding from an hour's +, results log at that hour.
  DateTime? _pendingAt;

  /// Runs of empty hours fold into one row; these are the ones opened back up (by first hour).
  final _openGaps = <int>{};

  final _scroll = SmoothScrollController();
  ValueNotifier<({DateTime day, DateTime at})?>? _searchRequest;

  /// The search was asked for by a meal on Today, so logging goes back there.
  bool _fromToday = false;

  /// Typed text is waiting in the search box, with its results put away.
  bool _away = false;

  ValueNotifier<DateTime>? _todayIs;
  DateTime _today = startOfDay(DateTime.now());

  /// Past midnight: move on with the day, unless an older one was being looked at.
  void _onNewDay() {
    final (old, now) = (_today, _todayIs!.value);
    _today = now;
    sameDay(_day, old) ? _select(now) : setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final today = AppScope.read(context).today;
    if (today != _todayIs) {
      _todayIs?.removeListener(_onNewDay);
      _todayIs = today..addListener(_onNewDay);
    }
    final r = AppScope.read(context).foodSearchRequest;
    if (r != _searchRequest) {
      _searchRequest?.removeListener(_onSearchRequest);
      _searchRequest = r..addListener(_onSearchRequest);
    }
  }

  /// Search asked for from a meal on Today: open it on that day, logging at the meal's time.
  /// Focus and clear after the frame, once the shell has switched to this tab.
  void _onSearchRequest() {
    final req = _searchRequest?.value;
    if (req == null) return;
    setState(() {
      _day = req.day;
      _pendingAt = req.at;
      _fromToday = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startSearch();
      _searchRequest?.value = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    _searchFocus.addListener(
      () => setState(() {
        if (_searchFocus.hasFocus) _away = false; // back in the box: the results return
      }),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNow());
  }

  @override
  void dispose() {
    _searchRequest?.removeListener(_onSearchRequest);
    _todayIs?.removeListener(_onNewDay);
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Opens on the current hour, not at midnight. The hour list is lazy, so the current hour
  /// may not exist yet: jump to an estimate (every hour is at least ~52 px tall), let it
  /// build, then line it up exactly.
  void _scrollToNow([int attempt = 0]) {
    if (!mounted) return;
    final c = _nowKey.currentContext;
    if (c != null) {
      Scrollable.ensureVisible(c, alignment: 0.25, duration: Duration.zero);
      return;
    }
    if (attempt >= 3 || !_scroll.hasClients) return;
    final p = _scroll.position;
    _scroll.jumpTo((DateTime.now().hour * 52.0).clamp(p.minScrollExtent, p.maxScrollExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNow(attempt + 1));
  }

  void _select(DateTime d) {
    setState(() {
      _day = startOfDay(d);
      _pendingAt = null; // it was an hour of the day being left
      _fromToday = false;
      _openGaps.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNow());
  }

  DateTime _atHour(int hour) => DateTime(
    _day.year,
    _day.month,
    _day.day,
    hour,
    hour == DateTime.now().hour && sameDay(_day, DateTime.now()) ? DateTime.now().minute : 0,
  );

  Future<void> _addAtHour(int hour) async {
    final at = _atHour(hour);
    final choice = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (c) => _AddAtSheet(at: at),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'search':
        setState(() {
          _pendingAt = at;
          _fromToday = false; // asked for here, even if the last search came from Today
        });
        _startSearch();
      case 'barcode':
        PlatformCaps.hasCamera
            ? await openBarcodeScanner(context, day: _day, at: at)
            : await openBarcodeEntry(context, day: _day, at: at);
      case 'photo':
        await openSnapMeal(context, day: _day, at: at);
      case 'voice':
        await openVoiceEntry(context, day: _day, meal: MealType.suggested(at), at: at);
      case 'manual':
        await openManualEntry(context, day: _day, at: at);
    }
  }

  /// A new search. Anything left from the last one is selected, so typing replaces it.
  void _startSearch() {
    _searchFocus.requestFocus();
    _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
  }

  /// Tapping beside the results only puts the keyboard and results away; what was typed stays in
  /// the box, a tap from coming back.
  void _leaveSearch() {
    if (_search.text.trim().isEmpty) return _closeSearch();
    _searchFocus.unfocus();
    setState(() => _away = true);
  }

  void _closeSearch() {
    _search.clear();
    _searchFocus.unfocus();
    setState(() {
      _pendingAt = null;
      _fromToday = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = FT.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final gutter = width >= 840 ? S.xxl : S.lg;
    final entries = state.entriesOn(_day);
    final consumed = Nutrients.sum(entries.map((e) => e.nutrients));
    final isToday = sameDay(_day, DateTime.now());
    final nowHour = DateTime.now().hour;

    final byHour = <int, List<FoodEntry>>{};
    for (final e in entries) {
      byHour.putIfAbsent(e.consumedAt.hour, () => []).add(e);
    }
    // The whole day, midnight to 11 PM, so late-night and early-morning meals have a place.
    const first = 0, last = 23;
    final searching = !_away && (_search.text.trim().isNotEmpty || _searchFocus.hasFocus);

    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(gutter, S.lg, gutter, 0),
                  sliver: SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 820),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: BlurSwitcher(
                                    child: Align(
                                      key: ValueKey(_day),
                                      alignment: Alignment.centerLeft,
                                      child: ScreenTitle(isToday ? 'Food log' : dayTitle(_day)),
                                    ),
                                  ),
                                ),
                                if (!isToday) BackToToday(onTap: () => _select(DateTime.now())),
                                DayPickerButton(selected: _day, onSelect: _select),
                              ],
                            ),
                            const SizedBox(height: S.md),
                            DayCarousel(selected: _day, onSelect: _select),
                            const SizedBox(height: S.md),
                            _MacroBars(consumed: consumed, targets: state.targets),
                            const SizedBox(height: S.xl),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 140),
                  // All 24 hours are built up front (cheap), so the current hour exists to scroll
                  // to on open; a lazy list hadn't built it yet and the log opened at midnight.
                  sliver: SliverList.list(
                    children: [
                      for (final row in timelineRows(
                        hoursWithFood: byHour.keys.toSet(),
                        nowHour: isToday ? nowHour : null,
                        openGaps: _openGaps,
                        first: first,
                        last: last,
                      ))
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 820),
                            child: row.isGap
                                ? _GapBlock(
                                    from: row.from,
                                    to: row.to,
                                    isLast: row.to == last,
                                    onOpen: () => setState(() => _openGaps.add(row.from)),
                                  )
                                : _HourBlock(
                                    key: isToday && row.from == nowHour ? _nowKey : null,
                                    hour: row.from,
                                    entries: byHour[row.from] ?? const [],
                                    isNow: isToday && row.from == nowHour,
                                    isLast: row.from == last,
                                    onAdd: () => _addAtHour(row.from),
                                  ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Keyed layers: the results panel comes and goes between the scrim and the search bar,
          // and without keys Flutter would rebuild the bar in its place, dropping focus and the keyboard.
          if (searching)
            Positioned.fill(
              key: const ValueKey('scrim'),
              child: GestureDetector(
                onTap: _leaveSearch,
                child: ColoredBox(color: Colors.black.withValues(alpha: t.dark ? 0.6 : 0.3)),
              ),
            ),
          // Results only once something's typed: an empty search shows nothing over the log.
          if (searching && _search.text.trim().isNotEmpty)
            Positioned(
              key: const ValueKey('results'),
              left: gutter,
              right: gutter,
              top: MediaQuery.paddingOf(context).top + S.lg,
              bottom: 96 + MediaQuery.paddingOf(context).bottom,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: _SearchResults(
                    query: _search.text,
                    onPick: (p) async {
                      final at = _pendingAt, back = _fromToday;
                      final state = AppScope.read(context);
                      _searchFocus.unfocus();
                      final logged = await showProductSheet(context, p, day: _day, at: at);
                      // Closing the sheet without logging goes back to the same results.
                      if (logged && mounted) _closeSearch();
                      if (logged && back) state.showToday.value++;
                    },
                  ),
                ),
              ),
            ),
          Positioned(
            key: const ValueKey('searchBar'),
            left: 0,
            right: 0,
            bottom: 0,
            // The timeline fades out behind the search bar instead of showing through around it.
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [t.bg.withValues(alpha: 0), t.bg, t.bg],
                  stops: const [0, 0.4, 1],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(gutter, S.xl, gutter, S.md),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: _SearchBar(
                        controller: _search,
                        focus: _searchFocus,
                        pendingAt: _pendingAt,
                        onClose: _closeSearch,
                        onBarcode: () => PlatformCaps.hasCamera
                            ? openBarcodeScanner(context, day: _day, at: _pendingAt)
                            : openBarcodeEntry(context, day: _day, at: _pendingAt),
                        onPhoto: () => openSnapMeal(context, day: _day, at: _pendingAt),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Energy and the three macros as thin progress bars, one glance (Miller: four chunks).
class _MacroBars extends StatelessWidget {
  const _MacroBars({required this.consumed, required this.targets});
  final Nutrients consumed;
  final Nutrients targets;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    Widget bar(String label, double v, double target, Color color, {bool energy = false}) {
      final over = target > 0 && v > target * 1.1;
      final frac = target > 0 ? (v / target).clamp(0.0, 1.0) : 0.0;
      final shown = energy
          ? '${whole(Energy.toDisplay(v))} / ${whole(Energy.toDisplay(target))}'
          : '${whole(v)} / ${whole(target)}';
      return Expanded(
        child: Semantics(
          label: label,
          value: energy ? '${Energy.format(v)} of ${Energy.format(target)}' : '${whole(v)} of ${whole(target)} grams',
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: tt.labelSmall!.copyWith(color: t.textOf(color))),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  shown,
                  maxLines: 1,
                  style: tt.labelMedium!.copyWith(color: over && energy ? t.overText : t.fg, fontFeatures: tabular),
                ),
              ),
              const SizedBox(height: 6),
              TweenAnimationBuilder<double>(
                tween: Tween(end: frac),
                duration: Motion.of(context, Motion.slow),
                curve: Motion.settle,
                builder: (context, f, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: f.clamp(0, 1),
                    minHeight: 5,
                    backgroundColor: t.inset,
                    // Red is for calories; over a macro target isn't a warning.
                    color: over && energy ? t.over : color,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        bar(Energy.label, consumed.calories, targets.calories, t.calories, energy: true),
        const SizedBox(width: S.md),
        bar('Protein', consumed.protein, targets.protein, t.protein),
        const SizedBox(width: S.md),
        bar('Carbs', consumed.carbs, targets.carbs, t.carbs),
        const SizedBox(width: S.md),
        bar('Fat', consumed.fat, targets.fat, t.fat),
      ],
    );
  }
}

/// One row of the timeline: a single hour, or a run of empty hours folded into one.
typedef TimelineRow = ({int from, int to, bool isGap});

/// The timeline's rows. Hours with food and the current hour always show on their own; two or
/// more empty hours in a row fold into one gap row (unless opened), so the log isn't 24 rows
/// of empty + buttons.
List<TimelineRow> timelineRows({
  required Set<int> hoursWithFood,
  required int? nowHour,
  required Set<int> openGaps,
  int first = 0,
  int last = 23,
}) {
  bool shown(int h) => hoursWithFood.contains(h) || h == nowHour;
  final rows = <TimelineRow>[];
  var h = first;
  while (h <= last) {
    if (shown(h)) {
      rows.add((from: h, to: h, isGap: false));
      h++;
      continue;
    }
    var end = h;
    while (end + 1 <= last && !shown(end + 1)) {
      end++;
    }
    if (end == h || openGaps.contains(h)) {
      for (var i = h; i <= end; i++) {
        rows.add((from: i, to: i, isGap: false));
      }
    } else {
      rows.add((from: h, to: end, isGap: true));
    }
    h = end + 1;
  }
  return rows;
}

/// Empty hours folded into one row: "Nothing logged until 1 PM". Tap to show each hour.
class _GapBlock extends StatelessWidget {
  const _GapBlock({required this.from, required this.to, required this.isLast, required this.onOpen});

  final int from;
  final int to;
  final bool isLast;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    String fmt(int h) => DateFormat('h a').format(DateTime(2000, 1, 1, h));
    final until = to == 23 ? 'the end of the day' : fmt(to + 1);
    return SizedBox(
      height: 56,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 72,
            child: Stack(
              children: [
                Positioned(
                  left: 35,
                  top: 0,
                  bottom: isLast ? null : 0,
                  height: isLast ? 20 : null,
                  child: Container(width: 1, color: t.border),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(color: t.inset, borderRadius: BorderRadius.circular(6)),
                      child: Text(fmt(from), style: tt.labelMedium!.copyWith(fontFeatures: tabular)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Align(
              alignment: Alignment.topLeft,
              child: Squishy(
                onTap: onOpen,
                feel: PressFeel.normal,
                semanticLabel: 'Show ${fmt(from)} to ${fmt(to)}',
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      const SizedBox(width: S.sm),
                      Flexible(
                        child: Text(
                          'Nothing logged until $until',
                          style: tt.bodyMedium!.copyWith(color: t.muted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: S.xs),
                      FIcon(Symbols.unfold_more, size: 18, color: t.muted),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HourBlock extends StatelessWidget {
  const _HourBlock({
    super.key,
    required this.hour,
    required this.entries,
    required this.isNow,
    required this.isLast,
    required this.onAdd,
  });

  final int hour;
  final List<FoodEntry> entries;
  final bool isNow;
  final bool isLast;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final label = DateFormat('h a').format(DateTime(2000, 1, 1, hour));
    final total = Nutrients.sum(entries.map((e) => e.nutrients));

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The rail: a thin line joining the hours.
          SizedBox(
            width: 72,
            child: Stack(
              children: [
                Positioned(
                  left: 35,
                  top: 0,
                  bottom: isLast ? null : 0,
                  height: isLast ? 20 : null,
                  child: Container(width: 1, color: t.border),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: isNow ? t.accent : t.inset,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        label,
                        style: tt.labelMedium!.copyWith(color: isNow ? t.onAccent : t.fg, fontFeatures: tabular),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: S.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      // Big hit area, small visual: the whole 48 px square adds at this hour.
                      Squishy(
                        onTap: onAdd,
                        feel: PressFeel.normal,
                        hitSlop: 4,
                        semanticLabel: 'Add food at $label',
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(color: t.inset, shape: BoxShape.circle),
                              child: Center(
                                child: FIcon(Symbols.add, size: 18, color: t.fg, weight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        // One entry already shows its own numbers: the hour total only earns
                        // its place when it adds something up.
                        child: entries.length < 2
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(right: S.xs),
                                child: Text(
                                  '${Energy.format(total.calories)}  ·  ${macroLine(total)}',
                                  textAlign: TextAlign.right,
                                  maxLines: 1,
                                  overflow: TextOverflow.fade,
                                  softWrap: false,
                                  style: tt.labelMedium!.copyWith(fontFeatures: tabular),
                                ),
                              ),
                      ),
                    ],
                  ),
                  for (final e in entries) ...[const SizedBox(height: S.sm), _LogCard(entry: e)],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LogCard extends StatelessWidget {
  const _LogCard({required this.entry});
  final FoodEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final n = entry.nutrients;
    final grams = entry.grams;
    const radius = 18.0;
    // Two short lines instead of one long one, so nothing is cut off on a phone.
    final detail = [
      Energy.format(n.calories),
      if (grams != null) '${whole(grams)} ${entry.unit == 'ml' ? 'ml' : 'g'}' else entry.portionDescription,
    ].join('  ·  ');
    // On the narrowest phones the food's name needs the room more than an icon does.
    final narrow = MediaQuery.sizeOf(context).width < 360;

    return Material(
      color: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: BorderSide(color: t.border),
      ),
      clipBehavior: Clip.antiAlias,
      // A frequently used row: a quick ink tint, no squash.
      child: InkWell(
        onTap: () => showEditEntrySheet(context, entry),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(S.md, S.md, S.sm, S.md),
          child: Row(
            children: [
              // 12-hour like the hour labels and every other time in the app: "1:08" over a small "PM".
              SizedBox(
                width: 40,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      DateFormat('h:mm').format(entry.consumedAt),
                      style: tt.labelMedium!.copyWith(fontFeatures: tabular),
                    ),
                    Text(DateFormat('a').format(entry.consumedAt), style: tt.labelSmall),
                  ],
                ),
              ),
              if (!narrow) ...[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: t.inset,
                    // Nested radius: card radius minus its 12 px padding.
                    borderRadius: BorderRadius.circular(S.inner(radius, S.md) + 4),
                  ),
                  child: Center(
                    child: FIcon(mealIcon(entry.meal), size: 20, color: t.fg, weight: FontWeight.w500),
                  ),
                ),
                const SizedBox(width: S.md),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(entry.name, style: tt.bodyLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                        ),
                        if (entry.trust != null) ...[const SizedBox(width: 4), TrustTag(entry.trust!, compact: true)],
                      ],
                    ),
                    Text(
                      detail,
                      style: tt.bodySmall!.copyWith(fontFeatures: tabular),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      macroLine(n),
                      style: tt.labelSmall!.copyWith(color: t.muted, fontFeatures: tabular),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              // The card itself opens the editor, like the rows on Today: no pencil needed.
              if (entry.healthScore case final score?)
                ScoreBadge(
                  score.score,
                  size: 12,
                  onTap: () => showScoreSheet(context, name: entry.name, score: score, entry: entry),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddAtSheet extends StatelessWidget {
  const _AddAtSheet({required this.at});
  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    Widget option(String value, IconData icon, String label) => FRow(
      leading: FIcon(icon, color: t.fg, weight: FontWeight.w500),
      label: label,
      onTap: () => Navigator.pop(context, value),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(S.lg, 0, S.lg, S.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenTitle('Add at ${clockTime(at)}', style: tt.headlineSmall),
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
              PlatformCaps.isPhone
                  ? option('voice', Symbols.mic, 'Voice entry')
                  : option('voice', Symbols.chat, 'Describe your meal'),
              option('manual', Symbols.edit_note, 'Manual entry'),
            ],
          ),
        ],
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({
    required this.controller,
    required this.focus,
    required this.pendingAt,
    required this.onClose,
    required this.onBarcode,
    required this.onPhoto,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final DateTime? pendingAt;
  final VoidCallback onClose;
  final VoidCallback onBarcode;
  final VoidCallback onPhoto;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final hint = pendingAt == null ? 'Search for a food' : 'Search · logs at ${clockTime(pendingAt!)}';
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 56,
            decoration: BoxDecoration(
              color: t.raised,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: t.border),
            ),
            child: Row(
              children: [
                const SizedBox(width: S.lg),
                FIcon(Symbols.search, color: t.muted, weight: FontWeight.w500),
                const SizedBox(width: S.sm),
                Expanded(
                  child: CallbackShortcuts(
                    bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClose},
                    child: TextField(
                      controller: controller,
                      focusNode: focus,
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: hint,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                  ),
                ),
                BlurSwitcher(
                  child: controller.text.isEmpty
                      ? IconButton(
                          key: const ValueKey('barcode'),
                          tooltip: PlatformCaps.hasCamera ? 'Scan barcode' : 'Enter barcode',
                          onPressed: onBarcode,
                          icon: FIcon(Symbols.barcode_scanner, color: t.fg, weight: FontWeight.w500),
                        )
                      : IconButton(
                          key: const ValueKey('clear'),
                          tooltip: 'Clear search',
                          onPressed: onClose,
                          icon: FIcon(Symbols.close, color: t.fg, weight: FontWeight.w500),
                        ),
                ),
                const SizedBox(width: S.xs),
              ],
            ),
          ),
        ),
        const SizedBox(width: S.sm),
        Squishy(
          onTap: onPhoto,
          feel: PressFeel.bold,
          semanticLabel: PlatformCaps.hasCamera ? 'Snap meal' : 'Photo estimate',
          child: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: t.raised,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: t.border),
            ),
            child: Center(
              child: FIcon(Symbols.photo_camera, color: t.fg, weight: FontWeight.w500),
            ),
          ),
        ),
      ],
    );
  }
}

/// Local matches appear instantly (Doherty threshold); Open Food Facts results follow after a
/// short pause in typing.
class _SearchResults extends StatefulWidget {
  const _SearchResults({required this.query, required this.onPick});
  final String query;
  final ValueChanged<FoodProduct> onPick;

  @override
  State<_SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends State<_SearchResults> {
  static final _off = OpenFoodFactsService();
  Timer? _debounce;
  List<FoodProduct> _online = const [];
  bool _loading = false;
  String? _error;
  String _lastQuery = '';

  @override
  void didUpdateWidget(_SearchResults old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _schedule();
  }

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule({Duration wait = const Duration(milliseconds: 450)}) {
    _debounce?.cancel();
    final q = widget.query.trim();
    if (q.length < 2) {
      setState(() {
        _online = const [];
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() => _loading = true);
    _debounce = Timer(wait, () async {
      _lastQuery = q;
      try {
        final r = await _off.search(q);
        if (mounted && _lastQuery == q) {
          setState(() {
            _online = [
              // Word starts first; otherwise in the order Open Food Facts ranked them.
              for (final weak in const [false, true])
                for (final p in r)
                  if ((matchRank('${p.name} ${p.brand ?? ''}', q.toLowerCase()) != 0) == weak) p,
            ];
            _loading = false;
            _error = null;
          });
        }
      } on FoodLookupException catch (e) {
        if (mounted && _lastQuery == q) {
          setState(() {
            _online = const [];
            _loading = false;
            _error = e.message;
          });
        }
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  /// My Foods and foods logged before that match what's typed, each once: words starting that
  /// way, or failing that anywhere, most recent first. Kept short so they don't crowd the results.
  static const _maxRecent = 4;
  List<(int, FoodProduct)> _local(AppState state, String q) {
    if (q.isEmpty) return const [];
    final out = <(int, FoodProduct)>[];
    final seen = <String>{};
    int? rank(String name, String? brand) => matchRank('$name ${brand ?? ''}', q);
    for (final f in state.customFoodsByRecent) {
      if (rank(f.name, f.brand) case final r? when seen.add(f.name.toLowerCase())) {
        out.add((r, FoodProduct.fromCustomFood(f)));
      }
    }
    final recent = [...state.entries]..sort((a, b) => b.consumedAt.compareTo(a.consumedAt));
    for (final e in recent) {
      final r = rank(e.name, e.brand);
      if (r == null || e.quantity <= 0 || !seen.add(e.name.toLowerCase())) continue;
      final per = e.nutrients * (1 / e.quantity);
      final byAmount = e.unit == 'g' || e.unit == 'ml';
      out.add((
        r,
        FoodProduct(
          barcode: e.barcode ?? 'recent-${e.id}',
          name: e.name,
          brand: e.brand,
          servingDescription: byAmount ? null : e.unit,
          servingGrams: byAmount ? null : (e.grams == null ? null : e.grams! / e.quantity),
          per100g: byAmount ? per * 100 : null,
          perServingReported: byAmount ? null : per,
          source: e.source,
          trust: e.trust,
          liquid: e.unit == 'ml',
        ),
      ));
    }
    // Mid-word matches ("egg" in "Veggie") only when there's nothing better of yours.
    final best = out.where((p) => p.$1 == 0);
    return (best.isEmpty ? out : best).take(_maxRecent).toList();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final q = widget.query.trim().toLowerCase();
    final ranked = _local(state, q);
    final local = [for (final (_, p) in ranked) p];
    // Built-in everyday foods, minus any you've already got under the same name.
    final common = [
      for (final p in searchCommonFoods(q))
        if (!local.any((l) => l.name.toLowerCase() == p.name.toLowerCase())) p,
    ];

    final yours = [
      if (local.isNotEmpty) ...[
        const SectionLabel('Recently added'),
        for (final p in local) _ResultRow(product: p, onTap: () => widget.onPick(p)),
        const SizedBox(height: S.md),
      ],
    ];
    // Yours come first, unless they only match mid-word: "egg" means eggs, not a veggie burrito.
    final yoursFirst = common.isEmpty || ranked.any((r) => r.$1 == 0);

    final children = <Widget>[
      if (yoursFirst) ...yours,
      if (common.isNotEmpty) ...[
        const SectionLabel('Common foods'),
        for (final p in common) _ResultRow(product: p, onTap: () => widget.onPick(p)),
        const SizedBox(height: S.md),
      ],
      if (!yoursFirst) ...yours,
      if (q.length >= 2) ...[
        const SectionLabel('Packaged foods · Open Food Facts'),
        if (_loading)
          for (var i = 0; i < 3; i++) const _SkeletonRow()
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.all(S.md),
            child: Row(
              children: [
                Expanded(
                  child: Text(_error!, style: tt.bodyMedium!.copyWith(color: t.muted)),
                ),
                const SizedBox(width: S.sm),
                OutlinedButton(
                  onPressed: () => _schedule(wait: Duration.zero),
                  child: const Text('Retry'),
                ),
              ],
            ),
          )
        else if (_online.isEmpty)
          Padding(
            padding: const EdgeInsets.all(S.md),
            child: Text(
              common.isEmpty && local.isEmpty
                  ? 'No matches. Try a simpler name, scan the barcode, or add it with Manual entry.'
                  : 'No packaged matches.',
              style: tt.bodyMedium!.copyWith(color: t.muted),
            ),
          )
        else
          for (final p in _online) _ResultRow(product: p, onTap: () => widget.onPick(p)),
      ],
    ];
    if (children.isEmpty) return const SizedBox.shrink();

    return Rise(
      distance: 14,
      child: Container(
        constraints: const BoxConstraints(maxHeight: 560),
        decoration: BoxDecoration(
          color: t.raised,
          borderRadius: BorderRadius.circular(S.radiusCard),
          border: Border.all(color: t.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(S.sm, S.lg, S.sm, S.sm),
          children: children,
        ),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.product, required this.onTap});
  final FoodProduct product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final serving = product.perServing;
    final per = serving != null
        ? '${Energy.format(serving.calories)} per ${product.servingLabel}'
        : product.per100g != null
        ? '${Energy.format(product.per100g!.calories)} per 100 ${product.amountUnit}'
        : '';
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: S.sm, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(product.name, style: tt.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    [?product.brand, per].where((s) => s.isNotEmpty).join(' · '),
                    style: tt.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (product.trust != null) ...[const SizedBox(width: S.sm), TrustTag(product.trust!)],
            const SizedBox(width: S.xs),
            FIcon(Symbols.chevron_right, color: t.muted, size: 20),
          ],
        ),
      ),
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow();

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(color: t.inset, borderRadius: BorderRadius.circular(6)),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: S.sm, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [bar(180, 14), const SizedBox(height: 6), bar(120, 10)],
      ),
    );
  }
}
