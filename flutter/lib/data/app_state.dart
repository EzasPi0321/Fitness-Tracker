import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/widgets.dart';

import '../models/ai_usage.dart';
import '../models/body_fat.dart';
import '../models/food.dart';
import '../models/nutrients.dart';
import '../models/gym.dart';
import '../models/health_score.dart';
import '../models/profile.dart';
import '../models/weight_trend.dart';
import '../models/sleep.dart';
import '../models/util.dart';
import '../services/ai_vision.dart';
import '../services/health_service.dart';
import '../services/key_store.dart';
import '../services/updates.dart';
import 'sample_data.dart';
import 'storage.dart';

String newId() {
  final r = Random();
  // Not 1 << 32: on the web shifts are 32-bit, so that is 0 and nextInt throws.
  return DateTime.now().microsecondsSinceEpoch.toRadixString(36) + r.nextInt(0x3fffffff).toRadixString(36);
}

/// The single source of truth. Every write goes through here so the local log and the
/// health store stay in step, and every change is saved right away (Doherty threshold:
/// the UI never waits on disk or network).
class AppState extends ChangeNotifier {
  AppState({DocumentStore? store, HealthService? health, KeyStore? keys, UpdateService? updates})
    : _store = store ?? DocumentStore(),
      health = health ?? HealthService(),
      keys = keys ?? KeyStore(),
      updates = updates ?? UpdateService();

  final UpdateService updates;

  /// A newer release, when one has been found.
  AppUpdate? availableUpdate;
  DateTime? _lastUpdateCheck;
  int? _dismissedUpdateBuild;

  /// True when the banner on Today should offer [availableUpdate].
  bool get showUpdateBanner => availableUpdate != null && availableUpdate!.build != _dismissedUpdateBuild;

  /// Looks for a newer release. Automatic checks run at most once a day and only on builds
  /// made by CI (local builds have no number to compare). Returns the update, or null.
  Future<AppUpdate?> checkForUpdates({bool manual = false}) async {
    if (!manual) {
      if (kIsWeb || appBuild == 0) return null;
      final last = _lastUpdateCheck;
      // At most hourly: often enough that a new release shows up the same day, while
      // staying far under GitHub's 60-requests-an-hour limit for unsigned calls.
      if (last != null && DateTime.now().difference(last) < const Duration(hours: 1)) return availableUpdate;
    }
    AppUpdate? found;
    try {
      found = await updates.check();
    } on UpdateCheckException {
      if (manual) rethrow;
      return availableUpdate;
    }
    _lastUpdateCheck = DateTime.now();
    availableUpdate = found;
    _changed();
    return found;
  }

  // ---- Backup reminder ----

  /// When a backup was last saved from this device.
  DateTime? lastBackupAt;
  DateTime? _backupSnoozedUntil;

  /// Time to suggest a backup: there's a real log worth keeping (10+ foods), the last backup
  /// (or, never backed up, the first food logged) was 30 or more days ago, and it wasn't put
  /// off in the past week. The data lives only on this device, so a lost phone or a deleted
  /// app or browser data takes it with it.
  bool backupDueAt(DateTime now) {
    if (isSample || entries.length < 10) return false;
    if (_backupSnoozedUntil != null && now.isBefore(_backupSnoozedUntil!)) return false;
    final since = lastBackupAt ?? entries.map((e) => e.consumedAt).reduce((a, b) => a.isBefore(b) ? a : b);
    return now.difference(since).inDays >= 30;
  }

  bool get backupDue => backupDueAt(DateTime.now());

  void markBackedUp() {
    lastBackupAt = DateTime.now();
    _backupSnoozedUntil = null;
    _changed();
  }

  void snoozeBackup() {
    _backupSnoozedUntil = DateTime.now().add(const Duration(days: 7));
    _changed();
  }

  void dismissUpdate() {
    _dismissedUpdateBuild = availableUpdate?.build;
    _changed();
  }

  final DocumentStore _store;
  final HealthService health;
  final KeyStore keys;

  bool loaded = false;
  UserProfile? profile;
  final List<FoodEntry> entries = [];
  final List<CustomFood> customFoods = [];
  final List<WeightEntry> weights = [];
  final List<WaterEntry> water = [];
  final List<SleepEntry> sleep = [];
  final List<GymSession> gym = [];

  /// Body fat readings: typed, read from a report, or estimated from a photo.
  final List<BodyFatEntry> bodyFat = [];

  /// Every photo or label sent to an AI model, with its tokens and cost (newest last).
  final List<AiUsage> aiUsage = [];

  /// The credit balance the user typed in from their provider's console, and when. The API
  /// key can't read the balance itself, so FitTrack counts down from this.
  double? aiBalanceUsd;
  DateTime? aiBalanceAt;

  /// Hours of sleep to aim for each night.
  double sleepGoalHours = 8;

  /// Set by the user; when null the goal follows body weight.
  double? waterGoalOverride;

  int stepGoal = 10000;

  /// Example step counts shown with sample data (no health store on desktop).
  final Map<DateTime, int> sampleSteps = {};

  /// Steps without a health store (iPhone): sent in by a Shortcuts automation that reads
  /// Apple Health, or typed in. Keyed by day.
  final Map<DateTime, int> loggedSteps = {};

  /// When the shortcut last sent steps in, to say so on the card.
  DateTime? stepsFromShortcutAt;

  /// Black by default; light and system are options in Settings.
  ThemeMode appearance = ThemeMode.dark;

  /// Text size chosen in the app, on top of the device's own.
  double textScale = 1;
  static const textScales = [1.0, 1.15, 1.3];

  /// kcal or kJ for everything shown and typed; storage is always kcal.
  EnergyUnit get energyUnit => Energy.unit;

  bool healthEnabled = false;
  bool addActiveEnergy = false;
  VisionProvider visionProvider = VisionProvider.claude;
  String visionModel = VisionProvider.claude.defaultModel;
  bool _modelChosen = false;

  /// True while the log holds generated sample data.
  bool isSample = false;
  String? healthError;

  /// Bumped whenever food is logged, so the dashboard can celebrate the moment.
  final logPulse = ValueNotifier<int>(0);

  /// The saved document as it was read, when it couldn't be opened. While this is set nothing
  /// is saved, so the damaged data stays put until the user restores a backup or starts again.
  String? damagedDocument;

  /// The last save failed: what's on screen is only in memory (storage full or blocked).
  bool saveFailed = false;

  /// The current day. The app moves it on at midnight and when it comes back to the front, so
  /// a screen left open overnight doesn't keep logging to yesterday.
  final today = ValueNotifier<DateTime>(startOfDay(DateTime.now()));

  void checkDay() => today.value = startOfDay(DateTime.now());

