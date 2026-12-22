import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../models/ai_usage.dart';
import '../models/food.dart' show FoodKind, MealType;
import '../models/body_fat.dart';
import '../models/nutrients.dart';
import '../models/util.dart';
import 'open_food_facts.dart' show lossyDouble;

enum VisionProvider {
  claude('Claude', 'Anthropic Claude', AiModel.smartId),
  gemini('Gemini', 'Google Gemini', 'gemini-2.5-flash'),
  openAI('OpenAI', 'OpenAI', 'gpt-4o-mini');

  const VisionProvider(this.shortName, this.displayName, this.defaultModel);
  final String shortName;
  final String displayName;
  final String defaultModel;

  String get keyName => 'apiKey.$name';

  /// What the key field is called, so it's clear which company's key goes there.
  String get keyLabel => switch (this) {
    VisionProvider.claude => 'Anthropic API key',
    VisionProvider.gemini => 'Google AI Studio API key',
    VisionProvider.openAI => 'OpenAI API key',
  };
}

/// The models offered in Settings. Picking one also picks its provider.
class AiModel {
  const AiModel(this.id, this.label, this.provider);
  final String id;
  final String label;
  final VisionProvider provider;

  /// Not a real model: Haiku first, and Opus only when Haiku isn't sure. The default.
  static const smartId = 'claude-smart';
  static const quickModel = 'claude-haiku-5-5';
  static const carefulModel = 'claude-opus-5-5';

  bool get isSmart => id == smartId;

  static const all = [
    AiModel(smartId, 'Smart (Haiku, Opus when unsure)', VisionProvider.claude),
    AiModel('claude-opus-5-5', 'Claude Opus 5.5', VisionProvider.claude),
    AiModel('claude-sonnet-5-5', 'Claude Sonnet 5.5', VisionProvider.claude),
    AiModel('claude-haiku-5-5', 'Claude Haiku 5.5', VisionProvider.claude),
    AiModel('gemini-2.5-pro', 'Gemini 2.5 Pro', VisionProvider.gemini),
    AiModel('gemini-2.5-flash', 'Gemini 2.5 Flash', VisionProvider.gemini),
    AiModel('gpt-4o', 'GPT-4o', VisionProvider.openAI),
    AiModel('gpt-4o-mini', 'GPT-4o mini', VisionProvider.openAI),
  ];

  static AiModel byId(String id) => all.firstWhere((m) => m.id == id, orElse: () => all.first);

  /// Display name for a real model id (what actually answered).
  static String nameOf(String id) =>
      all.firstWhere((m) => m.id == id, orElse: () => AiModel(id, id, VisionProvider.claude)).label;
}

class DetectedFood {
  DetectedFood({
    required this.name,
    required this.grams,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    required this.confidence,
    this.fiber = 0,
    this.sugar = 0,
    this.satFat = 0,
    this.sodium = 0,
    this.fruitVeg,
    this.dish,
  });

  String name;

  /// The dish this is part of, as a person would log it ("Meat lovers pizza"). Parts with the
  /// same dish are logged together as one food. Null or equal to [name] for a food on its own.
  String? dish;

  /// What the food is logged as.
  String get dishName => (dish == null || dish!.trim().isEmpty) ? name : dish!.trim();
  double grams;
  double calories;
  double protein;
  double carbs;
  double fat;
  double fiber;
  double sugar;
  double satFat;

  /// Milligrams.
  double sodium;

  /// Share of fruit, vegetables, nuts and legumes, 0-100, for the health score.
  double? fruitVeg;
  double confidence;

  Nutrients get nutrients => Nutrients(
    calories: calories,
    protein: protein,
    carbs: carbs,
    fat: fat,
    fiber: fiber,
    sugar: sugar,
    satFat: satFat,
    sodium: sodium,
  );

  /// Plain or sparkling water with no energy: it belongs on the Water card, not the food log.
  /// "Watermelon" and "coconut water" don't count (whole word, and they have calories).
  bool get isPlainWater =>
      RegExp(r'\bwater\b', caseSensitive: false).hasMatch(name) &&
      !RegExp(r'coconut|tonic|vitamin|flavou?red|juice|cordial', caseSensitive: false).hasMatch(name) &&
      calories <= 2;
}

class MealAnalysis {
  MealAnalysis({required this.items, this.notes = '', this.answeredBy = '', this.escalated = false});
  final List<DetectedFood> items;
  final String notes;

  /// The model that produced these numbers.
  final String answeredBy;

  /// Smart mode: the quick model wasn't sure, so the careful model answered.
  final bool escalated;

  MealAnalysis copyWith({String? answeredBy, bool? escalated}) => MealAnalysis(
    items: items,
    notes: notes,
    answeredBy: answeredBy ?? this.answeredBy,
    escalated: escalated ?? this.escalated,
  );

  /// Smart mode hands a photo to the careful model when the quick one found nothing, or is
  /// unsure about any item, or about the meal as a whole (confidence weighted by calories).
  bool get needsCarefulLook {
    if (items.isEmpty) return true;
    if (items.any((i) => i.confidence < 0.6)) return true;
    final kcal = items.fold<double>(0, (a, i) => a + i.calories);
    final weighted = kcal <= 0
        ? items.fold<double>(0, (a, i) => a + i.confidence) / items.length
        : items.fold<double>(0, (a, i) => a + i.confidence * i.calories) / kcal;
    return weighted < 0.75;
  }
}

/// A food's weight, fibre and sugar, filled in where the record lacked them.
class FoodDetail {
  const FoodDetail({this.grams, this.fiber, this.sugar, this.satFat, this.sodium, this.fruitVeg, this.kind});
  final double? grams;
  final double? fiber;
  final double? sugar;
  final double? satFat;

  /// Milligrams.
  final double? sodium;

  /// Fruit, vegetable, nut and legume share, 0-100.
  final double? fruitVeg;
  final FoodKind? kind;
}

/// One food from a spoken description, with the meal it was eaten at.
class SpokenItem {
  SpokenItem({required this.meal, required this.food});
  MealType meal;
  final DetectedFood food;
}

class SpokenMeals {
  SpokenMeals({required this.items, this.notes = '', this.answeredBy = ''});
  final List<SpokenItem> items;
  final String notes;
  final String answeredBy;

