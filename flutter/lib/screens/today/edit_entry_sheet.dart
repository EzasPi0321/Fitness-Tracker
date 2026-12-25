import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/app_state.dart';
import '../../design/next_field.dart';
import '../../design/tokens.dart';
import '../../models/food.dart';
import '../../models/nutrients.dart';
import '../../models/util.dart';
import '../../widgets/common.dart';

Future<void> showEditEntrySheet(BuildContext context, FoodEntry entry) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => _EditEntrySheet(entry: entry),
  );
}

class _EditEntrySheet extends StatefulWidget {
  const _EditEntrySheet({required this.entry});
  final FoodEntry entry;

  @override
  State<_EditEntrySheet> createState() => _EditEntrySheetState();
}

class _EditEntrySheetState extends State<_EditEntrySheet> {
  late double? _qty = widget.entry.quantity;
  late MealType _meal = widget.entry.meal;
  late DateTime _time = widget.entry.consumedAt;
  bool _showParts = false;

  /// Correcting the name or numbers, for the portion shown.
  bool _correcting = false;
  late final _name = TextEditingController(text: widget.entry.name);
  final _typed = <String, double?>{};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// The numbers as corrected; anything not touched follows the portion.
  Nutrients get _result {
    final n = _preview;
    if (_typed.isEmpty) return n;
    double v(String k, double was) => _typed.containsKey(k) ? _typed[k] ?? 0 : was;
    return Nutrients(
      calories: v('kcal', n.calories),
      protein: v('p', n.protein),
      carbs: v('c', n.carbs),
      fat: v('f', n.fat),
      fiber: n.fiber,
      sugar: n.sugar,
      satFat: n.satFat,
      sodium: n.sodium,
    );
  }

  double get _most => _grams || _byWeight ? maxGrams : maxServings;

  /// What the portion box shows: servings, or a weight.
  double get _shown => (_qty ?? 0) * (_byWeight ? _perServing ?? 1 : 1);

  bool get _valid =>
      (_qty ?? 0) > 0 && _shown <= _most && _name.text.trim().isNotEmpty && !_typed.values.any((v) => v == null);

  /// Logged by weight or volume rather than servings.
  bool get _grams => widget.entry.unit == 'g' || widget.entry.unit == 'ml';

  /// Grams (or ml) in one serving, when a servings entry knows its weight. Then the portion can
  /// be typed as a weight too: "175 g" instead of working out 1.4 servings.
  double? get _perServing {
    final e = widget.entry;
    if (_grams || e.grams == null || e.grams! <= 0 || e.quantity <= 0) return null;
    return e.grams! / e.quantity;
  }

  /// 'ml' when the serving is a volume ("can (375 ml)"), else 'g'.
  String get _weightUnit => widget.entry.unit.contains(' ml') ? 'ml' : 'g';

  /// Typing the portion as a weight; [_qty] stays in servings underneath.
  bool _byWeight = false;

  double get _step => _grams || _byWeight ? 5 : 0.25;

  Nutrients get _preview {
    final e = widget.entry;
    final q = _qty;
    if (q == null || q <= 0 || e.quantity <= 0) return e.nutrients;
    return e.nutrients * (q / e.quantity);
  }

  Future<void> _save() async {
    final q = _qty;
    if (q == null || !_valid) return;
    final n = _result;
    if (!await confirmBigEntry(context, n.calories) || !mounted) return;
    final e = widget.entry;
    final previous = e.consumedAt;
    e.rescale(q);
    if (_byWeight && e.grams != null) {
      // Kept as typed: the log reads "175 g", not "1.4 × 1 cup (125 g)".
      e.unit = _weightUnit;
      e.quantity = e.grams!;
    }
    e.name = _name.text.trim();
    if (_typed.isNotEmpty) {
      e.nutrients = n.sanitized;
      e.components = null; // the parts no longer add up to it
      e.trust = null; // nor do the numbers come from where they did
    }
    e.meal = _meal;
    e.consumedAt = _time;
    Navigator.pop(context);
    await AppScope.read(context).updateEntry(e, previousTime: previous);
  }