  Future<void> load({bool seedSampleIfEmpty = false}) async {
    final raw = await _store.read();
    _lastDocument = raw;
    _store.watchShared(() => unawaited(refreshShared()));
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        _fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
      } catch (_) {
        // Don't start clean over the top of it: hold on to it and ask.
        _clearAll();
        damagedDocument = raw;
        loaded = true;
        notifyListeners();
        return;
      }
    }
    // The live apps (phone, Windows) never carry example data; only the web preview does.
    // An install that picked up sample data from an older version gets it removed here.
    if (isSample && !demoAllowed) _removeSampleData();
    if (profile == null && seedSampleIfEmpty) loadSampleData(save: false);
    if (isSample && sampleSteps.isEmpty) sampleSteps.addAll(SampleData.generate().steps);
    loaded = true;
    if (!isSample) _syncWeightToTrend();
    _weeklyReplan();
    unawaited(checkForUpdates());
    notifyListeners();
  }

  /// Picks up what another open copy of the app has saved since (a second browser tab), so this one
  /// doesn't show, or later save, an older log. Changes here that aren't saved yet stay.
  Future<void> refreshShared() async {
    bool ready() => !_disposed && loaded && damagedDocument == null && !_unsaved;
    if (!ready()) return;
    final raw = await _store.readShared();
    if (raw == null || raw == _lastDocument || !ready()) return;
    final before = snapshot();
    try {
      _fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (_) {
      _fromJson((jsonDecode(before) as Map).cast<String, dynamic>());
      return;
    }
    _lastDocument = raw;
    notifyListeners();
  }

  /// Leaves a damaged document behind, keeping a copy of it, and goes to onboarding.
  Future<void> startAfterDamage() async {
    if (!await _setDamagedAside()) return;
    notifyListeners();
  }

  /// False when the copy couldn't be kept; the damaged document then stays where it is.
  Future<bool> _setDamagedAside() async {
    final raw = damagedDocument;
    if (raw == null) return true;
    try {
      await _store.keepDamaged(raw);
    } catch (_) {
      saveFailed = true;
      notifyListeners();
      return false;
    }
    damagedDocument = null;
    return true;
  }

  // ---- Queries ----

  /// Entries grouped by day, built once and reused until something changes. Screens ask for
  /// many days at once (the day strip, a 90-day chart), so scanning the whole log for each day
  /// was the main cost of a rebuild.
  Map<DateTime, List<FoodEntry>>? _byDay;

  List<FoodEntry> entriesOn(DateTime day) {
    final index = _byDay ??= () {
      final m = <DateTime, List<FoodEntry>>{};
      for (final e in entries) {
        m.putIfAbsent(startOfDay(e.consumedAt), () => []).add(e);
      }
      for (final l in m.values) {
        l.sort((a, b) => a.consumedAt.compareTo(b.consumedAt));
      }
      return m;
    }();
    return List.of(index[startOfDay(day)] ?? const []);
  }

  @override
  void notifyListeners() {
    _byDay = null; // every change goes through here, so the index can never go stale
    HealthScore.goal = profile?.goal ?? WeightGoal.maintain;
    super.notifyListeners();
  }

  Nutrients consumedOn(DateTime day) => Nutrients.sum(entriesOn(day).map((e) => e.nutrients));

  Nutrients get targets => profile?.targets ?? const Nutrients(calories: 2000, protein: 140, carbs: 220, fat: 65);

  CustomFood? customFoodForBarcode(String barcode) {
    for (final f in customFoods) {
      if (f.barcode == barcode) return f;
    }
    return null;
  }

  List<CustomFood> get customFoodsByRecent => [...customFoods]..sort((a, b) => b.lastUsedAt.compareTo(a.lastUsedAt));

  List<WeightEntry> get weightsByDate => [...weights]..sort((a, b) => a.date.compareTo(b.date));

  // ---- Profile ----

  void completeOnboarding(UserProfile p) {
    profile = p;
    if (isSample) {
      entries.clear();
      weights.clear();
      customFoods.clear();
      water.clear();
      sleep.clear();
      gym.clear();
      bodyFat.clear();
      sampleSteps.clear();
      loggedSteps.clear();
      isSample = false;
    }
    if (weights.isEmpty) weights.add(WeightEntry(id: newId(), date: DateTime.now(), kilograms: p.weightKg));
    _changed();
  }

  /// Changes a profile field and recalculates the daily targets from it (Mifflin–St Jeor).
  void updateProfileAndPlan(void Function(UserProfile p) change) {
    final p = profile;
    if (p == null) return;
    change(p);
    if (p.customTargets) {
      // Numbers typed in by hand are never replaced quietly: offer the new plan instead.
      p.planWeightKg = trendWeight;
      planOffer = p.isBodyValid && !_sameTargets(p.plan.targets, p.targets) ? p.plan.targets : null;
    } else {
      _plan(p);
    }
    _changed();
  }

  /// The plan the profile now works out to, waiting for a yes or no because the user has
  /// their own targets.
  Nutrients? planOffer;

  static bool _sameTargets(Nutrients a, Nutrients b) =>
      a.calories.round() == b.calories.round() &&
      a.protein.round() == b.protein.round() &&
      a.carbs.round() == b.carbs.round() &&
      a.fat.round() == b.fat.round();

  void acceptPlanOffer() {
    final p = profile;
    if (p == null) return;
    _plan(p);
    _changed();
  }

  void declinePlanOffer() {
    planOffer = null;
    _changed();
  }

  /// Back to the profile's own plan, water included. Returns what puts it all back.
  VoidCallback resetToPlan() {
    final p = profile;
    if (p == null) return () {};
    final (targets, custom, water, planKg, planAt) = (
      p.targets,
      p.customTargets,
      waterGoalOverride,
      p.planWeightKg,
      p.planUpdatedAt,
    );
    waterGoalOverride = null;
    _plan(p);
    _changed();
    return () {
      p
        ..targets = targets
        ..customTargets = custom
        ..planWeightKg = planKg
        ..planUpdatedAt = planAt;
      waterGoalOverride = water;
      _changed();
    };
  }

  /// Sets the targets from the profile, planning the pace from today's trend weight.
  void _plan(UserProfile p) {
    p.planWeightKg = trendWeight;
    p.planUpdatedAt = DateTime.now();
    p.customTargets = false;
    planOffer = null;
    if (p.isBodyValid) p.targets = p.plan.targets;
  }

  /// The smoothed weight (see [weightTrend]), so one day of water weight barely moves it.
  /// A weight typed into Profile since the last weigh-in is used as is.
  double? get trendWeight {
    final p = profile;
    if (weights.isEmpty) return p?.weightKg;
    final last = weightsByDate.last;
    final typed = p?.weightTypedAt;
    if (p != null && typed != null && typed.isAfter(last.date)) return p.weightKg;
    final t = weightTrend([for (final w in weights) (w.date, w.kilograms)]).last.$2;
    return (t * 10).round() / 10;
  }

  /// Profile weight (and so BMR and TDEE) follows the trend weight, not the latest reading.
  void _syncWeightToTrend() {
    final p = profile;
    final t = trendWeight;
    if (p == null || t == null || weights.isEmpty) return;
    final typed = p.weightTypedAt;
    if (typed != null && typed.isAfter(weightsByDate.last.date)) return;
    p.weightKg = t;
  }

  /// A cut or gain with a target date re-plans its pace once a week, from the trend weight.
  /// Targets typed in by hand are left alone.
  void _weeklyReplan() {
    final p = profile;
    if (p == null || isSample || p.customTargets || p.targetWeightKg == null) return;
    if (p.goal == WeightGoal.maintain || !p.isBodyValid) return;
    final last = p.planUpdatedAt;
    if (last != null && DateTime.now().difference(last) < const Duration(days: 7)) return;
    _plan(p);
  }

  void updateProfile(void Function(UserProfile p) change) {
    final p = profile;
    if (p == null) return;
    change(p);
    _changed();
  }

  // ---- Food log ----

  Future<void> logEntries(List<FoodEntry> list) async {
    entries.addAll(list);
    logPulse.value++;
    _changed();
    // Fill in missing weight, fibre and sugar after the fact, so logging never waits on it.
    if (!isSample) unawaited(_fillInBackground(list.where((e) => e.missingDetail).toList()));
    if (_syncHealth) {
      for (final e in list) {
        e.healthSynced = await health.saveFood(
          name: e.name,
          meal: e.meal.name,
          nutrients: e.nutrients,
          at: e.consumedAt,
        );
      }
      _changed();
    }
  }

  /// Call after mutating an entry (portion, meal, time). `previousTime` lets the health
  /// record at the old timestamp be replaced.
  /// Weight, fibre and sugar per calorie for foods the AI has filled in before, by barcode or
  /// by name and brand. Logging the same food again, at any portion, reuses them for free.
  final Map<String, FoodDetailRates> detailCache = {};

  static String detailKey(FoodEntry e) {
    final code = e.barcode?.trim();
    if (code != null && code.isNotEmpty) return 'b:$code';
    String norm(String? s) => (s ?? '').toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    return 'n:${norm(e.name)}|${norm(e.brand)}';
  }

  /// Fills [e]'s gaps from an earlier answer for the same food. True when it did.
  bool _applyCachedDetail(FoodEntry e) {
    final r = detailCache[detailKey(e)];
    final kcal = e.nutrients.calories;
    if (r == null || kcal <= 0) return false;
    _mergeDetail(
      e,
      FoodDetail(
        grams: r.gramsPerKcal == null ? null : r.gramsPerKcal! * kcal,
        fiber: r.fiberPerKcal * kcal,
        sugar: r.sugarPerKcal * kcal,
        satFat: r.satFatPerKcal == null ? null : r.satFatPerKcal! * kcal,
        sodium: r.sodiumPerKcal == null ? null : r.sodiumPerKcal! * kcal,
        fruitVeg: r.fruitVeg,
        kind: r.kind,
      ),
    );
    return true;
  }

  /// Adds what [e] lacks, never replacing a recorded value.
  void _mergeDetail(FoodEntry e, FoodDetail d) {
    final n = e.nutrients;
    e
      ..grams = e.grams ?? d.grams
      ..nutrients = Nutrients(
        calories: n.calories,
        protein: n.protein,
        carbs: n.carbs,
        fat: n.fat,
        fiber: n.fiber > 0 ? n.fiber : (d.fiber ?? 0),
        sugar: n.sugar > 0 ? n.sugar : (d.sugar ?? 0),
        satFat: n.satFat > 0 ? n.satFat : (d.satFat ?? 0),
        sodium: n.sodium > 0 ? n.sodium : (d.sodium ?? 0),
      ).sanitized
      ..fruitVeg = e.fruitVeg ?? d.fruitVeg
      ..kind = e.kind ?? d.kind
      ..detailChecked = true;
  }

  Future<void> _fillInBackground(List<FoodEntry> list) async {
    if (list.isEmpty) return;
    // Foods filled in before cost nothing: no key needed, no request.
    final rest = [
      for (final e in list)
        if (!_applyCachedDetail(e)) e,
    ];
    if (rest.length != list.length) _changed();
    if (rest.isEmpty) return;
    final key = await keys.read(visionProvider.keyName);
    if (key.trim().isEmpty) return;
    for (final e in rest) {
      try {
        await fillMissingDetail(e, apiKey: key);
      } catch (_) {
        // Offline or the AI couldn't say: the score leaves the gaps out, and the score sheet
        // offers to try again.
      }
    }
  }

  /// Asks the AI for a logged food's missing weight, fibre and sugar and saves what's missing.
  /// Recorded values are never replaced. Returns what was added, or throws [VisionException].
  Future<FoodDetail> fillMissingDetail(FoodEntry e, {String? apiKey}) async {
    if (_applyCachedDetail(e)) {
      _changed();
      return FoodDetail(grams: e.grams, fiber: e.nutrients.fiber, sugar: e.nutrients.sugar);
    }
    final key = apiKey ?? await keys.read(visionProvider.keyName);
    final service = AIVisionService(provider: visionProvider, apiKey: key, model: visionModel);
    try {
      final d = await service.fillDetail(name: e.name, brand: e.brand, portion: e.portionDescription, n: e.nutrients);
      _mergeDetail(e, d);
      final kcal = e.nutrients.calories;
      if (kcal > 0) {
        detailCache[detailKey(e)] = FoodDetailRates(
          gramsPerKcal: e.grams == null ? null : e.grams! / kcal,
          fiberPerKcal: e.nutrients.fiber / kcal,
          sugarPerKcal: e.nutrients.sugar / kcal,
          satFatPerKcal: e.nutrients.satFat / kcal,
          sodiumPerKcal: e.nutrients.sodium / kcal,
          fruitVeg: e.fruitVeg,
          kind: e.kind,
        );
        if (detailCache.length > 2000) detailCache.remove(detailCache.keys.first);
      }
      _changed();
      return d;
    } finally {
      recordAiUsage('detail', service.calls);
    }
  }

  Future<void> updateEntry(FoodEntry e, {required DateTime previousTime}) async {
    // The log may have been read again (see [refreshShared]) while the entry was being edited.
    final i = entries.indexWhere((x) => x.id == e.id);
    i < 0 ? entries.add(e) : entries[i] = e;
    _changed();
    if (e.healthSynced) await health.deleteFood(previousTime);
    if (_syncHealth) {
      e.healthSynced = await health.saveFood(name: e.name, meal: e.meal.name, nutrients: e.nutrients, at: e.consumedAt);
      _changed();
    }
  }

  Future<void> deleteEntry(FoodEntry e) async {
    entries.removeWhere((x) => x.id == e.id);
    _changed();
    if (e.healthSynced) await health.deleteFood(e.consumedAt);
  }

  /// Puts back an entry removed by swipe-to-delete.
  Future<void> restoreEntry(FoodEntry e) async {
    e.healthSynced = false; // its health record was removed with it
    entries.add(e);
    _changed();
    if (_syncHealth) {
      e.healthSynced = await health.saveFood(name: e.name, meal: e.meal.name, nutrients: e.nutrients, at: e.consumedAt);
      _changed();
    }
  }

  /// Clears the food log. Returns what was in it, for [restoreAllLogs].
  List<FoodEntry> deleteAllLogs() {
    final removed = [...entries];
    entries.clear();
    isSample = false;
    _changed();
    return removed;
  }

  /// Puts a cleared food log back, alongside anything logged since.
  void restoreAllLogs(List<FoodEntry> removed) {
    final here = {for (final e in entries) e.id};
    entries.addAll(removed.where((e) => !here.contains(e.id)));
    _changed();
  }

  // ---- My Foods ----

  CustomFood upsertCustomFood({
    String? barcode,
    required String name,
    String? brand,
    required String serving,
    double? servingGrams,
    required Nutrients perServing,
    NutritionTrust? trust,
  }) {
    final existing = barcode == null ? null : customFoodForBarcode(barcode);
    if (existing != null) {
      existing
        ..name = name
        ..brand = brand
        ..servingDescription = serving
        ..servingGrams = servingGrams
        ..perServing = perServing.sanitized
        ..trust = trust
        ..markUsed();
      _changed();
      return existing;
    }
    final food = CustomFood(
      id: newId(),
      name: name,
      brand: brand,
      barcode: barcode,
      servingDescription: serving,
      servingGrams: servingGrams,
      perServing: perServing,
      trust: trust,
    )..markUsed();
    customFoods.add(food);
    _changed();
    return food;
  }

  /// Corrects a saved food. Numbers changed by hand are no longer from where they were read.
  void editCustomFood(
    String id, {
    required String name,
    String? brand,
    required String serving,
    double? servingGrams,
    required Nutrients perServing,
  }) {
    final f = customFoods.where((f) => f.id == id).firstOrNull;
    if (f == null) return;
    final was = f.perServing, now = perServing.sanitized;
    if (was.calories != now.calories || was.protein != now.protein || was.carbs != now.carbs || was.fat != now.fat) {
      f.trust = null;
    }
    f
      ..name = name
      ..brand = brand
      ..servingDescription = serving
      ..servingGrams = servingGrams
      ..perServing = now;
    _changed();
  }

  void markCustomFoodUsed(String id) {
    for (final f in customFoods) {
      if (f.id == id) f.markUsed();
    }
    _changed();
  }

  CustomFood? deleteCustomFood(String id) {
    final i = customFoods.indexWhere((f) => f.id == id);
    if (i < 0) return null;
    final removed = customFoods.removeAt(i);
    _changed();
    return removed;
  }

  void restoreCustomFood(CustomFood f) {
    if (customFoods.any((x) => x.id == f.id)) return;
    customFoods.add(f);
    _changed();
  }

  // ---- Logging again ----

  /// The last few different foods, for one-tap logging: those eaten at [meal] first, then
  /// anything else recent.
  List<FoodEntry> recentFoods(MealType meal, {int limit = 5}) {
    final byRecent = [...entries]..sort((a, b) => b.consumedAt.compareTo(a.consumedAt));
    final seen = <String>{};
    return [
      for (final e in [...byRecent.where((e) => e.meal == meal), ...byRecent.where((e) => e.meal != meal)])
        if (seen.add('${e.name.toLowerCase()}|${e.brand?.toLowerCase() ?? ''}')) e,
    ].take(limit).toList();
  }

  // ---- Water ----

  /// 35 ml per kg of body weight, rounded to 50 ml (1.5–4 L), unless the user set one.
  double get waterGoal {
    final o = waterGoalOverride;
    if (o != null && o > 0) return o;
    final kg = profile?.weightKg ?? 70;
    return ((kg * 35 / 50).round() * 50).toDouble().clamp(1500, 4000);
  }

  List<WaterEntry> waterOn(DateTime day) =>
      water.where((w) => sameDay(w.at, day)).toList()..sort((a, b) => a.at.compareTo(b.at));

  double waterTotalOn(DateTime day) => waterOn(day).fold(0, (a, w) => a + w.ml);

  /// [id] lets the caller take this very drink out again with [removeWater].
  Future<void> addWater(double ml, DateTime at, {String? id}) async {
    if (ml <= 0 || !ml.isFinite) return;
    water.add(WaterEntry(id: id ?? newId(), at: at, ml: ml));
    _changed();
    if (_syncHealth) await health.saveWater(ml, at);
  }

  /// Takes out one drink, whichever it was. Returns it, so it can be put back.
  WaterEntry? removeWater(String id) {
    final i = water.indexWhere((w) => w.id == id);
    if (i < 0) return null;
    final removed = water.removeAt(i);
    _changed();
    // Saved to the health store when it was added, so it comes out of there too.
    if (_syncHealth) unawaited(health.deleteWater(removed.at));
    return removed;
  }

  /// Puts back a drink taken out by mistake, at its original time.
  void restoreWater(WaterEntry w) {
    if (water.any((x) => x.id == w.id)) return;
    water.add(w);
    _changed();
    if (_syncHealth) unawaited(health.saveWater(w.ml, w.at));
  }

  // ---- Sleep ----

  /// Nights logged by hand, by the day you woke up.
  Map<DateTime, SleepNight> get loggedNights => nightsByDay(sleep.map(SleepNight.fromEntry));

  /// Logs a night (or replaces [replaceId]). Returns an error to show, or null when saved.
  String? logSleep(DateTime start, DateTime end, {String? replaceId}) {
    if (!end.isAfter(start)) return 'Wake-up time must be after bedtime.';
    final d = end.difference(start);
    if (d > const Duration(hours: 16)) return 'That’s over 16 hours. Check the times.';
    if (end.isAfter(DateTime.now().add(const Duration(minutes: 5)))) return 'Wake-up time is in the future.';
    // One logged night per morning: a new one (or the edited one) replaces the old.
    final replaced = sleep.where((s) => s.id == replaceId || sameDay(s.end, end)).toList();
    sleep.removeWhere(replaced.contains);
    sleep.add(SleepEntry(id: newId(), start: start, end: end));
    _changed();
    // Mirror it to Samsung Health / Apple Health, replacing what FitTrack wrote before.
    if (_syncHealth) {
      unawaited(() async {
        for (final r in replaced) {
          await health.deleteSleep(r.start, r.end);
        }
        await health.saveSleep(start, end);
      }());
    }
    return null;
  }

  SleepEntry? removeSleep(String id) {
    final i = sleep.indexWhere((s) => s.id == id);
    if (i < 0) return null;
    final removed = sleep.removeAt(i);
    _changed();
    if (_syncHealth) unawaited(health.deleteSleep(removed.start, removed.end));
    return removed;
  }

  void restoreSleep(SleepEntry e) {
    sleep.add(e);
    _changed();
    if (_syncHealth) unawaited(health.saveSleep(e.start, e.end));
  }

  // ---- AI usage ----

  /// Records what a photo or label cost, from the requests the AI service made.
  void recordAiUsage(String kind, List<AiCall> calls) {
    if (calls.isEmpty) return;
    aiUsage.add(AiUsage.ofCalls(kind, calls));
    if (aiUsage.length > 1000) aiUsage.removeRange(0, aiUsage.length - 1000);
    _changed();
  }

  void setAiBalance(double? usd) {
    aiBalanceUsd = (usd == null || usd < 0) ? null : usd;
    aiBalanceAt = aiBalanceUsd == null ? null : DateTime.now();
    _changed();
  }

  double spentSince(DateTime since) => aiUsage.where((u) => !u.at.isBefore(since)).fold(0, (a, u) => a + (u.usd ?? 0));

  Iterable<AiUsage> get aiUsageThisMonth {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month);
    return aiUsage.where((u) => !u.at.isBefore(start));
  }

  /// Average cost of a photo over the last 20 with a known price; before there are any,
  /// an estimate for the chosen model.
  double? get costPerPhotoUsd {
    final priced = [
      for (final u in aiUsage.reversed)
        if (u.usd != null) u.usd!,
    ].take(20).toList();
    if (priced.isNotEmpty) return priced.reduce((a, b) => a + b) / priced.length;
    return estimatedPhotoUsd(visionModel);
  }

  bool get costPerPhotoIsMeasured => aiUsage.any((u) => u.usd != null);

  /// What's left of the typed-in balance after everything sent since.
  double? get aiBalanceLeftUsd {
    final b = aiBalanceUsd, at = aiBalanceAt;
    if (b == null || at == null) return null;
    return (b - spentSince(at)).clamp(0, double.infinity).toDouble();
  }

  /// About how many more photos the balance covers at the current cost per photo.
  int? get photosLeft {
    final left = aiBalanceLeftUsd, per = costPerPhotoUsd;
    if (left == null || per == null || per <= 0) return null;
    return (left / per).floor();
  }

  // ---- Gym ----

  List<GymSession> gymOn(DateTime day) =>
      gym.where((g) => sameDay(g.at, day)).toList()..sort((a, b) => a.at.compareTo(b.at));

  /// Sessions in the Monday-to-Sunday week containing [day].
  int gymThisWeek(DateTime day) {
    final start = weekStart(day);
    final end = addDays(start, 7);
    return gym.where((g) => !g.at.isBefore(start) && g.at.isBefore(end)).length;
  }

  /// Logs a session, or replaces [replaceId] when editing one.
  GymSession logGym(TrainingType type, DateTime at, {int? minutes, String note = '', String? replaceId}) {
    if (replaceId != null) gym.removeWhere((g) => g.id == replaceId);
    final session = GymSession(
      // An edit keeps its id, so an Undo or a length chip still finds the session.
      id: replaceId ?? newId(),
      at: at,
      type: type,
      minutes: (minutes != null && minutes > 0) ? minutes.clamp(1, 600) : null,
      note: note.trim(),
    );
    gym.add(session);
    _changed();
    return session;
  }

  /// Workouts to aim for each week; null when no target is set.
  int? gymGoal;

  void setGymGoal(int? perWeek) {
    gymGoal = (perWeek == null || perWeek <= 0) ? null : perWeek.clamp(1, 14);
    _changed();
  }

  GymSession? removeGym(String id) {
    final i = gym.indexWhere((g) => g.id == id);
    if (i < 0) return null;
    final removed = gym.removeAt(i);
    _changed();
    return removed;
  }

  void restoreGym(GymSession g) {
    gym.add(g);
    _changed();
  }

  void setSleepGoal(double hours) {
    if (hours < 4 || hours > 12) return;
    sleepGoalHours = hours;
    _changed();
  }

  /// Saves a day's steps. The latest number always wins: each shortcut run reads Health's
  /// current total, so a lower count is a correction (say, after fixing a double-counting
  /// shortcut), not a stale reading.
  void setLoggedSteps(DateTime day, int? steps, {bool fromShortcut = false}) {
    final d = startOfDay(day);
    if (steps == null || steps < 0) {
      loggedSteps.remove(d);
    } else {
      loggedSteps[d] = steps;
      if (fromShortcut) stepsFromShortcutAt = DateTime.now();
    }
    _changed();
  }

  /// Handles fittrack://steps?count=8432 (and an optional &date=2026-11-22) from Shortcuts.
  /// Returns true when the link was understood.
  bool handleLink(Uri uri) {
    if (uri.scheme != 'fittrack') return false;
    final what = uri.host.isNotEmpty ? uri.host : (uri.pathSegments.isEmpty ? '' : uri.pathSegments.first);
    if (what != 'steps') return false;
    final count = parseLenientNumber(uri.queryParameters['count']);
    if (count == null || count < 0 || count > 200000) return false;
    final date = DateTime.tryParse(uri.queryParameters['date'] ?? '');
    setLoggedSteps(date ?? DateTime.now(), count.round(), fromShortcut: true);
    return true;
  }

  void setStepGoal(int steps) {
    if (steps <= 0) return;
    stepGoal = steps;
    _changed();
  }

  void setWaterGoal(double? ml) {
    waterGoalOverride = (ml == null || ml <= 0) ? null : ml;
    _changed();
  }

  // ---- Weight ----

  Future<void> addWeight(double kilograms, DateTime date, {String? id}) async {
    weights.add(WeightEntry(id: id ?? newId(), date: date, kilograms: kilograms));
    _syncWeightToTrend();
    _weeklyReplan();
    _changed();
    if (_syncHealth) await health.saveWeight(kilograms, date);
  }

  /// Weigh-ins FitTrack accepts, in kg. Anything outside is a slip of the finger.
  static const minWeightKg = 30.0, maxWeightKg = 350.0;

  /// About what a weigh-in at [at] should read, from the trend of the others ([excluding] the
  /// one being edited), to catch a slip before it's saved.
  double? expectedWeight(DateTime at, {String? excluding}) {
    final others = [
      for (final w in weights)
        if (w.id != excluding) (w.date, w.kilograms),
    ];
    if (others.isEmpty) return profile?.weightKg;
    return weightTrend(others).reduce((a, b) => a.$1.difference(at).abs() < b.$1.difference(at).abs() ? a : b).$2;
  }

  WeightEntry? removeWeight(String id) {
    final i = weights.indexWhere((w) => w.id == id);
    if (i < 0) return null;
    final removed = weights.removeAt(i);
    _afterWeightEdit(removed.date);
    return removed;
  }

  void restoreWeight(WeightEntry w) {
    if (weights.any((x) => x.id == w.id)) return;
    weights.add(w);
    _afterWeightEdit(w.date);
  }

  /// Corrects a weigh-in already logged.
  void updateWeight(String id, {required double kilograms, required DateTime date}) {
    final i = weights.indexWhere((w) => w.id == id);
    if (i < 0) return;
    final before = weights[i].date;
    weights[i] = WeightEntry(id: id, date: date, kilograms: kilograms);
    _afterWeightEdit(before.isBefore(date) ? before : date);
  }

  /// The trend moved under everything worked out from it. A plan paced since [since] used the
  /// old number, so it's paced again.
  void _afterWeightEdit(DateTime since) {
    _syncWeightToTrend();
    final p = profile;
    final planned = p?.planUpdatedAt;
    if (p != null && !p.customTargets && p.targetWeightKg != null && planned != null && planned.isAfter(since)) {
      _plan(p);
    }
    _changed();
  }

  // ---- Body fat ----

  List<BodyFatEntry> get bodyFatByDate => [...bodyFat]..sort((a, b) => a.at.compareTo(b.at));

  /// Saves a reading. A report's weight can come along, logged as a weigh-in at the same time.
  Future<void> logBodyFat(BodyFatEntry e, {double? weightKg}) async {
    bodyFat.add(e);
    _changed();
    if (weightKg != null) _weightBefore[e.id] = profile?.weightKg;
    if (weightKg != null) await addWeight(weightKg, e.at, id: 'bf-${e.id}');
    // Estimates stay in FitTrack: Health has no way to mark a number as a rough guess.
    if (_syncHealth && !e.source.isEstimate) await health.saveBodyFat(e.percent, e.at);
  }

  BodyFatEntry? removeBodyFat(String id) {
    final i = bodyFat.indexWhere((b) => b.id == id);
    if (i < 0) return null;
    final removed = bodyFat.removeAt(i);
    _changed();
    return removed;
  }

  /// The profile weight before a report's weigh-in moved it, by reading.
  final _weightBefore = <String, double?>{};

  /// Takes back a reading just logged, with the weigh-in its report added.
  void undoBodyFat(String id) {
    bodyFat.removeWhere((b) => b.id == id);
    final i = weights.indexWhere((w) => w.id == 'bf-$id');
    if (i < 0) return _changed();
    // The profile weight and the plan had moved with it.
    final removed = weights.removeAt(i);
    // With no weigh-in left there's no trend to work it out from.
    final before = _weightBefore.remove(id);
    if (weights.isEmpty && before != null) profile?.weightKg = before;
    _afterWeightEdit(removed.date);
  }

  void restoreBodyFat(BodyFatEntry e) {
    bodyFat.add(e);
    _changed();
  }

  /// The weigh-in nearest to [at], for lean mass; the profile weight when there are none.
  double? weightNear(DateTime at) {
    if (weights.isEmpty) return profile?.weightKg;
    return weights.reduce((a, b) => (a.date.difference(at).abs() <= b.date.difference(at).abs()) ? a : b).kilograms;
  }

  // ---- Settings ----

  Future<void> setHealthEnabled(bool on) async {
    if (!on) {
      healthEnabled = false;
      _changed();
      return;
    }
    healthError = null;
    final ok = await health.requestAuthorization();
    healthEnabled = ok;
    if (!ok) {
      healthError = '${health.storeName} access wasn’t granted. You can allow it in the ${health.storeName} app.';
    }
    await refreshHealthAccess();
    _changed();
    refreshHealth();
  }

  /// Data types the health store hasn't allowed FitTrack to read (Android only; Apple hides it).
  List<String> healthMissing = const [];

  Future<void> refreshHealthAccess() async {
    if (!healthEnabled || !health.isSupported) {
      healthMissing = const [];
      return;
    }
    final granted = await health.grantedReads();
    healthMissing = granted == null
        ? const []
        : [
            for (final n in health.readNames)
              if (!granted.contains(n)) n,
          ];
  }

  /// Set when a meal's Add asks for food search: the Food log tab opens its search for that
  /// day, and what's picked logs at that time. The Food log clears it once handled.
  final foodSearchRequest = ValueNotifier<({DateTime day, DateTime at})?>(null);

  void requestFoodSearch(DateTime day, DateTime at) =>
      foodSearchRequest.value = (day: DateTime(day.year, day.month, day.day), at: at);

  /// Bumped to bring Today to the front, e.g. once food picked for one of its meals is logged.
  final showToday = ValueNotifier<int>(0);

  /// Bumped when health data should be read again (connected, app reopened, pulled to refresh).
  final healthRefresh = ValueNotifier<int>(0);

  void refreshHealth() => healthRefresh.value++;

  void setEnergyUnit(EnergyUnit u) {
    Energy.unit = u;
    _changed();
  }

  void setTextScale(double v) {
    textScale = v;
    _changed();
  }

  void setAppearance(ThemeMode m) {
    appearance = m;
    _changed();
  }

  void setAddActiveEnergy(bool on) {
    addActiveEnergy = on;
    _changed();
  }

  /// Picking a model also picks its provider (and so which API key is used).
  void setVisionModel(String id) {
    final m = AiModel.byId(id);
    _modelChosen = true;
    visionModel = m.id;
    visionProvider = m.provider;
    _changed();
  }

  bool get _syncHealth => healthEnabled && health.isSupported;

  // ---- Sample data ----

  /// Sample data is offered in the web preview, in debug builds (`flutter run`), and in any
  /// build made with `--dart-define=FITTRACK_DEMO=true`. Release builds from CI never have it.
  static bool get demoAllowed =>
      demoOverride ?? ((kIsWeb && !webApp) || kDebugMode || const bool.fromEnvironment('FITTRACK_DEMO'));

  /// The hosted web app people use day to day (GitHub Pages), as opposed to the web preview.
  /// It starts with onboarding like the phone apps and never carries sample data.
  static const webApp = bool.fromEnvironment('FITTRACK_WEB_APP');

  /// Lets tests act as a release build (tests themselves run in debug mode).
  @visibleForTesting
  static bool? demoOverride;

  /// Drops the generated examples (their ids start with "sample-") but keeps anything the
  /// user logged themselves, then sends them to onboarding to set up their own plan.
  void _removeSampleData() {
    bool generated(String id) => id.startsWith('sample-');
    entries.removeWhere((e) => generated(e.id));
    weights.removeWhere((w) => generated(w.id));
    water.removeWhere((w) => generated(w.id));
    sleep.removeWhere((s) => generated(s.id));
    gym.removeWhere((g) => generated(g.id));
    bodyFat.removeWhere((b) => generated(b.id));
    customFoods.removeWhere((f) => generated(f.id));
    sampleSteps.clear();
    profile = null;
    isSample = false;
    _changed();
  }

  void loadSampleData({bool save = true}) {
    final s = SampleData.generate();
    profile = s.profile;
    entries
      ..clear()
      ..addAll(s.entries);
    weights
      ..clear()
      ..addAll(s.weights);
    customFoods
      ..clear()
      ..addAll(s.customFoods);
    water
      ..clear()
      ..addAll(s.water);
    sleep
      ..clear()
      ..addAll(s.sleep);
    gym
      ..clear()
      ..addAll(s.gym);
    bodyFat
      ..clear()
      ..addAll(s.bodyFat);
    sampleSteps
      ..clear()
      ..addAll(s.steps);
    isSample = true;
    if (save) {
      _changed();
    }
  }

  /// Clears everything and returns to onboarding.
  void startFresh() {
    profile = null;
    entries.clear();
    weights.clear();
    customFoods.clear();
    water.clear();
    sleep.clear();
    gym.clear();
    sampleSteps.clear();
    waterGoalOverride = null;
    isSample = false;
    _changed();
  }

  // ---- Persistence ----

  Timer? _saveTimer;
  bool _disposed = false;

  /// Counts changes, and the last one saved.
  int _changes = 0, _savedChanges = 0;
  bool get _unsaved => _changes != _savedChanges;

  /// The document as this app last read or wrote it.
  String? _lastDocument;

  void _changed() {
    _changes++;
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 150), _save);
  }

  /// Saves the document, and says so when it can't be.
  Future<void> _save() async {
    if (damagedDocument != null) return; // never write over data that might be recovered
    var failed = false;
    try {
      final upTo = _changes;
      final json = jsonEncode(_toJson());
      await _store.write(json);
      _lastDocument = json;
      _savedChanges = upTo;
    } catch (_) {
      failed = true;
    }
    if (_disposed || failed == saveFailed) return;
    saveFailed = failed;
    notifyListeners();
  }

  void _clearAll() => _fromJson(const {});

  /// Everything FitTrack holds, as a JSON file to keep or move to another device. API keys
  /// are not in it: they stay in the device's secure storage.
  String exportBackup() =>
      const JsonEncoder.withIndent(' ')
          .convert({'app': 'FitTrack', 'exportedAt': DateTime.now().toIso8601String(), ..._toJson()});

  /// Replaces everything with a backup made by [exportBackup].
  /// Throws a [FormatException] for anything that isn't one, leaving the current data alone.
  Future<void> importBackup(String raw) async {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      decoded = null;
    }
    if (decoded is! Map || decoded['app'] != 'FitTrack' || decoded['v'] is! num) {
      throw const FormatException('That file isn’t a FitTrack backup.');
    }
    // Every real backup has one: without it the app would be back at the welcome screen.
    if (decoded['profile'] is! Map) {
      throw const FormatException('That backup has no profile in it, so nothing was changed.');
    }
    // All or nothing: a backup that breaks halfway through leaves what was here as it was.
    final before = snapshot();
    try {
      _fromJson(decoded.cast<String, dynamic>());
    } catch (_) {
      _fromJson((jsonDecode(before) as Map).cast<String, dynamic>());
      throw const FormatException('That backup is damaged, so nothing was changed.');
    }
    if (!await _setDamagedAside()) {
      _fromJson((jsonDecode(before) as Map).cast<String, dynamic>());
      throw const FormatException('There’s no room to save it on this device. Nothing was changed.');
    }
    planOffer = null;
    lastBackupAt = DateTime.now(); // the file just restored is a backup of all of this
    if (isSample && !demoAllowed) _removeSampleData();
    if (!isSample) _syncWeightToTrend();
    _weeklyReplan();
    _changed();
    await flush();
  }

  /// Everything as it is now, for [restoreSnapshot] to put back (the Undo after a restore).
  String snapshot() => jsonEncode(_toJson());

  Future<void> restoreSnapshot(String s) async {
    _fromJson((jsonDecode(s) as Map).cast<String, dynamic>());
    planOffer = null;
    _changed();
    await flush();
  }

  /// Writes any change not saved yet, at once (used by tests and on app pause). With nothing new it
  /// leaves the saved log alone: another tab may have added to it.
  Future<void> flush() async {
    _saveTimer?.cancel();
    if (!_unsaved) return;
    await _save();
  }

  Map<String, dynamic> _toJson() => {
    'v': 2,
    'profile': profile?.toJson(),
    'entries': entries.map((e) => e.toJson()).toList(),
    'customFoods': customFoods.map((e) => e.toJson()).toList(),
    'weights': weights.map((e) => e.toJson()).toList(),
    'water': water.map((e) => e.toJson()).toList(),
    'sleep': sleep.map((e) => e.toJson()).toList(),
    'gym': gym.map((e) => e.toJson()).toList(),
    'detailCache': {for (final e in detailCache.entries) e.key: e.value.toJson()},
    'steps': {for (final e in loggedSteps.entries) '${e.key.millisecondsSinceEpoch}': e.value},
    if (stepsFromShortcutAt != null) 'stepsAt': stepsFromShortcutAt!.millisecondsSinceEpoch,
    'bodyFat': bodyFat.map((e) => e.toJson()).toList(),
    'aiUsage': aiUsage.map((e) => e.toJson()).toList(),
    'settings': {
      'health': healthEnabled,
      'addActive': addActiveEnergy,
      'provider': visionProvider.name,
      'model': visionModel,
      'modelChosen': _modelChosen,
      'sample': isSample,
      'appearance': appearance.name,
      if (textScale != 1) 'textScale': textScale,
      'energy': Energy.unit.name,
      'waterGoal': waterGoalOverride,
      'stepGoal': stepGoal,
      'sleepGoal': sleepGoalHours,
      if (gymGoal != null) 'gymGoal': gymGoal,
      'aiBalance': aiBalanceUsd,
      'aiBalanceAt': aiBalanceAt?.millisecondsSinceEpoch,
      'lastUpdateCheck': _lastUpdateCheck?.millisecondsSinceEpoch,
      'dismissedUpdate': _dismissedUpdateBuild,
      'lastBackup': lastBackupAt?.millisecondsSinceEpoch,
      'backupSnooze': _backupSnoozedUntil?.millisecondsSinceEpoch,
    },
  };

  void _fromJson(Map<String, dynamic> j) {
    // Not there is fine (older versions didn't have it). There but not a list is damage: reading
    // it as empty would quietly lose a whole section.
    List<Map<String, dynamic>> list(String k) {
      final v = j[k];
      if (v != null && v is! List) throw FormatException('$k is damaged');
      return ((v as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
    }

    loggedSteps.clear();
    if (j['steps'] is Map) {
      for (final e in (j['steps'] as Map).entries) {
        final ms = int.tryParse('${e.key}');
        if (ms != null && e.value is num) {
          loggedSteps[DateTime.fromMillisecondsSinceEpoch(ms)] = (e.value as num).toInt();
        }
      }
    }
    final stepsAt = j['stepsAt'] as num?;
    stepsFromShortcutAt = stepsAt == null ? null : DateTime.fromMillisecondsSinceEpoch(stepsAt.toInt());
    profile = j['profile'] is Map ? UserProfile.fromJson((j['profile'] as Map).cast<String, dynamic>()) : null;
    entries
      ..clear()
      ..addAll(list('entries').map(FoodEntry.fromJson));
    customFoods
      ..clear()
      ..addAll(list('customFoods').map(CustomFood.fromJson));
    weights
      ..clear()
      ..addAll(list('weights').map(WeightEntry.fromJson));
    water
      ..clear()
      ..addAll(list('water').map(WaterEntry.fromJson));
    sleep
      ..clear()
      ..addAll(list('sleep').map(SleepEntry.fromJson));
    gym
      ..clear()
      ..addAll(list('gym').map(GymSession.fromJson));
    detailCache.clear();
    if (j['detailCache'] is Map) {
      for (final e in (j['detailCache'] as Map).entries) {
        if (e.value is Map)
          detailCache['${e.key}'] = FoodDetailRates.fromJson((e.value as Map).cast<String, dynamic>());
      }
    }
    bodyFat
      ..clear()
      ..addAll(list('bodyFat').map(BodyFatEntry.fromJson));
    aiUsage
      ..clear()
      ..addAll(list('aiUsage').map(AiUsage.fromJson));
    final s = j['settings'] is Map ? (j['settings'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    healthEnabled = (s['health'] as bool?) ?? false;
    waterGoalOverride = (s['waterGoal'] as num?)?.toDouble();
    stepGoal = ((s['stepGoal'] as num?) ?? 10000).toInt();
    sleepGoalHours = ((s['sleepGoal'] as num?) ?? 8).toDouble().clamp(4, 12);
    gymGoal = (s['gymGoal'] as num?)?.toInt();
    aiBalanceUsd = (s['aiBalance'] as num?)?.toDouble();
    final balAt = s['aiBalanceAt'] as num?;
    aiBalanceAt = balAt == null ? null : DateTime.fromMillisecondsSinceEpoch(balAt.toInt());
    final lastCheck = s['lastUpdateCheck'] as num?;
    _lastUpdateCheck = lastCheck == null ? null : DateTime.fromMillisecondsSinceEpoch(lastCheck.toInt());
    _dismissedUpdateBuild = (s['dismissedUpdate'] as num?)?.toInt();
    final backupMs = s['lastBackup'] as num?;
    lastBackupAt = backupMs == null ? null : DateTime.fromMillisecondsSinceEpoch(backupMs.toInt());
    final snoozeMs = s['backupSnooze'] as num?;
    _backupSnoozedUntil = snoozeMs == null ? null : DateTime.fromMillisecondsSinceEpoch(snoozeMs.toInt());
    addActiveEnergy = (s['addActive'] as bool?) ?? false;
    visionProvider = VisionProvider.values.firstWhere(
      (v) => v.name == s['provider'],
      orElse: () => VisionProvider.gemini,
    );
    // Installs that never chose a model were on the old default (Opus): move them to Smart.
    var savedModel = (s['model'] as String?) ?? AiModel.smartId;
    if (s['modelChosen'] != true && savedModel == AiModel.carefulModel) savedModel = AiModel.smartId;
    _modelChosen = s['modelChosen'] == true;
    final model = AiModel.byId(savedModel);
    visionModel = model.id;
    visionProvider = model.provider;
    isSample = (s['sample'] as bool?) ?? false;
    Energy.unit = EnergyUnit.values.firstWhere((u) => u.name == s['energy'], orElse: () => EnergyUnit.kcal);
    appearance = ThemeMode.values.firstWhere((m) => m.name == s['appearance'], orElse: () => ThemeMode.dark);
    final size = (s['textScale'] as num?)?.toDouble() ?? 1;
    textScale = textScales.contains(size) ? size : 1;
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    today.dispose();
    showToday.dispose();
    logPulse.dispose();
    healthRefresh.dispose();
    super.dispose();
  }
}

/// Makes [AppState] available to the widget tree and rebuilds dependents on change.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Read without subscribing to rebuilds (for callbacks).
  static AppState read(BuildContext context) =>
      (context.getElementForInheritedWidgetOfExactType<AppScope>()!.widget as AppScope).notifier!;
}

/// A food's weight, fibre and sugar per calorie, so an earlier fill-in applies to any portion.
class FoodDetailRates {
  const FoodDetailRates({
    this.gramsPerKcal,
    required this.fiberPerKcal,
    required this.sugarPerKcal,
    this.satFatPerKcal,
    this.sodiumPerKcal,
    this.fruitVeg,
    this.kind,
  });
  final double? gramsPerKcal;
  final double fiberPerKcal;
  final double sugarPerKcal;

  /// Null for memories saved before saturated fat and sodium were asked for.
  final double? satFatPerKcal;
  final double? sodiumPerKcal;
  final double? fruitVeg;
  final FoodKind? kind;

  Map<String, dynamic> toJson() => {
    if (gramsPerKcal != null) 'g': gramsPerKcal,
    'fi': fiberPerKcal,
    'su': sugarPerKcal,
    if (satFatPerKcal != null) 'sf': satFatPerKcal,
    if (sodiumPerKcal != null) 'na': sodiumPerKcal,
    if (fruitVeg != null) 'fv': fruitVeg,
    if (kind != null) 'kind': kind!.name,
  };

  factory FoodDetailRates.fromJson(Map<String, dynamic> j) => FoodDetailRates(
    gramsPerKcal: (j['g'] as num?)?.toDouble(),
    fiberPerKcal: ((j['fi'] as num?) ?? 0).toDouble(),
    sugarPerKcal: ((j['su'] as num?) ?? 0).toDouble(),
    satFatPerKcal: (j['sf'] as num?)?.toDouble(),
    sodiumPerKcal: (j['na'] as num?)?.toDouble(),
    fruitVeg: (j['fv'] as num?)?.toDouble(),
    kind: FoodKind.parse(j['kind'] as String?),
  );
}