  /// Smart mode: let the careful model try when nothing was found or any item is shaky.
  bool get needsCarefulLook => items.isEmpty || items.any((i) => i.food.confidence < 0.6);
}

/// Values transcribed from a nutrition facts panel, always per serving.
class LabelReading {
  const LabelReading({
    required this.name,
    required this.brand,
    required this.servingDescription,
    required this.servingGrams,
    required this.perServing,
    required this.readable,
    this.printedUnit = EnergyUnit.kcal,
    this.answeredBy = '',
  });
  final String name;
  final String brand;
  final String servingDescription;
  final double? servingGrams;
  final Nutrients perServing;
  final bool readable;

  /// The energy unit printed on the package.
  final EnergyUnit printedUnit;

  /// The model that read the label.
  final String answeredBy;

  LabelReading withModel(String id) => LabelReading(
    name: name,
    brand: brand,
    servingDescription: servingDescription,
    servingGrams: servingGrams,
    perServing: perServing,
    readable: readable,
    printedUnit: printedUnit,
    answeredBy: id,
  );
}

class VisionException implements Exception {
  const VisionException(this.message);
  final String message;
  static const missingKey = VisionException('Add an API key in You › Settings › AI photo estimates.');
  static const empty = VisionException('The AI service returned no result. Please try again.');
  static const invalidJson = VisionException("The AI response wasn’t in the expected format. Please try again.");
  @override
  String toString() => message;
}

/// Sends a meal photo to a multimodal model and returns structured nutrition estimates.
class AIVisionService {
  AIVisionService({
    required this.provider,
    required this.apiKey,
    required this.model,
    http.Client? client,
    List<AiCall>? calls,
  }) : _client = client ?? http.Client(),
       calls = calls ?? [];

  /// Every request this service made, with the tokens the provider reported. Read it after a
  /// photo to record what it cost (Smart mode's two requests land in the same list).
  final List<AiCall> calls;

  final VisionProvider provider;
  final String apiKey;
  final String model;
  final http.Client _client;

  static const _claudeVersion = '2026-10-21';

  static const instructions = '''
You are a meticulous registered dietitian analysing a photo of a meal.
Identify every distinct food or drink item that is visible. For each item provide:
- name: a short, specific description in sentence case (e.g. "Grilled chicken breast", "Steamed white rice").
- estimated_grams: the edible portion weight in grams. Use the plate, cutlery, hands and packaging as scale references.
- calories, protein_g, carbs_g, fat_g, fiber_g (dietary fibre), sugar_g (total sugars), sat_fat_g (saturated fat), sodium_mg: values for that whole portion, based on standard food-composition data (e.g. USDA FoodData Central). Account for visible oils, sauces and dressings.
- fruit_veg_percent: 0-100, the share of the item's weight that is fruit, vegetables, nuts or legumes.
- confidence: 0.0–1.0 for how sure you are about the identification and portion size.
- dish: the name a person would log the whole dish as, e.g. "Meat lovers pizza", "Chicken Caesar salad", "Big Mac meal". Break a mixed dish into its components when they are visually distinguishable (base, cheese, each topping, sauce), and give every component the same dish. A food on its own (an apple, a glass of milk) uses its own name as its dish.
Ignore plates, cutlery and inedible packaging. If no food is visible, return an empty items array.
Put a single-sentence caveat in "notes" (e.g. likely hidden ingredients), or an empty string.
Respond with JSON only.''';

  /// Gemini uses an OpenAPI subset with upper-case type names; OpenAI strict mode requires
  /// `additionalProperties: false` and every key in `required`.
  static Map<String, dynamic> responseSchema(VisionProvider provider) {
    final gemini = provider == VisionProvider.gemini;
    String type(String n) => gemini ? n.toUpperCase() : n;
    Map<String, dynamic> object(Map<String, dynamic> props, List<String> keys) => {
      'type': type('object'),
      'properties': props,
      'required': keys,
      if (gemini) 'propertyOrdering': keys else 'additionalProperties': false,
    };
    final string = {'type': type('string')};
    final number = {'type': type('number')};
    const itemKeys = [
      'name',
      'dish',
      'estimated_grams',
      'calories',
      'protein_g',
      'carbs_g',
      'fat_g',
      'fiber_g',
      'sugar_g',
      'sat_fat_g',
      'sodium_mg',
      'fruit_veg_percent',
      'confidence',
    ];
    final item = object({
      'name': string,
      'dish': string,
      'estimated_grams': number,
      'calories': number,
      'protein_g': number,
      'carbs_g': number,
      'fat_g': number,
      'fiber_g': number,
      'sugar_g': number,
      'sat_fat_g': number,
      'sodium_mg': number,
      'fruit_veg_percent': number,
      'confidence': number,
    }, itemKeys);
    return object(
      {
        'items': {'type': type('array'), 'items': item},
        'notes': string,
      },
      ['items', 'notes'],
    );
  }

  AIVisionService _as(String id) =>
      AIVisionService(provider: provider, apiKey: apiKey, model: id, client: _client, calls: calls);

  Future<MealAnalysis> analyzeMeal(Uint8List jpeg, {String? hint}) async {
    if (apiKey.trim().isEmpty) throw VisionException.missingKey;
    if (model == AiModel.smartId) {
      // Haiku first (about 1/35 of Opus's price); Opus only when Haiku isn't sure or fails.
      try {
        final quick = await _as(AiModel.quickModel).analyzeMeal(jpeg, hint: hint);
        if (!quick.needsCarefulLook) return quick;
      } on VisionException catch (e) {
        if (_isConnection(e)) rethrow;
      }
      final careful = await _as(AiModel.carefulModel).analyzeMeal(jpeg, hint: hint);
      return careful.copyWith(escalated: true);
    }
    final b64 = base64Encode(jpeg);
    var userText = 'Analyse this meal photo and return the nutrition estimate.';
    final h = hint?.trim();
    if (h != null && h.isNotEmpty) userText += ' Additional context from the user: $h';
    final raw = switch (provider) {
      VisionProvider.gemini => await _gemini(b64, userText, instructions, responseSchema(provider)),
      VisionProvider.openAI => await _openAI(b64, userText, instructions, responseSchema(provider), 'meal_analysis'),
      VisionProvider.claude => await _claude(b64, userText, instructions, responseSchema(provider)),
    };
    return decodeAnalysis(raw).copyWith(answeredBy: model);
  }

