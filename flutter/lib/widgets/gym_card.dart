import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../data/app_state.dart';
import '../design/motion.dart';
import '../design/tokens.dart';
import '../models/gym.dart';
import '../models/util.dart';
import 'common.dart';

/// Today's training. One tap on a type logs it, one more says how long; the pencil has the rest.
class GymCard extends StatefulWidget {
  const GymCard({super.key, required this.day});
  final DateTime day;

  @override
  State<GymCard> createState() => _GymCardState();
}

class _GymCardState extends State<GymCard> {
  /// The session just logged with one tap, while its length is still being asked.
  String? _askLength;

  static const _lengths = [30, 45, 60, 90];

  @override
  void didUpdateWidget(GymCard old) {
    super.didUpdateWidget(old);
    if (old.day != widget.day) _askLength = null;
  }

  @override
  Widget build(BuildContext context) {
    final day = widget.day;
    final state = AppScope.of(context);
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final sessions = state.gymOn(day);
    final asking = sessions.where((s) => s.id == _askLength && s.minutes == null).firstOrNull;
    final isToday = sameDay(day, DateTime.now());
    // The week this day is in, Monday to Sunday: which days had training.
    final monday = weekStart(day);
    final week = [for (var i = 0; i < 7; i++) state.gymOn(addDays(monday, i)).length];

    void quickLog(TrainingType type) {
      final now = DateTime.now();
      // A past day logs at a plain 6 PM; today logs now.
      final at = isToday ? now : DateTime(day.year, day.month, day.day, 18);
      final added = state.logGym(type, at);
      setState(() => _askLength = added.id);
      showToast(context, '${type.label} logged', actionLabel: 'Undo', onAction: () => state.removeGym(added.id));
    }

    return FCard(
      padding: const EdgeInsets.all(S.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // The week's dots need the room more than the icon does on the narrowest phones.
              if (MediaQuery.sizeOf(context).width >= 360) ...[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: t.inset,
                    borderRadius: BorderRadius.circular(S.inner(S.radiusCard, S.xl) + 8),
                  ),
                  child: Center(
                    child: FIcon(Symbols.fitness_center, size: 24, color: t.fg, weight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: S.lg),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Workouts', style: tt.titleMedium),
                    BlurSwitcher(
                      child: Align(
                        key: ValueKey(sessions.length),
                        alignment: Alignment.centerLeft,
                        child: Text(
                          sessions.isEmpty
                              ? (isToday ? 'Not trained yet today' : 'Rest day')
                              : sessions.length == 1
                              ? (isToday ? 'Trained today' : 'Trained')
                              : '${sessions.length} workouts${isToday ? ' today' : ''}',
                          style: tt.bodySmall,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _WeekDots(perDay: week, goal: state.gymGoal, selected: day.weekday - 1),
            ],
          ),
          // The new row eases in, so the cards below slide down instead of jumping.
          AnimatedSize(
            duration: Motion.of(context, Motion.base),
            // Already on screen and resizing: ease-in-out, no overshoot that would clip.
            curve: Motion.standard,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in sessions) ...[
                  const SizedBox(height: S.sm),
                  Row(
                    children: [
                      FIcon(Symbols.check, size: 18, color: t.fg, weight: FontWeight.w600),
                      const SizedBox(width: S.sm),
                      Expanded(
                        child: Text(s.summary, style: tt.bodyMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      Transform.translate(
                        offset: const Offset(12, 0),
                        child: IconButton(
                          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
                          padding: EdgeInsets.zero,
                          tooltip: 'Edit ${s.type.label}',
                          onPressed: () => showGymSheet(context, day: day, session: s),
                          icon: FIcon(Symbols.edit, size: 20, color: t.muted, weight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ],
                if (asking != null) ...[
                  const SizedBox(height: S.sm),
                  Text('How long was it?', style: tt.labelMedium),
                  const SizedBox(height: S.sm),
                  Row(
                    children: [
                      for (final (i, m) in _lengths.indexed) ...[
                        if (i > 0) const SizedBox(width: 6),
                        Expanded(
                          child: _Choice(
                            label: '$m min',
                            semanticLabel: '$m minutes',
                            onTap: () => state.logGym(
                              asking.type,
                              asking.at,
                              minutes: m,
                              note: asking.note,
                              replaceId: asking.id,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: S.lg),
          // The five types are the choice; adding details is a quieter, secondary action.
          Row(
            children: [
              Expanded(child: Text(sessions.isEmpty ? 'What did you train?' : 'Add another', style: tt.labelMedium)),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 44),
                  padding: const EdgeInsets.only(left: 12),
                  alignment: Alignment.centerRight,
                  foregroundColor: t.muted,
                  textStyle: tt.labelMedium,
                ),
                onPressed: () => showGymSheet(context, day: day),
                child: const Text('Add details'),
              ),
            ],
          ),
          const SizedBox(height: S.xs),
          // One row of equal buttons: five choices read as one set, and none wraps alone.
          Row(
            children: [
              for (final (i, type) in TrainingType.values.indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _Choice(label: type.label, semanticLabel: 'Log ${type.label}', onTap: () => quickLog(type)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// One of a row of equal buttons.
class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.semanticLabel, required this.onTap, this.selected});
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  /// Null when every button is an action of its own; in the sheet, one type is the chosen one.
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final selected = this.selected ?? false;
    return Squishy(
      onTap: onTap,
      semanticLabel: semanticLabel,
      selected: this.selected,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? t.inset : t.raised,
          borderRadius: BorderRadius.circular(S.radiusControl),
          // Selected: a ring in the text colour, not a white fill, so Save stays the one
          // bright slab on the sheet.
          border: Border.all(color: selected ? t.fg.withValues(alpha: 0.9) : t.border, width: selected ? 1.5 : 1),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: tt.labelLarge!.copyWith(color: selected || this.selected == null ? t.fg : t.muted),
            maxLines: 1,
          ),
        ),
      ),
    );
  }
}

/// Log or edit a session: what you trained, for how long, and a note.
Future<void> showGymSheet(BuildContext context, {required DateTime day, GymSession? session}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (_) => _GymSheet(day: startOfDay(day), session: session),
  );
}

class _GymSheet extends StatefulWidget {
  const _GymSheet({required this.day, this.session});
  final DateTime day;
  final GymSession? session;

  @override
  State<_GymSheet> createState() => _GymSheetState();
}

class _GymSheetState extends State<_GymSheet> {
  late TrainingType _type = widget.session?.type ?? TrainingType.push;
  late double? _minutes = widget.session?.minutes?.toDouble();

  /// A past day starts at a plain 6 PM; today at now.
  late DateTime _at =
      widget.session?.at ??
      (sameDay(widget.day, DateTime.now())
          ? DateTime.now()
          : DateTime(widget.day.year, widget.day.month, widget.day.day, 18));
  late final _note = TextEditingController(text: widget.session?.note ?? '');

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final state = AppScope.read(context);
    final s = widget.session;
    final saved = state.logGym(_type, _at, minutes: _minutes?.round(), note: _note.text, replaceId: s?.id);
    Navigator.pop(context);
    s == null
        ? showToast(context, '${_type.label} logged', actionLabel: 'Undo', onAction: () => state.removeGym(saved.id))
        : showToast(context, 'Workout updated');
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (picked != null && mounted) {
      setState(() => _at = DateTime(_at.year, _at.month, _at.day, picked.hour, picked.minute));
    }
  }

  void _delete() {
    final state = AppScope.read(context);
    final removed = state.removeGym(widget.session!.id);
    Navigator.pop(context);
    if (removed != null) {
      showToast(context, 'Workout removed', actionLabel: 'Undo', onAction: () => state.restoreGym(removed));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final isToday = sameDay(widget.day, DateTime.now());

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(S.lg, 0, S.lg, S.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScreenTitle(widget.session == null ? 'Log workout' : 'Edit workout', style: tt.headlineSmall),
            const SizedBox(height: S.xs),
            Text(isToday ? 'Today' : DateFormat('EEEE d MMMM').format(widget.day), style: tt.bodyMedium),
            const SizedBox(height: S.lg),
            Row(
              children: [
                for (final (i, type) in TrainingType.values.indexed) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    child: _Choice(
                      label: type.label,
                      semanticLabel: type.label,
                      selected: _type == type,
                      onTap: () => setState(() => _type = type),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: S.sm),
            BlurSwitcher(
              child: Align(
                key: ValueKey(_type),
                alignment: Alignment.centerLeft,
                child: Text(_type.detail, style: tt.bodySmall),
              ),
            ),
            const SizedBox(height: S.lg),
            FGroup(
              children: [
                FRow(
                  label: 'Time',
                  onTap: _pickTime,
                  trailing: Text(clockTime(_at), style: tt.bodyLarge!.copyWith(fontWeight: FontWeight.w600)),
                ),
                FRow(
                  label: 'Duration',
                  sub: 'Optional',
                  trailing: NumberInput(
                    label: 'Duration',
                    value: _minutes,
                    unit: 'min',
                    maxDigits: 0,
                    hint: '–',
                    onChanged: (v) => setState(() => _minutes = v),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(S.lg, S.xs, S.lg, S.md),
                  child: TextField(
                    controller: _note,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: 'Note',
                      hintText: _type == TrainingType.sport
                          ? 'e.g. Basketball'
                          : _type == TrainingType.cardio
                          ? 'e.g. 5 km run'
                          : 'How did it go?',
                    ),
                    onSubmitted: (_) => _save(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: S.xl),
            FilledButton(onPressed: _save, child: const Text('Save')),
            if (widget.session != null) ...[
              const SizedBox(height: S.sm),
              TextButton(
                onPressed: _delete,
                child: Text('Remove this workout', style: TextStyle(color: t.overText)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Monday to Sunday of the shown day's week: a filled dot for each day with training, the
/// shown day ringed. It starts empty each Monday, so the weekly reset is visible.
class _WeekDots extends StatelessWidget {
  const _WeekDots({required this.perDay, required this.selected, this.goal});

  /// Workouts on each day.
  final List<int> perDay;

  /// Workouts wanted in a week, when one is set.
  final int? goal;

  /// 0 = Monday.
  final int selected;

  static const _letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  static const _names = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final trained = [for (final n in perDay) n > 0];
    final days = trained.where((d) => d).length;
    final total = perDay.fold<int>(0, (a, n) => a + n);
    final line = goal == null ? '$days ${days == 1 ? 'day' : 'days'} this week' : '$total of $goal this week';
    return Semantics(
      label: 'This week',
      value:
          '${goal == null ? '' : '$total of $goal workouts, '}$days of 7 days trained'
          '${days == 0 ? '' : ': ${[for (var i = 0; i < 7; i++)
                  if (trained[i]) _names[i]].join(', ')}'}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 7; i++)
                Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
                  child: Column(
                    children: [
                      Text(
                        _letters[i],
                        style: tt.labelSmall!.copyWith(
                          color: i == selected ? t.fg : t.muted,
                          fontWeight: i == selected ? FontWeight.w700 : null,
                        ),
                      ),
                      const SizedBox(height: 4),
                      AnimatedContainer(
                        duration: Motion.of(context, Motion.base),
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: trained[i] ? t.fg : t.inset,
                          border: i == selected && !trained[i] ? Border.all(color: t.muted, width: 1.5) : null,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(line, style: tt.labelSmall!.copyWith(fontFeatures: tabular)),
        ],
      ),
    );
  }
}
