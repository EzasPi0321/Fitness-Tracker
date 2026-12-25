import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/app_state.dart';
import '../../design/motion.dart';
import '../../design/smooth_scroll.dart';
import '../../design/tokens.dart';
import '../../models/food.dart';
import '../../models/nutrients.dart';
import '../../models/util.dart';
import '../../services/health_service.dart';
import '../../services/platform_caps.dart';
import '../../widgets/score.dart';
import '../../widgets/common.dart';
import '../../widgets/rings.dart';
import '../../models/health_score.dart';
import '../../models/sleep.dart';
import '../../widgets/gym_card.dart';
import '../../widgets/sleep_card.dart';
import '../../widgets/steps_card.dart';
import '../../widgets/backup.dart';
import '../../widgets/update_banner.dart';
import '../../widgets/water_card.dart';
import 'add_menu.dart';
import 'edit_entry_sheet.dart';

class TodayScreen extends StatefulWidget {
  const TodayScreen({super.key});

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  DateTime _day = startOfDay(DateTime.now());
  final _scroll = SmoothScrollController();
  double _active = 0;
  List<WorkoutSummary> _workouts = const [];
  int? _steps;
  SleepNight? _sleep;
  final _collapsed = <MealType>{};
  String? _loadedKey;
  ValueNotifier<int>? _refresh;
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
    final state = AppScope.read(context);
    if (_refresh != state.healthRefresh) {
      _refresh?.removeListener(_forceLoad);
      _refresh = state.healthRefresh..addListener(_forceLoad);
    }
    if (_todayIs != state.today) {
      _todayIs?.removeListener(_onNewDay);
      _todayIs = state.today..addListener(_onNewDay);
    }
    // Rebuilds happen on every change (adding water, logging food); only re-read health data
    // when the day or the connection changed.
    final key = '${_day.millisecondsSinceEpoch}-${state.healthEnabled}-${state.isSample}';
    if (key != _loadedKey) {
      _loadedKey = key;
      _loadHealth();
    }
  }

  void _forceLoad() => _loadHealth();

  @override
  void dispose() {
    _refresh?.removeListener(_forceLoad);
    _todayIs?.removeListener(_onNewDay);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadHealth() async {
    final state = AppScope.read(context);
    if (!state.healthEnabled || !state.health.isSupported) {
      // No health store: sample data still shows example steps on the desktop preview.
      final sample = state.isSample ? state.sampleSteps[startOfDay(_day)] : null;
      if (_active != 0 || _workouts.isNotEmpty || _steps != sample || _sleep != null) {
        setState(() {
          _active = 0;
          _workouts = const [];
          _steps = sample;
          _sleep = null;
        });
      }
      return;
    }
    final day = _day;
    final active = await state.health.activeEnergy(day);
    final workouts = await state.health.workouts(day);
    final steps = await state.health.steps(day);
    final nights = await state.health.sleep(day, addDays(day, 1));
    if (mounted && day == _day) {
      setState(() {
        _active = active;
        _workouts = workouts;
        _steps = steps;
        _sleep = nightsByDay(nights)[day];
      });
    }
  }

  void _select(DateTime d) {
    setState(() => _day = startOfDay(d));
    _loadHealth();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final isToday = sameDay(_day, DateTime.now());
    final entries = state.entriesOn(_day);
    final consumed = Nutrients.sum(entries.map((e) => e.nutrients));
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 1000;
    // Steps need a phone health store (or sample data on the preview).
    final canConnect = state.health.isSupported && !state.healthEnabled;
    // Without a health store (iPhone, web, Windows), steps are typed in, or on iPhone come from
    // the Shortcuts link. On a desktop, the preview's sample data brings its own example steps.
    final onPhone = PlatformCaps.isPhone || PlatformCaps.isMobileWeb;
    final manualSteps = PlatformCaps.hideHealth && (onPhone || !state.isSample);
    final steps = manualSteps ? state.loggedSteps[startOfDay(_day)] : _steps;
    final showSteps = steps != null || state.health.isSupported || manualSteps;
    final stepsCard = StepsCard(steps: steps, canConnect: canConnect, day: _day, manual: manualSteps);
    final sleepCard = SleepCard(day: _day, healthNight: _sleep, canConnect: canConnect);

    final summary = _SummaryCard(
      consumed: consumed,
      targets: state.targets,
      active: _active,
      showActive: state.healthEnabled && state.health.isSupported,
      includeActive: state.healthEnabled && state.addActiveEnergy,
      pulse: state.logPulse,
      foodScore: averageScore(entries),
    );

    final meals = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, meal) in MealType.values.indexed) ...[
          if (i > 0) const SizedBox(height: S.md),
          Rise(
            delay: Duration(milliseconds: 60 + 30 * i),
            child: _MealCard(
              meal: meal,
              entries: entries.where((e) => e.meal == meal).toList(),
              collapsed: _collapsed.contains(meal),
              onToggle: () =>
                  setState(() => _collapsed.contains(meal) ? _collapsed.remove(meal) : _collapsed.add(meal)),
              onAdd: () => showMealAddSheet(context, day: _day, meal: meal),
            ),
          ),
        ],
        if (_workouts.isNotEmpty) ...[
          const SizedBox(height: S.xl),
          FGroup(
            label: 'Workouts from ${state.health.storeName}',
            children: [
              for (final w in _workouts)
                FRow(
                  leading: FIcon(Symbols.fitness_center, color: t.fg),
                  label: w.name,
                  sub: '${clockTime(w.start)} · ${w.duration.inMinutes} min',
                  trailing: w.activeCalories == null
                      ? null
                      : Text(
                          Energy.format(w.activeCalories!),
                          style: tt.titleSmall!.copyWith(color: t.warnText, fontFeatures: tabular),
                        ),
                ),
            ],
          ),
        ],
      ],
    );

    return Scaffold(
      body: Stack(
        children: [
          RefreshIndicator(
            // Pull down to read steps and workouts again.
            onRefresh: _loadHealth,
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverSafeArea(
                  bottom: false,
                  sliver: SliverPadding(
                    padding: EdgeInsets.fromLTRB(_gutter(width), S.lg, _gutter(width), 0),
                    sliver: SliverToBoxAdapter(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1100),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const UpdateBanner(),
                              const BackupBanner(),
                              if (state.isSample) const _SampleBanner(),
                              Row(
                                children: [
                                  Expanded(
                                    child: BlurSwitcher(
                                      child: Align(
                                        key: ValueKey(_day),
                                        alignment: Alignment.centerLeft,
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            if (isToday)
                                              Text(
                                                nameAndDate(DateTime.now(), state.profile?.firstName ?? ''),
                                                style: tt.titleMedium!.copyWith(color: t.muted),
                                              ),
                                            ScreenTitle(dayTitle(_day)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (!isToday) BackToToday(onTap: () => _select(DateTime.now())),
                                  DayPickerButton(selected: _day, onSelect: _select),
                                ],
                              ),
                              const SizedBox(height: S.md),
                              DayCarousel(selected: _day, onSelect: _select),
                              const SizedBox(height: S.lg),
                              if (wide)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(
                                      width: 380,
                                      child: Column(
                                        children: [
                                          Rise(child: summary),
                                          const SizedBox(height: S.lg),
                                          Rise(
                                            delay: const Duration(milliseconds: 40),
                                            child: WaterCard(day: _day),
                                          ),
                                          const SizedBox(height: S.lg),
                                          Rise(
                                            delay: const Duration(milliseconds: 50),
                                            child: GymCard(day: _day),
                                          ),
                                          if (showSteps) ...[
                                            const SizedBox(height: S.lg),
                                            Rise(delay: const Duration(milliseconds: 60), child: stepsCard),
                                          ],
                                          const SizedBox(height: S.lg),
                                          Rise(delay: const Duration(milliseconds: 80), child: sleepCard),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: S.xl),
                                    Expanded(child: meals),
                                  ],
                                )
                              else ...[
                                Rise(child: summary),
                                // What was eaten explains the number above it, so it comes next.
                                const SizedBox(height: S.xl),
                                meals,
                                const SizedBox(height: S.xl),
                                Rise(
                                  delay: const Duration(milliseconds: 40),
                                  child: WaterCard(day: _day),
                                ),
                                const SizedBox(height: S.lg),
                                Rise(
                                  delay: const Duration(milliseconds: 50),
                                  child: GymCard(day: _day),
                                ),
                                if (showSteps) ...[
                                  const SizedBox(height: S.lg),
                                  Rise(delay: const Duration(milliseconds: 60), child: stepsCard),
                                ],
                                const SizedBox(height: S.lg),
                                Rise(delay: const Duration(milliseconds: 80), child: sleepCard),
                              ],
                              const SizedBox(height: S.xxl),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

double _gutter(double width) => width >= 840 ? S.xxl : S.lg;

class _SampleBanner extends StatelessWidget {
  const _SampleBanner();

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final stacked = MediaQuery.sizeOf(context).width / MediaQuery.textScalerOf(context).scale(1) < 340;
    final note = PlatformCaps.hasCamera ? '' : ' Barcode scanning and meal photos need the phone app.';
    return Padding(
      padding: const EdgeInsets.only(bottom: S.lg),
      child: Container(
        padding: const EdgeInsets.fromLTRB(S.lg, S.sm, S.sm, S.sm),
        decoration: BoxDecoration(
          // A plain card: amber stays on the icon, so a demo notice never outranks the data.
          color: t.surface,
          borderRadius: BorderRadius.circular(S.radiusControl),
          border: Border.all(color: t.border),
        ),
        child: Flex(
          // Large text on a narrow phone: the button goes under the sentence.
          direction: stacked ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: stacked ? CrossAxisAlignment.end : CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              flex: stacked ? 0 : 1,
              child: Row(
                children: [
                  FIcon(Symbols.info, size: 18, color: t.warn, weight: FontWeight.w500),
                  const SizedBox(width: S.sm),
                  Expanded(child: Text('You’re looking at sample data.$note', style: tt.bodyMedium)),
                ],
              ),
            ),
            TextButton(onPressed: () => AppScope.read(context).startFresh(), child: const Text('Start my plan')),
          ],
        ),
      ),
    );
  }
}

/// Shown while another day is open.
class BackToToday extends StatelessWidget {
  const BackToToday({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onTap,
    // Short where the day's own name needs the room.
    child: Text(MediaQuery.sizeOf(context).width < 400 ? 'Today' : 'Back to today', semanticsLabel: 'Back to today'),
  );
}

/// Opens any day, for the ones the strip doesn't reach.
class DayPickerButton extends StatelessWidget {
  const DayPickerButton({super.key, required this.selected, required this.onSelect});
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Choose a day',
    onPressed: () async {
      final d = await showDatePicker(
        context: context,
        initialDate: selected,
        firstDate: DateTime(2000),
        lastDate: DateTime.now(),
      );
      if (d != null) onSelect(d);
    },
    icon: FIcon(Symbols.calendar_month, color: FT.of(context).fg, weight: FontWeight.w500),
  );
}

/// Three weeks as a swipeable strip, ending today (or just after an older day being looked at);
/// edges fade so it's clear there's more. One Tab stop: the arrow keys move between days.
class DayCarousel extends StatefulWidget {
  const DayCarousel({super.key, required this.selected, required this.onSelect});
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;

  @override
  State<DayCarousel> createState() => _DayCarouselState();
}

class _DayCarouselState extends State<DayCarousel> {
  static const _days = 21;
  final _scroll = ScrollController();
  bool _focused = false;
  double _dayWidth = 56;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The day at the right-hand end.
  DateTime get _end {
    final today = startOfDay(DateTime.now());
    final sel = startOfDay(widget.selected);
    return sel.isAfter(addDays(today, -_days)) ? today : addDays(sel, 3);
  }

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final step = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    final next = addDays(startOfDay(widget.selected), step);
    if (!next.isAfter(startOfDay(DateTime.now()))) {
      widget.onSelect(next);
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
    return KeyEventResult.handled;
  }

  /// Keeps the chosen day on screen while the arrow keys move it.
  void _reveal() {
    if (!mounted || !_scroll.hasClients) return;
    final i = DateTime.utc(
      _end.year,
      _end.month,
      _end.day,
    ).difference(DateTime.utc(widget.selected.year, widget.selected.month, widget.selected.day)).inDays;
    final p = _scroll.position;
    final at = i * (_dayWidth + S.sm);
    if (at < p.pixels) {
      _scroll.jumpTo(at.clamp(p.minScrollExtent, p.maxScrollExtent));
    } else if (at + _dayWidth + 2 * S.xl > p.pixels + p.viewportDimension) {
      _scroll.jumpTo((at + _dayWidth + 2 * S.xl - p.viewportDimension).clamp(p.minScrollExtent, p.maxScrollExtent));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Days',
      child: Focus(
        onKeyEvent: _key,
        onFocusChange: (v) => setState(() => _focused = v),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _focused && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
                  ? t.fg
                  : Colors.transparent,
              width: 2,
            ),
          ),
          child: ExcludeFocus(
            child: SizedBox(
              // Room for the two lines of text, at whatever size they're read at.
              height: 52 + MediaQuery.textScalerOf(context).scale(40),
              child: LayoutBuilder(
                builder: (context, box) {
                  // Size the days so a whole number fit, so no day is cut off at the left edge.
                  const gap = S.sm;
                  final avail = box.maxWidth - 2 * S.xl + gap;
                  final count = (avail / (56 + gap)).floor().clamp(1, _days);
                  _dayWidth = avail / count - gap;
                  return FadeEdges(
                    inset: 0.06,
                    child: ListView.separated(
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      reverse: true, // today sits at the right edge, like a calendar strip
                      padding: const EdgeInsets.symmetric(horizontal: S.xl),
                      itemCount: _days,
                      separatorBuilder: (_, _) => const SizedBox(width: gap),
                      itemBuilder: (context, i) => _day(context, addDays(_end, -i)),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _day(BuildContext context, DateTime day) {
    final state = AppScope.of(context);
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final target = state.targets.calories;
    final isSel = sameDay(day, widget.selected);
    final kcal = state.consumedOn(day).calories;
    final progress = target > 0 ? kcal / target : 0.0;
    return Squishy(
      onTap: () => widget.onSelect(day),
      feel: PressFeel.subtle,
      selected: isSel,
      semanticLabel:
          '${DateFormat('EEEE, MMMM d').format(day)}, '
          '${kcal > 0 ? Energy.format(kcal) : 'nothing logged'}${progress > 1.1 ? ', over your goal' : ''}',
      child: ExcludeSemantics(
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.fast),
          curve: Motion.standard,
          width: _dayWidth,
          decoration: BoxDecoration(
            color: isSel ? t.raised : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: isSel ? t.border : Colors.transparent),
            boxShadow: isSel ? t.shadow : null,
          ),
          padding: const EdgeInsets.symmetric(vertical: S.sm),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                DateFormat('EEE').format(day).substring(0, 2),
                style: tt.labelMedium!.copyWith(color: isSel ? t.fg : t.muted),
              ),
              MiniRing(progress: progress, size: 28),
              Text(
                '${day.day}',
                style: tt.titleSmall!.copyWith(fontFeatures: tabular, color: isSel ? t.fg : t.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.consumed,
    required this.targets,
    required this.active,
    required this.showActive,
    required this.includeActive,
    required this.pulse,
    this.foodScore,
  });

  /// The day's food score: each food weighted by its calories.
  final int? foodScore;
  final Nutrients consumed;
  final Nutrients targets;
  final double active;
  final bool showActive;
  final bool includeActive;
  final Listenable pulse;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final budget = targets.calories + (includeActive ? active : 0);
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 400, tiny = width < 360;

    final tt = Theme.of(context).textTheme;
    final left = budget - consumed.calories;
    // The day's answer, set like the Energy row of a nutrition panel: the number, then its unit.
    final lead = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BlurSwitcher(
          child: Text(
            left >= 0 ? (Energy.isKJ ? 'Kilojoules left' : 'Calories left') : 'Over your goal',
            key: ValueKey(left >= 0),
            style: tt.bodyMedium!.copyWith(color: left >= 0 ? t.muted : t.overText),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: CountUp(
                  value: left.abs(),
                  format: (v) => whole(Energy.toDisplay(v)),
                  style: tt.displaySmall!.copyWith(
                    fontSize: tiny ? 36 : (narrow ? 48 : 56),
                    height: 1.05,
                    fontFeatures: tabular,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              Energy.label,
              style: tt.titleMedium!.copyWith(color: t.muted, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        if (showActive) ...[
          const SizedBox(height: S.xs),
          Text(
            '${whole(Energy.toDisplay(active))} ${Energy.label} active${includeActive ? ', added to your goal' : ''}',
            style: tt.bodySmall!.copyWith(fontFeatures: tabular),
          ),
        ],
      ],
    );

    return FCard(
      padding: const EdgeInsets.all(S.xl),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: lead),
              const SizedBox(width: S.lg),
              CalorieRing(
                consumed: consumed.calories,
                budget: budget,
                pulse: pulse,
                size: tiny ? 96 : (narrow ? 108 : 116),
                stroke: 8,
                showCenter: false,
                // Eaten out of the goal: what the ring is filled with.
                center: _Eaten(eaten: consumed.calories, budget: budget),
              ),
            ],
          ),
          const SizedBox(height: S.xl + S.sm),
          LayoutBuilder(
            builder: (context, c) {
              final gauges = [
                for (final m in Macro.values)
                  MacroGauge(label: m.title, consumed: consumed.of(m), target: targets.of(m), color: t.macro(m)),
                // Quality beside quantity: its own gauge, in the score's colour.
                ScoreGauge(
                  score: foodScore,
                  color: foodScore == null ? t.muted : scoreColor(t, foodScore!),
                  band: foodScore == null ? '' : ScoreBand.of(foodScore!).label,
                ),
              ];
              Widget row(Iterable<Widget> g) => Row(children: [for (final w in g) Expanded(child: w)]);
              // Two by two on the narrowest phones, where four side by side run together.
              if (c.maxWidth >= 280) return row(gauges);
              return Column(
                children: [
                  row(gauges.take(2)),
                  const SizedBox(height: S.lg),
                  row(gauges.skip(2)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MealCard extends StatelessWidget {
  const _MealCard({
    required this.meal,
    required this.entries,
    required this.collapsed,
    required this.onToggle,
    required this.onAdd,
  });

  final MealType meal;
  final List<FoodEntry> entries;
  final bool collapsed;
  final VoidCallback onToggle;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final kcal = entries.fold<double>(0, (a, e) => a + e.nutrients.calories);
    const radius = S.radiusCard - 4;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: t.border),
        boxShadow: t.shadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Squishy(
            onTap: onToggle,
            feel: PressFeel.subtle,
            hitSlop: 0,
            semanticLabel: '${meal.title}, ${Energy.format(kcal)}, ${collapsed ? 'collapsed' : 'expanded'}',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(S.lg, S.md, S.md, S.md),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: t.inset,
                      // Nested radius: card corner minus the 16 px inset, kept round enough to read as a chip.
                      borderRadius: BorderRadius.circular(S.inner(radius, S.lg).clamp(10, 12)),
                    ),
                    child: Center(
                      child: FIcon(mealIcon(meal), size: 20, color: t.fg, weight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: S.md),
                  Expanded(child: Text(meal.title, style: tt.titleMedium)),
                  Text(
                    Energy.format(kcal),
                    style: tt.bodyMedium!.copyWith(color: t.muted, fontFeatures: tabular),
                  ),
                  const SizedBox(width: S.xs),
                  AnimatedRotation(
                    turns: collapsed ? -0.25 : 0,
                    duration: Motion.of(context, Motion.fast),
                    child: FIcon(Symbols.expand_more, size: 22, color: t.muted, weight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: Motion.of(context, Motion.base),
            curve: Motion.standard,
            alignment: Alignment.topCenter,
            child: collapsed
                ? const SizedBox(width: double.infinity)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final e in entries) _EntryRow(entry: e),
                      // Every meal ends in Add: it opens all the ways to log, already set to this meal.
                      Squishy(
                        onTap: onAdd,
                        feel: PressFeel.subtle,
                        hitSlop: 0,
                        semanticLabel: 'Add to ${meal.title}',
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: S.lg, vertical: entries.isEmpty ? 14 : 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: entries.isEmpty
                                    ? Text('Nothing logged yet', style: tt.bodyMedium!.copyWith(color: t.muted))
                                    : const SizedBox.shrink(),
                              ),
                              FIcon(Symbols.add, size: 18, color: t.fg, weight: FontWeight.w600),
                              const SizedBox(width: 4),
                              Text('Add', style: tt.labelLarge!.copyWith(color: t.fg)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry});
  final FoodEntry entry;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final state = AppScope.read(context);

    // List rows are the most frequently touched thing in the app: no squash, just a quick tint.
    final row = InkWell(
      onTap: () => showEditEntrySheet(context, entry),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(S.sm, S.sm, S.lg, S.sm),
        child: Row(
          children: [
            // The food score, big enough to tap; how it was logged when there's no score.
            if (entry.healthScore case final score?)
              ScoreBadge(
                score.score,
                size: 12,
                onTap: () => showScoreSheet(context, name: entry.name, score: score, entry: entry),
              )
            else
              SizedBox(
                width: 44,
                child: Center(
                  child: FIcon(sourceIcon(entry.source), size: 18, color: t.muted, weight: FontWeight.w400),
                ),
              ),
            const SizedBox(width: S.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(entry.name, style: tt.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      if (entry.trust != null) ...[const SizedBox(width: 4), TrustTag(entry.trust!, compact: true)],
                    ],
                  ),
                  Text(
                    [?entry.brand, entry.portionDescription].join(' · '),
                    style: tt.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: S.sm),
            // At the largest text sizes the numbers shrink to leave the name half the row.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      Energy.format(entry.nutrients.calories),
                      style: tt.titleSmall!.copyWith(fontFeatures: tabular),
                    ),
                    MacroInline(entry.nutrients),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Dismissible(
      key: ValueKey(entry.id),
      direction: DismissDirection.endToStart,
      background: Container(
        color: t.overText,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: S.xl),
        child: FIcon(Symbols.delete, color: t.onAccent, weight: FontWeight.w600),
      ),
      onDismissed: (_) {
        state.deleteEntry(entry);
        showToast(context, 'Deleted ${entry.name}', actionLabel: 'Undo', onAction: () => state.restoreEntry(entry));
      },
      child: Semantics(hint: 'Double-tap to edit, swipe left to delete', child: row),
    );
  }
}

/// Inside the calorie ring: eaten, out of the goal.
class _Eaten extends StatelessWidget {
  const _Eaten({required this.eaten, required this.budget});
  final double eaten;
  final double budget;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Semantics(
      label: 'Eaten',
      value: '${Energy.format(eaten)} of ${Energy.format(budget)}',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CountUp(
            value: Energy.toDisplay(eaten),
            format: whole,
            style: tt.titleLarge!.copyWith(fontFeatures: tabular, height: 1.0),
          ),
          const SizedBox(height: 2),
          Text('of ${whole(Energy.toDisplay(budget))}', style: tt.labelSmall!.copyWith(fontFeatures: tabular)),
        ],
      ),
    );
  }
}