  /// Re-estimates a meal after the user corrects it ("that was a large bowl", "no dressing").
  /// The photo goes again with the current items, so the model can re-judge portions against
  /// the plate. Smart mode asks whichever model gave the estimate being corrected.
  Future<MealAnalysis> refineMeal(Uint8List jpeg, {required MealAnalysis previous, required String correction}) async {
    if (apiKey.trim().isEmpty) throw VisionException.missingKey;
    if (model == AiModel.smartId) {
      final id = previous.answeredBy.startsWith('claude-') ? previous.answeredBy : AiModel.quickModel;
      return _as(id).refineMeal(jpeg, previous: previous, correction: correction);
    }
    final b64 = base64Encode(jpeg);
    final userText = refinePrompt(previous, correction);
    final raw = switch (provider) {
      VisionProvider.gemini => await _gemini(b64, userText, instructions, responseSchema(provider)),
      VisionProvider.openAI => await _openAI(b64, userText, instructions, responseSchema(provider), 'meal_analysis'),
      VisionProvider.claude => await _claude(b64, userText, instructions, responseSchema(provider)),
    };
    return decodeAnalysis(raw).copyWith(answeredBy: model);
  }

  /// The earlier items, as the user may have edited them, plus their correction.
  static String refinePrompt(MealAnalysis previous, String correction) {
    final items = [
      for (final i in previous.items)
        '- ${i.name}${i.dishName == i.name ? '' : ' (part of ${i.dishName})'}: ${i.grams.round()} g, ${i.calories.round()} kcal, '
            'P ${i.protein.round()} g, C ${i.carbs.round()} g, F ${i.fat.round()} g',
    ].join('\n');
    return 'Analyse this meal photo and return the nutrition estimate.\n'
        'An earlier estimate listed:\n$items\n'
        'The person who ate it says: "${correction.trim()}"\n'
        'Re-estimate the whole meal with that in mind: change portion sizes, remove or add items, or '
        'change ingredients or cooking method as they describe. Keep items they did not mention as they '
        'were unless the correction affects them. Return every item in the meal, not only the changed ones.';
  }

  // ---- Spoken meals ----

  static const spokenInstructions = '''
You are a meticulous registered dietitian. The user describes, in their own words, what they ate,
usually by voice, so expect speech-to-text slips ("to eggs" for "two eggs"), filler words and
no punctuation. Turn it into food items with nutrition estimates.
For each distinct food or drink provide:
- meal: "breakfast", "lunch", "dinner" or "snack", from what they said ("for lunch I had...").
  If they don't say, use the time of day you're given: before 11 am breakfast, 11 am to 3 pm lunch,
  5 to 10 pm dinner, otherwise snack.
- name: short and specific, as they described it, in sentence case (e.g. "Scrambled eggs", "Flat white with full-cream milk").
- estimated_grams: the edible weight (millilitres for drinks). Use the amounts they gave
  ("two slices", "a large bowl", "300 g"); otherwise a typical single serve.
- calories, protein_g, carbs_g, fat_g, fiber_g, sugar_g, sat_fat_g (saturated fat) and sodium_mg
  for that whole portion, from standard food-composition data (e.g. AUSNUT, USDA FoodData Central).
- fruit_veg_percent: 0-100, the share of the item's weight that is fruit, vegetables, nuts or legumes.
- confidence 0.0-1.0: how sure you are of the food and the amount.
Split mixed meals into their parts when they're named ("toast with butter" is toast and butter).
Only include foods they actually said they ate; never invent sides. Plain or sparkling water with
no calories is still an item, named with the word "water".
Put a single-sentence note in "notes" about anything you had to assume, or an empty string.
Respond with JSON only.''';

  static Map<String, dynamic> spokenSchema(VisionProvider provider) {
    final gemini = provider == VisionProvider.gemini;
    String type(String n) => gemini ? n.toUpperCase() : n;
    Map<String, dynamic> object(Map<String, dynamic> props, List<String> keys) => {
      'type': type('object'),
      'properties': props,
      'required': keys,
      if (gemini) 'propertyOrdering': keys else 'additionalProperties': false,
    };
    final string = {'type': type('string')};
    final number = {'type': type('number')};
    const itemKeys = [
      'meal',
      'name',
      'estimated_grams',
      'calories',
      'protein_g',
      'carbs_g',
      'fat_g',
      'fiber_g',
      'sugar_g',
      'sat_fat_g',
      'sodium_mg',
      'fruit_veg_percent',
      'confidence',
    ];
    final item = object({
      'meal': {
        'type': type('string'),
        'enum': ['breakfast', 'lunch', 'dinner', 'snack'],
      },
      'name': string,
      'estimated_grams': number,
      'calories': number,
      'protein_g': number,
      'carbs_g': number,
      'fat_g': number,
      'fiber_g': number,
      'sugar_g': number,
      'sat_fat_g': number,
      'sodium_mg': number,
      'fruit_veg_percent': number,
      'confidence': number,
    }, itemKeys);
    return object(
      {
        'items': {'type': type('array'), 'items': item},
        'notes': string,
      },
      ['items', 'notes'],
    );
  }

  /// Turns "for breakfast I had two eggs on toast, lunch was a chicken salad..." into items,
  /// each with the meal it belongs to. [now] tells the model the time of day for anything
  /// said without a meal. Text only, so it costs a fraction of a photo.
  Future<SpokenMeals> analyzeSpokenMeals(String said, {required DateTime now, MealType? meal}) async {
    if (apiKey.trim().isEmpty) throw VisionException.missingKey;
    if (said.trim().isEmpty) throw const VisionException('Say or type what you ate first.');
    if (model == AiModel.smartId) {
      try {
        final quick = await _as(AiModel.quickModel).analyzeSpokenMeals(said, now: now, meal: meal);
        if (!quick.needsCarefulLook) return quick;
      } on VisionException catch (e) {
        if (_isConnection(e)) rethrow;
      }
      return _as(AiModel.carefulModel).analyzeSpokenMeals(said, now: now, meal: meal);
    }
    final h = now.hour, m = now.minute.toString().padLeft(2, '0');
    final userText =
        'It is $h:$m now. What I ate: "${said.trim()}"'
        '${meal == null ? '' : ' Anything I didn’t name a meal for was ${meal == MealType.snack ? 'a snack' : meal.name}.'}';
    final raw = switch (provider) {
      VisionProvider.gemini => await _gemini(null, userText, spokenInstructions, spokenSchema(provider)),
      VisionProvider.openAI => await _openAI(
        null,
        userText,
        spokenInstructions,
        spokenSchema(provider),
        'spoken_meals',
      ),
      VisionProvider.claude => await _claude(null, userText, spokenInstructions, spokenSchema(provider)),
    };
    final out = decodeSpokenMeals(raw);
    return SpokenMeals(items: out.items, notes: out.notes, answeredBy: model);
  }