  /// Straight away, with a way back, like swiping it off the list.
  void _delete() {
    final state = AppScope.read(context);
    final e = widget.entry;
    Navigator.pop(context);
    state.deleteEntry(e);
    showToast(context, 'Deleted ${e.name}', actionLabel: 'Undo', onAction: () => state.restoreEntry(e));
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _time,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().isAfter(_time) ? DateTime.now() : _time,
    );
    if (d != null) setState(() => _time = DateTime(d.year, d.month, d.day, _time.hour, _time.minute));
  }

  Widget _number(String key, String label, double value, {bool energy = false}) => FRow(
    label: label,
    trailing: NumberInput(
      label: label,
      value: _typed.containsKey(key)
          ? (energy && _typed[key] != null ? Energy.toDisplay(_typed[key]!).roundToDouble() : _typed[key])
          : energy
          ? Energy.toDisplay(value).roundToDouble()
          : (value * 10).round() / 10,
      unit: energy ? Energy.label : 'g',
      min: 0,
      max: energy ? Energy.toDisplay(20000).roundToDouble() : maxGrams,
      maxDigits: energy ? 0 : 1,
      onChanged: (v) => setState(() => _typed[key] = v == null || !energy ? v : Energy.fromDisplay(v)),
    ),
  );

  /// The name and numbers as fields.
  List<Widget> _corrections(Nutrients n) => [
    TextField(
      controller: _name,
      textCapitalization: TextCapitalization.words,
      textInputAction: TextInputAction.next,
      onEditingComplete: nextField,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Name'),
    ),
    const SizedBox(height: S.md),
    FGroup(
      label: 'Nutrition in this portion',
      footer: widget.entry.components?.isNotEmpty ?? false
          ? const Text('Changing these removes the breakdown of what’s in it.')
          : null,
      children: [
        _number('kcal', Energy.fieldName, n.calories, energy: true),
        _number('p', 'Protein', n.protein),
        _number('c', 'Carbs', n.carbs),
        _number('f', 'Fat', n.fat),
      ],
    ),
  ];

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_time));
    if (picked != null) {
      setState(() => _time = DateTime(_time.year, _time.month, _time.day, picked.hour, picked.minute));
    }
  }

  /// What the dish is made of, folded away until asked for. Follows the portion above.
  Widget _breakdown(BuildContext context, List<FoodComponent> parts) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final e = widget.entry;
    final q = _qty;
    final k = (q == null || q <= 0 || e.quantity <= 0) ? 1.0 : q / e.quantity;
    return FGroup(
      label: 'What’s in it',
      children: [
        FRow(
          label: _showParts ? 'Hide breakdown' : 'Show breakdown',
          sub: '${parts.length} parts, estimated from the photo',
          onTap: () => setState(() => _showParts = !_showParts),
          trailing: AnimatedRotation(
            turns: _showParts ? 0.5 : 0,
            duration: const Duration(milliseconds: 200),
            child: FIcon(Symbols.expand_more, size: 22, color: t.muted),
          ),
        ),
        if (_showParts)
          for (final c in parts)
            FRow(
              label: c.name,
              sub: '${whole(c.grams * k)} g · ${macroLine(c.nutrients * k)}',
              trailing: Text(
                Energy.format(c.nutrients.calories * k),
                style: tt.bodyLarge!.copyWith(fontFeatures: tabular),
              ),
            ),
      ],
    );
  }

  /// The amount: servings, or (by weight) grams converted to servings as you type.
  Widget _portionRow(FoodEntry e) {
    final per = _perServing;
    final weight = _byWeight && per != null;
    final shown = weight ? (_qty == null ? null : (_qty! * per).roundToDouble()) : _qty;
    // A new portion works the numbers out again, over any typed in for the old one.
    void set(double? v) => setState(() {
      _qty = v == null ? null : (weight ? v / per : v);
      _typed.clear();
    });
    final step = _step;
    return FRow(
      label: weight
          ? (_weightUnit == 'ml' ? 'Millilitres' : 'Grams')
          : _grams
          ? (e.unit == 'ml' ? 'Millilitres' : 'Grams')
          : (e.unit == 'serving' ? 'Servings' : 'Servings · ${e.unit}'),
      sub: weight ? '1 serving is ${whole(per)} $_weightUnit' : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          NumberInput(
            key: ValueKey(weight),
            label: 'Portion',
            value: shown,
            maxDigits: weight ? 0 : 2,
            width: 90,
            onChanged: set,
          ),
          const SizedBox(width: S.sm),
          Stepper2(
            minusEnabled: (shown ?? 0) > step,
            onMinus: () => set(((shown ?? 0) - step).clamp(step, _most)),
            onPlus: () => set(((shown ?? 0) + step).clamp(step, _most)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = FT.of(context);
    final tt = Theme.of(context).textTheme;
    final e = widget.entry;
    final n = _result;

    return SheetForm(
      content: [
        ScreenTitle(_name.text.trim().isEmpty ? e.name : _name.text.trim(), style: tt.headlineSmall),
        if (e.brand != null) Text(e.brand!, style: tt.bodyMedium!.copyWith(color: t.muted)),
        const SizedBox(height: S.xl),
        if (_perServing != null) ...[
          const SectionLabel('Portion'),
          SegmentedButton<bool>(
            segments: [
              const ButtonSegment(value: false, label: Text('Servings')),
              ButtonSegment(value: true, label: Text(_weightUnit == 'ml' ? 'Millilitres' : 'Grams')),
            ],
            selected: {_byWeight},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _byWeight = s.first),
          ),
          const SizedBox(height: S.md),
        ],
        FGroup(label: _perServing != null ? null : 'Portion', children: [_portionRow(e)]),
        const SizedBox(height: S.xl),
        if (_correcting)
          ..._corrections(n)
        else
          FGroup(
            label: 'Nutrition',
            children: [
              FRow(
                label: Energy.fieldName,
                trailing: Text(Energy.format(n.calories), style: tt.titleSmall!.copyWith(fontFeatures: tabular)),
              ),
              for (final m in Macro.values)
                FRow(
                  leading: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: t.macro(m), shape: BoxShape.circle),
                  ),
                  label: m.title,
                  trailing: Text('${oneDecimal(n.of(m))} g', style: tt.bodyLarge!.copyWith(fontFeatures: tabular)),
                ),
            ],
          ),
        if (!_correcting) ...[
          const SizedBox(height: S.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _correcting = true),
              icon: const FIcon(Symbols.edit, size: 18, weight: FontWeight.w600),
              label: const Text('Correct the name or numbers'),
            ),
          ),
        ],
        if (e.components case final parts? when parts.isNotEmpty) ...[
          const SizedBox(height: S.xl),
          _breakdown(context, parts),
        ],
        const SizedBox(height: S.xl),
        const SectionLabel('Meal'),
        SegmentedButton<MealType>(
          segments: [for (final m in MealType.values) ButtonSegment(value: m, label: Text(m.title))],
          selected: {_meal},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _meal = s.first),
        ),
        const SizedBox(height: S.md),
        FGroup(
          children: [
            FRow(
              label: 'Date',
              onTap: _pickDate,
              trailing: Text(
                DateFormat('EEE d MMM').format(_time),
                style: tt.bodyLarge!.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            FRow(
              label: 'Time',
              onTap: _pickTime,
              trailing: Text(clockTime(_time), style: tt.bodyLarge!.copyWith(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        const SizedBox(height: S.sm),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: t.overText),
          onPressed: _delete,
          icon: const FIcon(Symbols.delete, size: 18, weight: FontWeight.w600),
          label: const Text('Delete entry'),
        ),
      ],
      footer: FilledButton(
        onPressed: _valid ? _save : null,
        child: Text(
          _shown > _most
              ? 'At most ${whole(_most)} ${_most == maxServings
                    ? 'servings'
                    : _grams
                    ? e.unit
                    : _weightUnit}'
              : 'Save changes',
        ),
      ),
    );
  }
}