  static SpokenMeals decodeSpokenMeals(String raw) {
    final map = _jsonObject(raw);
    final notes = (map['notes'] is String ? map['notes'] as String : '').trim();
    final items = <SpokenItem>[];
    // Each item goes through the meal-photo decoder on its own, so it's cleaned the same way
    // and keeps its own meal, even when the same food is eaten twice in a day.
    for (final r in (map['items'] is List ? map['items'] as List : const []).whereType<Map>()) {
      final one = decodeAnalysis(
        jsonEncode({
          'items': [r],
          'notes': '',
        }),
      ).items;
      if (one.isEmpty) continue;
      items.add(SpokenItem(meal: MealType.parse(r['meal'] as String?), food: one.first));
    }
    return SpokenMeals(items: items, notes: notes);
  }

  // ---- Missing detail ----

  static const detailInstructions = '''
You are a meticulous registered dietitian. You're given a food someone logged: its name, brand,
the portion, and the calories and macros recorded for that portion. The weight, fibre or sugar
wasn't recorded. Using standard food-composition data (e.g. AUSNUT, USDA FoodData Central) and
the calories given, return for that same portion:
- grams: its edible weight in grams (millilitres for drinks).
- fiber_g: dietary fibre in grams.
- sugar_g: total sugars in grams.
- sat_fat_g: saturated fat in grams.
- sodium_mg: sodium in milligrams.
- fruit_veg_percent: 0-100, the share of its weight that is fruit, vegetables, nuts or legumes.
- kind: "drink" for beverages, "fatty" for cheeses, oils, butter, margarine and spreads, otherwise "food".
- confidence: 0.0-1.0.
Keep fibre and sugar each no more than the carbohydrate given, and saturated fat no more than the
fat given. Respond with JSON only.''';

  static Map<String, dynamic> detailSchema(VisionProvider provider) {
    final gemini = provider == VisionProvider.gemini;
    String type(String n) => gemini ? n.toUpperCase() : n;
    const keys = ['grams', 'fiber_g', 'sugar_g', 'sat_fat_g', 'sodium_mg', 'fruit_veg_percent', 'kind', 'confidence'];
    final number = {'type': type('number')};
    return {
      'type': type('object'),
      'properties': {
        'grams': number,
        'fiber_g': number,
        'sugar_g': number,
        'sat_fat_g': number,
        'sodium_mg': number,
        'fruit_veg_percent': number,
        'kind': {
          'type': type('string'),
          'enum': ['food', 'drink', 'fatty'],
        },
        'confidence': number,
      },
      'required': keys,
      if (gemini) 'propertyOrdering': keys else 'additionalProperties': false,
    };
  }

  /// Fills a logged food's missing weight, fibre and sugar. A small text request: Smart mode
  /// sends it straight to the quick model.
  Future<FoodDetail> fillDetail({
    required String name,
    String? brand,
    required String portion,
    required Nutrients n,
  }) async {
    if (apiKey.trim().isEmpty) throw VisionException.missingKey;
    if (model == AiModel.smartId) {
      return _as(AiModel.quickModel).fillDetail(name: name, brand: brand, portion: portion, n: n);
    }
    final text =
        'Food: $name${brand == null || brand.isEmpty ? '' : ' ($brand)'}. Portion: $portion. '
        'Recorded for that portion: ${n.calories.round()} kcal, protein ${_g(n.protein)} g, '
        'carbohydrate ${_g(n.carbs)} g, fat ${_g(n.fat)} g.';
    final raw = switch (provider) {
      VisionProvider.gemini => await _gemini(null, text, detailInstructions, detailSchema(provider)),
      VisionProvider.openAI => await _openAI(null, text, detailInstructions, detailSchema(provider), 'food_detail'),
      VisionProvider.claude => await _claude(null, text, detailInstructions, detailSchema(provider)),
    };
    return decodeDetail(raw, n);
  }

  static String _g(double v) => v >= 10 ? v.round().toString() : v.toStringAsFixed(1);

  /// Reads the answer, keeping fibre and sugar within the carbohydrate and the weight
  /// believable for the calories (between 0.05 and 9 kcal per gram).
  static FoodDetail decodeDetail(String raw, Nutrients n) {
    final map = _jsonObject(raw);
    double? num(String k) {
      final v = lossyDouble(map[k]);
      return v == null || !v.isFinite || v < 0 ? null : v;
    }

    var grams = num('grams');
    if (grams != null && (grams <= 0 || n.calories / grams > 9 || n.calories / grams < 0.05)) grams = null;
    final fiber = num('fiber_g')?.clamp(0, n.carbs).toDouble();
    final sugar = num('sugar_g')?.clamp(0, n.carbs).toDouble();
    final satFat = num('sat_fat_g')?.clamp(0, n.fat).toDouble();
    final sodium = num('sodium_mg')?.clamp(0, 50000).toDouble();
    final fruitVeg = num('fruit_veg_percent')?.clamp(0, 100).toDouble();
    if (grams == null && fiber == null && sugar == null && satFat == null && sodium == null) {
      throw VisionException.invalidJson;
    }
    return FoodDetail(
      grams: grams,
      fiber: fiber,
      sugar: sugar,
      satFat: satFat,
      sodium: sodium,
      fruitVeg: fruitVeg,
      kind: FoodKind.parse(map['kind'] as String?),
    );
  }

  /// Errors Opus would hit too (no connection, bad key, rate limit): don't pay for a second try.
  static bool _isConnection(VisionException e) =>
      e.message.startsWith("Couldn’t reach") || RegExp(r'failed \((401|403|429)\)').hasMatch(e.message);

  Future<String> _gemini(String? b64, String userText, String system, Map<String, dynamic> schema) async {
    final body = {
      'systemInstruction': {
        'parts': [
          {'text': system},
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': userText},
            if (b64 != null)
              {
                'inlineData': {'mimeType': 'image/jpeg', 'data': b64},
              },
          ],
        },
      ],
      'generationConfig': {'temperature': 0.2, 'responseMimeType': 'application/json', 'responseSchema': schema},
    };
    final json = await _post(
      Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/${Uri.encodeComponent(model)}:generateContent',
      ),
      {'x-goog-api-key': apiKey},
      body,
    );
    final meta = json['usageMetadata'] as Map?;
    calls.add(
      AiCall(
        model: model,
        inputTokens: ((meta?['promptTokenCount'] as num?) ?? 0).toInt(),
        outputTokens: (((meta?['candidatesTokenCount'] as num?) ?? 0) + ((meta?['thoughtsTokenCount'] as num?) ?? 0))
            .toInt(),
      ),
    );
    final reason = (json['promptFeedback'] as Map?)?['blockReason'];
    if (reason != null) throw VisionException('The AI service declined this image ($reason).');
    final candidates = json['candidates'] as List?;
    final parts = ((candidates?.firstOrNull as Map?)?['content'] as Map?)?['parts'] as List?;
    final text = (parts ?? const []).map((p) => (p as Map)['text'] as String? ?? '').join();
    if (text.isEmpty) throw VisionException.empty;
    return text;
  }

  Future<String> _openAI(String? b64, String userText, String system, Map<String, dynamic> schema, String name) async {
    final body = {
      'model': model,
      'messages': [
        {'role': 'system', 'content': system},
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': userText},
            if (b64 != null)
              {
                'type': 'image_url',
                'image_url': {'url': 'data:image/jpeg;base64,$b64', 'detail': 'high'},
              },
          ],
        },
      ],
      'response_format': {
        'type': 'json_schema',
        'json_schema': {'name': name, 'strict': true, 'schema': schema},
      },
    };
    final json = await _post(Uri.parse('https://api.openai.com/v1/chat/completions'), {
      'Authorization': 'Bearer $apiKey',
    }, body);
    final u = json['usage'] as Map?;
    calls.add(
      AiCall(
        model: model,
        inputTokens: ((u?['prompt_tokens'] as num?) ?? 0).toInt(),
        outputTokens: ((u?['completion_tokens'] as num?) ?? 0).toInt(),
      ),
    );
    final message = ((json['choices'] as List?)?.firstOrNull as Map?)?['message'] as Map?;
    if (message == null) throw VisionException.empty;
    final refusal = message['refusal'] as String?;
    if (refusal != null && refusal.isNotEmpty) throw VisionException('The AI service declined this image ($refusal).');
    final content = message['content'] as String?;
    if (content == null || content.isEmpty) throw VisionException.empty;
    return content;
  }

  // ---- Claude (Anthropic Messages API, raw HTTP: there is no official Dart SDK) ----

  /// Sends the photo as a base64 image block and constrains the reply to [schema] with
  /// structured outputs. Thinking is always on for Claude Opus 5.5; effort is set explicitly
  /// (its default is medium). `fallbacks: "default"` lets Anthropic re-run a declined request on
  /// its recommended fallback model instead of returning the refusal.
  Future<String> _claude(String? b64, String userText, String system, Map<String, dynamic> schema) async {
    final body = {
      'model': model,
      'max_tokens': 16000,
      'system': system,
      'messages': [
        {
          'role': 'user',
          'content': [
            if (b64 != null)
              {
                'type': 'image',
                'source': {'type': 'base64', 'media_type': 'image/jpeg', 'data': b64},
              },
            {'type': 'text', 'text': userText},
          ],
        },
      ],
      'output_config': {
        'effort': 'medium',
        'format': {'type': 'json_schema', 'schema': schema},
      },
      // Server-side fallback exists for Opus and Sonnet; Haiku returns the refusal as-is.
      if (!model.startsWith('claude-haiku')) 'fallbacks': 'default',
    };
    final json = await _post(
      Uri.parse('https://api.anthropic.com/v1/messages'),
      {
        'x-api-key': apiKey,
        'anthropic-version': _claudeVersion,
        if (!model.startsWith('claude-haiku')) 'anthropic-beta': 'server-side-fallback-2026-07-01',
        // The web build calls the API straight from the browser with the user's own key.
        if (kIsWeb) 'anthropic-dangerous-direct-browser-access': 'true',
      },
      body,
      timeout: const Duration(seconds: 120),
    );
    // Recorded before reading the answer: a declined request is still billed.
    final u = json['usage'] as Map?;
    calls.add(
      AiCall(
        model: (json['model'] as String?) ?? model, // a fallback may have answered
        inputTokens:
            (((u?['input_tokens'] as num?) ?? 0) +
                    ((u?['cache_creation_input_tokens'] as num?) ?? 0) +
                    ((u?['cache_read_input_tokens'] as num?) ?? 0))
                .toInt(),
        outputTokens: ((u?['output_tokens'] as num?) ?? 0).toInt(),
      ),
    );
    return claudeText(json);
  }

  /// Asks the provider whether it accepts [key], by listing its models: free, and it sends
  /// nothing of the user's. Throws a [VisionException] saying what's wrong.
  static Future<void> checkKey(VisionProvider provider, String key, {http.Client? client}) async {
    final (url, headers) = switch (provider) {
      VisionProvider.claude => (
        'https://api.anthropic.com/v1/models?limit=1',
        {
          'x-api-key': key,
          'anthropic-version': _claudeVersion,
          if (kIsWeb) 'anthropic-dangerous-direct-browser-access': 'true',
        },
      ),
      VisionProvider.gemini => (
        'https://generativelanguage.googleapis.com/v1beta/models?pageSize=1',
        {'x-goog-api-key': key},
      ),
      VisionProvider.openAI => ('https://api.openai.com/v1/models', {'Authorization': 'Bearer $key'}),
    };
    final c = client ?? http.Client();
    final http.Response res;
    try {
      res = await c.get(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw const VisionException('Couldn’t reach the AI service to test it. Check your connection.');
    } finally {
      if (client == null) c.close();
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    // Google answers 400 for a key it doesn't know.
    final refused =
        const {401, 403}.contains(res.statusCode) || provider == VisionProvider.gemini && res.statusCode == 400;
    throw VisionException(
      refused
          ? '${provider.displayName} didn’t accept this key. Check you copied all of it.'
          : 'Couldn’t test the key just now (${res.statusCode}). Try again in a minute.',
    );
  }

  /// Pulls the JSON text out of a Messages API response, checking the stop reason first.
  static String claudeText(Map<String, dynamic> json) {
    final stop = json['stop_reason'];
    if (stop == 'refusal') {
      final category = (json['stop_details'] as Map?)?['category'];
      throw VisionException('Claude declined this image${category == null ? '' : ' ($category)'}.');
    }
    if (stop == 'max_tokens') {
      throw const VisionException('The AI reply was cut off. Please try again.');
    }
    final content = json['content'] is List ? json['content'] as List : const [];
    final text = content
        .whereType<Map>()
        .where((b) => b['type'] == 'text')
        .map((b) => b['text'] as String? ?? '')
        .join();
    if (text.trim().isEmpty) throw VisionException.empty;
    return text;
  }

  Future<Map<String, dynamic>> _post(
    Uri url,
    Map<String, String> headers,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final http.Response res;
    try {
      res = await _client
          .post(url, headers: {'Content-Type': 'application/json', ...headers}, body: jsonEncode(body))
          .timeout(timeout);
    } catch (_) {
      throw const VisionException("Couldn’t reach the AI service. Check your connection and try again.");
    }
    Map<String, dynamic>? json;
    try {
      json = (jsonDecode(utf8.decode(res.bodyBytes)) as Map).cast<String, dynamic>();
    } catch (_) {}
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final msg = ((json?['error'] as Map?)?['message'] as String?) ?? 'HTTP ${res.statusCode}';
      throw VisionException('AI request failed (${res.statusCode}): $msg');
    }
    if (json == null) throw VisionException.empty;
    return json;
  }

  // ---- Body fat ----

  static const reportInstructions = """
You read a body composition report, or a screenshot of a body-composition app or smart scale (InBody, DEXA, BodPod,
Tanita, Withings, Garmin, Samsung Health, Apple Health and similar), and transcribe the numbers exactly.
Return:
- body_fat_percent: percent body fat (PBF, Body Fat %, Total Body Fat %). For DEXA use the total-body figure, not a
  region. 0 if no percentage is shown. Never return body fat MASS (kg or lb) here.
- weight_kg: body weight in kg (convert from lb if printed in lb), or 0.
- lean_mass_kg: lean body mass or fat-free mass in kg, or 0.
- muscle_mass_kg: skeletal muscle mass in kg, or 0.
- measured_on: the test date as YYYY-MM-DD, or "" if none is shown.
- device: the device or app name as printed (e.g. "InBody 570"), or "".
- readable: true if the body fat percentage was printed clearly.
If a history of several tests is shown, use the most recent. Use only printed numbers; never estimate.
Respond with JSON only.""";

  static Map<String, dynamic> reportSchema(VisionProvider provider) {
    final gemini = provider == VisionProvider.gemini;
    String type(String n) => gemini ? n.toUpperCase() : n;
    const keys = [
      'body_fat_percent',
      'weight_kg',
      'lean_mass_kg',
      'muscle_mass_kg',
      'measured_on',
      'device',
      'readable',
    ];
    final string = {'type': type('string')};
    final number = {'type': type('number')};
    return {
      'type': type('object'),
      'properties': {
        'body_fat_percent': number,
        'weight_kg': number,
        'lean_mass_kg': number,
        'muscle_mass_kg': number,
        'measured_on': string,
        'device': string,
        'readable': {'type': type('boolean')},
      },
      'required': keys,
      if (gemini) 'propertyOrdering': keys else 'additionalProperties': false,
    };
  }

  Future<BodyReportReading> readBodyReport(Uint8List jpeg) async {
    if (apiKey.trim().isEmpty) throw VisionException.missingKey;
    if (model == AiModel.smartId) {
      // Transcribing printed numbers: Opus only if Haiku couldn't read the figure.
      try {
        final quick = await _as(AiModel.quickModel).readBodyReport(jpeg);
        if (quick.readable) return quick;
      } on VisionException catch (e) {
        if (_isConnection(e)) rethrow;
      }
      return _as(AiModel.carefulModel).readBodyReport(jpeg);
    }
    final b64 = base64Encode(jpeg);
    const text = 'Transcribe the body composition numbers from this report.';
    final raw = switch (provider) {
      VisionProvider.gemini => await _gemini(b64, text, reportInstructions, reportSchema(provider)),
      VisionProvider.openAI => await _openAI(b64, text, reportInstructions, reportSchema(provider), 'body_report'),
      VisionProvider.claude => await _claude(b64, text, reportInstructions, reportSchema(provider)),
    };
    return decodeReport(raw).withModel(model);
  }

  static Map _jsonObject(String raw) {
    var text = raw.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) text = text.substring(start, end + 1);
    final Object? json;
    try {
      json = jsonDecode(text);
    } catch (_) {
      throw VisionException.invalidJson;
    }
    if (json is! Map) throw VisionException.invalidJson;
    return json;
  }

  static BodyReportReading decodeReport(String raw) {
    final map = _jsonObject(raw);
    double? positive(String k) {
      final v = lossyDouble(map[k]);
      return (v == null || v <= 0) ? null : v;
    }

    final pct = positive('body_fat_percent');
    if (pct == null || pct < 2 || pct > 70) {
      throw const VisionException(
        "Couldn’t find a body fat percentage. Use a screenshot where the body fat % is visible.",
      );
    }
    final date = DateTime.tryParse((map['measured_on'] is String ? map['measured_on'] as String : '').trim());
    final now = DateTime.now();
    return BodyReportReading(
      percent: pct,
      weightKg: positive('weight_kg'),
      leanKg: positive('lean_mass_kg'),
      muscleKg: positive('muscle_mass_kg'),
      // A date in the future or before 2000 is a misread; fall back to today.
      measuredOn: date != null && !date.isAfter(now) && date.year >= 2000 ? date : null,
      device: (map['device'] is String ? map['device'] as String : '').trim(),
      readable: map['readable'] != false,
    );
  }

  static const physiqueInstructions = """
You estimate body fat percentage from a photo of a person, the way an experienced coach compares a physique with
reference photos. Use visible muscle and abdominal definition, vascularity, and fat distribution at the waist, hips,
chest and arms, together with the sex, age, height and weight you are given.
Return:
- usable: false if no person's torso is clearly visible, the photo is too dark or blurry, more than one person is
  the subject, or the person appears to be under 18. Then use 0 for the numbers and give the reason in notes.
- estimate_percent: your best single estimate.
- low_percent and high_percent: a range you are about 80% sure contains the true value, at least 4 points wide and
  wider for loose clothing, poor light or an unusual angle.
- confidence: 0.0–1.0.
- notes: one short, neutral sentence on what limited the estimate (e.g. "A loose shirt hides the waist."), or "".
Never comment on attractiveness, and give no health or diet advice. Respond with JSON only.""";

  static Map<String, dynamic> physiqueSchema(VisionProvider provider) {
    final gemini = provider == VisionProvider.gemini;
    String type(String n) => gemini ? n.toUpperCase() : n;
    const keys = ['usable', 'estimate_percent', 'low_percent', 'high_percent', 'confidence', 'notes'];
    final number = {'type': type('number')};
    return {
      'type': type('object'),
      'properties': {
        'usable': {'type': type('boolean')},
        'estimate_percent': number,
        'low_percent': number,
        'high_percent': number,
        'confidence': number,
        'notes': {'type': type('string')},
      },
      'required': keys,
      if (gemini) 'propertyOrdering': keys else 'additionalProperties': false,
    };
  }

  /// [context] is what the model is told about the person, e.g. "Female, 30, 170 cm, 70 kg".
  Future<BodyFatEstimate> estimateBodyFat(Uint8List jpeg, {required String context}) async {
    if (apiKey.trim().isEmpty) throw VisionException.missingKey;
    if (model == AiModel.smartId) {
      // Judging a physique is hard: Opus takes over when Haiku's range is wide or it's unsure.
      try {
        final quick = await _as(AiModel.quickModel).estimateBodyFat(jpeg, context: context);
        if (!quick.needsCarefulLook) return quick;
      } on VisionException catch (e) {
        if (_isConnection(e)) rethrow;
      }
      return _as(AiModel.carefulModel).estimateBodyFat(jpeg, context: context);
    }
    final b64 = base64Encode(jpeg);
    final text = 'Estimate the body fat percentage of the person in this photo. About them: $context.';
    final raw = switch (provider) {
      VisionProvider.gemini => await _gemini(b64, text, physiqueInstructions, physiqueSchema(provider)),
      VisionProvider.openAI => await _openAI(b64, text, physiqueInstructions, physiqueSchema(provider), 'body_fat'),
      VisionProvider.claude => await _claude(b64, text, physiqueInstructions, physiqueSchema(provider)),
    };
    return decodeEstimate(raw).withModel(model);
  }

  static BodyFatEstimate decodeEstimate(String raw) {
    final map = _jsonObject(raw);
    final notes = (map['notes'] is String ? map['notes'] as String : '').trim();
    final pct = lossyDouble(map['estimate_percent']) ?? 0;
    if (map['usable'] == false || pct < 3 || pct > 70) {
      throw VisionException(
        notes.isNotEmpty ? notes : 'Couldn’t estimate from that photo. Try one with your whole torso in good light.',
      );
    }
    var lo = lossyDouble(map['low_percent']) ?? pct - 2;
    var hi = lossyDouble(map['high_percent']) ?? pct + 2;
    // Keep the guess inside its range, and the range at least 4 points wide.
    if (lo > pct) lo = pct;
    if (hi < pct) hi = pct;
    if (hi - lo < 4) {
      final pad = (4 - (hi - lo)) / 2;
      lo -= pad;
      hi += pad;
    }
    return BodyFatEstimate(
      percent: pct,
      low: lo.clamp(2, 70).toDouble(),
      high: hi.clamp(2, 70).toDouble(),
      confidence: (lossyDouble(map['confidence']) ?? 0.5).clamp(0, 1).toDouble(),
      notes: notes,
    );
  }

  // ---- Nutrition label ----

  static const labelInstructions = '''
You read a photo of a packaged food's nutrition facts panel and transcribe it exactly.
Return:
- product_name and brand if they are visible on the package, else empty strings.
- serving_size: the serving size text as printed (e.g. "2 tbsp (32 g)"), or "" if none.
- serving_grams: grams (or ml) in one serving, or 0 if not printed.
- basis: "serving" if the values you report are per serving, "100g" if per 100 g / 100 ml.
  Prefer per-serving values when the label shows both. Australian/NZ panels list "Avg. Quantity per Serving"
  then "per 100 g": use the per-serving column; their energy is usually in kJ, sometimes with Cal in brackets,
  and fat is written "Fat, total".
- energy: the energy number exactly as printed, and energy_unit: "kcal" or "kJ". If both are printed, give the kcal figure.
- protein_g, carbs_g (total carbohydrate), fat_g (total fat), fiber_g (dietary fibre), sugar_g (total sugars; "sugars" on Australian panels). Use 0 for fibre or sugars only when the panel doesn't list them.
- sat_fat_g (saturated fat; "– saturated" on Australian panels) and sodium_mg (sodium in milligrams; if only salt is printed, salt ÷ 2.5 × 1000).
- readable: true if the panel was legible, false if you had to guess.
Never estimate from the look of the food. Use only the printed numbers. Respond with JSON only.''';

  static Map<String, dynamic> labelSchema(VisionProvider provider) {
    final gemini = provider == VisionProvider.gemini;
    String type(String n) => gemini ? n.toUpperCase() : n;
    const keys = [
      'product_name',
      'brand',
      'serving_size',
      'serving_grams',
      'basis',
      'energy',
      'energy_unit',
      'protein_g',
      'carbs_g',
      'fat_g',
      'fiber_g',
      'sugar_g',
      'sat_fat_g',
      'sodium_mg',
      'readable',
    ];
    final string = {'type': type('string')};
    final number = {'type': type('number')};
    return {
      'type': type('object'),
      'properties': {
        'product_name': string,
        'brand': string,
        'serving_size': string,
        'serving_grams': number,
        'basis': {
          'type': type('string'),
          'enum': ['serving', '100g'],
        },
        'energy': number,
        'energy_unit': {
          'type': type('string'),
          'enum': ['kcal', 'kJ'],
        },
        'protein_g': number,
        'carbs_g': number,
        'fat_g': number,
        'fiber_g': number,
        'sugar_g': number,
        'sat_fat_g': number,
        'sodium_mg': number,
        'readable': {'type': type('boolean')},
      },
      'required': keys,
      if (gemini) 'propertyOrdering': keys else 'additionalProperties': false,
    };
  }

  Future<LabelReading> readNutritionLabel(Uint8List jpeg) async {
    if (apiKey.trim().isEmpty) throw VisionException.missingKey;
    if (model == AiModel.smartId) {
      // Reading printed numbers is easy work: Opus only if Haiku couldn't read the panel.
      try {
        final quick = await _as(AiModel.quickModel).readNutritionLabel(jpeg);
        if (quick.readable) return quick;
      } on VisionException catch (e) {
        if (_isConnection(e)) rethrow;
      }
      return _as(AiModel.carefulModel).readNutritionLabel(jpeg);
    }
    final b64 = base64Encode(jpeg);
    const text = 'Transcribe this nutrition facts label.';
    final raw = switch (provider) {
      VisionProvider.gemini => await _gemini(b64, text, labelInstructions, labelSchema(provider)),
      VisionProvider.openAI => await _openAI(b64, text, labelInstructions, labelSchema(provider), 'nutrition_label'),
      VisionProvider.claude => await _claude(b64, text, labelInstructions, labelSchema(provider)),
    };
    return decodeLabel(raw).withModel(model);
  }

  static LabelReading decodeLabel(String raw) {
    var text = raw.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) text = text.substring(start, end + 1);
    final Object? json;
    try {
      json = jsonDecode(text);
    } catch (_) {
      throw VisionException.invalidJson;
    }
    if (json is! Map) throw VisionException.invalidJson;
    final Map map = json;
    String str(String k) => (map[k] is String ? map[k] as String : '').trim();
    // Stored as kcal; a kJ-only label is converted here and shown in the user's unit later.
    final energy = lossyDouble(json['energy']) ?? lossyDouble(json['calories']) ?? 0;
    final printedKJ = str('energy_unit').toLowerCase() == 'kj';
    final n = Nutrients(
      calories: printedKJ ? energy / kilojoulesPerKcal : energy,
      protein: lossyDouble(json['protein_g']) ?? 0,
      carbs: lossyDouble(json['carbs_g']) ?? 0,
      fat: lossyDouble(json['fat_g']) ?? 0,
      fiber: lossyDouble(json['fiber_g']) ?? 0,
      sugar: lossyDouble(json['sugar_g']) ?? 0,
      satFat: lossyDouble(json['sat_fat_g']) ?? 0,
      sodium: lossyDouble(json['sodium_mg']) ?? 0,
    ).sanitized;
    final grams = lossyDouble(json['serving_grams']) ?? 0;
    final per100 = str('basis') == '100g';
    if (n.calories <= 0 && n.protein <= 0 && n.carbs <= 0 && n.fat <= 0) {
      throw const VisionException("Couldn’t read any numbers from that label. Try a sharper, closer photo.");
    }
    // Hand back per-serving values; convert from per-100 g when the serving weight is known.
    final perServing = per100 && grams > 0 ? n * (grams / 100) : n;
    return LabelReading(
      name: sentenceCase(str('product_name')),
      brand: str('brand'),
      servingDescription: per100 && grams <= 0
          ? '100 g'
          : (str('serving_size').isEmpty ? 'serving' : str('serving_size')),
      servingGrams: grams > 0 ? grams : (per100 ? 100 : null),
      perServing: perServing,
      readable: json['readable'] != false,
      printedUnit: printedKJ ? EnergyUnit.kJ : EnergyUnit.kcal,
    );
  }

  /// Parses the model's JSON text, tolerating stray code fences, and drops unusable items.
  static MealAnalysis decodeAnalysis(String raw) {
    var text = raw.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) text = text.substring(start, end + 1);
    final Object? json;
    try {
      json = jsonDecode(text);
    } catch (_) {
      throw VisionException.invalidJson;
    }
    if (json is! Map) throw VisionException.invalidJson;
    final items = <DetectedFood>[];
    for (final it in (json['items'] is List ? json['items'] as List : const [])) {
      if (it is! Map) continue;
      final name = sentenceCase(it['name'] is String ? it['name'] as String : '');
      final grams = lossyDouble(it['estimated_grams']) ?? 0;
      if (name.isEmpty || !grams.isFinite || grams <= 0) continue;
      final n = Nutrients(
        calories: lossyDouble(it['calories']) ?? 0,
        protein: lossyDouble(it['protein_g']) ?? 0,
        carbs: lossyDouble(it['carbs_g']) ?? 0,
        fat: lossyDouble(it['fat_g']) ?? 0,
        fiber: lossyDouble(it['fiber_g']) ?? 0,
        sugar: lossyDouble(it['sugar_g']) ?? 0,
        satFat: lossyDouble(it['sat_fat_g']) ?? 0,
        sodium: lossyDouble(it['sodium_mg']) ?? 0,
      ).sanitized;
      final fv = lossyDouble(it['fruit_veg_percent']);
      items.add(
        DetectedFood(
          name: name,
          grams: grams,
          calories: n.calories,
          protein: n.protein,
          carbs: n.carbs,
          fat: n.fat,
          fiber: n.fiber,
          sugar: n.sugar,
          satFat: n.satFat,
          sodium: n.sodium,
          fruitVeg: fv?.clamp(0, 100).toDouble(),
          dish: it['dish'] is String ? sentenceCase(it['dish'] as String) : null,
          confidence: (lossyDouble(it['confidence']) ?? 0.5).clamp(0.0, 1.0),
        ),
      );
    }
    return MealAnalysis(items: items, notes: json['notes'] is String ? json['notes'] as String : '');
  }
}
