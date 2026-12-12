import 'dart:convert';
import 'package:flutter/services.dart';

import '../domain/models.dart';

/// Ingested OpenGym catalog holding 1,324 exercise definitions with
/// normalized taxonomy, execution instructions, and CDN demonstration media,
/// supplemented with curated movements absent from the base dataset.
abstract final class OpenGymCatalog {
  static List<Exercise>? _cached;
  static Map<String, Exercise>? _exactMap;
  static Map<String, Exercise>? _stemMap;

  static const _supplementalExercises = <Exercise>[
    Exercise(
      id: 'transmute-bird-dog',
      name: 'Bird Dog',
      category: 'strength',
      muscleGroup: 'Core',
      bodyPart: 'waist',
      equipment: 'body weight',
      targetMuscle: 'abs',
      primaryMuscles: ['abs', 'spine'],
      secondaryMuscles: ['glutes', 'shoulders'],
      instructions: [
        'Start on your hands and knees in a tabletop position with wrists under shoulders and knees under hips.',
        'Brace your core to keep your spine neutral and hips level.',
        'Simultaneously extend one arm straight forward and the opposite leg straight back until both are parallel to the floor.',
        'Pause briefly with control, return to tabletop without twisting your hips, and repeat on the opposite side.',
      ],
      imageUrl:
          'https://firebasestorage.googleapis.com/v0/b/calistree.appspot.com/o/e%2Fe0in.jpg?alt=media&token=43e4c143-ce0e-43df-b349-b4302829cf45',
      demoUrl:
          'https://firebasestorage.googleapis.com/v0/b/calistree.appspot.com/o/exerciseVideos%2Fe0in%2Fe0in-264.mp4?alt=media&token=73fbc252-86a6-4d45-8f89-f348958548cc',
      demoSourceName: 'Calistree',
    ),
  ];

  /// Curated alias map from stemmed/normalized exercise names to canonical
  /// catalog names for high-frequency movements whose short or common names
  /// otherwise collide with unintended apparatus or variants.
  static const _curatedAliases = <String, String>{
    // One-arm dumbbell row variants
    'one arm row': 'Dumbbell One Arm Bent-over Row',
    'one arm dumbbell row': 'Dumbbell One Arm Bent-over Row',
    'dumbbell one arm row': 'Dumbbell One Arm Bent-over Row',
    'single arm row': 'Dumbbell One Arm Bent-over Row',
    'single arm dumbbell row': 'Dumbbell One Arm Bent-over Row',
    'dumbbell single arm row': 'Dumbbell One Arm Bent-over Row',
    'one arm bent over row': 'Dumbbell One Arm Bent-over Row',
    'one arm dumbbell bent over row': 'Dumbbell One Arm Bent-over Row',
    'dumbbell one arm bent over row': 'Dumbbell One Arm Bent-over Row',
    'one arm bench row': 'Dumbbell One Arm Bent-over Row',
    'one arm dumbbell bench row': 'Dumbbell One Arm Bent-over Row',
    'single arm bent over row': 'Dumbbell One Arm Bent-over Row',
    'single arm bench row': 'Dumbbell One Arm Bent-over Row',

    // Dumbbell bicep curl variants
    'dumbbell curl': 'Dumbbell Biceps Curl',
    'dumbbell bicep curl': 'Dumbbell Biceps Curl',
    'standing dumbbell curl': 'Dumbbell Biceps Curl',
    'standing dumbbell bicep curl': 'Dumbbell Biceps Curl',
    'two arm dumbbell curl': 'Dumbbell Biceps Curl',
    'double dumbbell curl': 'Dumbbell Biceps Curl',
    'double dumbbell bicep curl': 'Dumbbell Biceps Curl',
    'alternating dumbbell curl': 'Dumbbell Alternate Biceps Curl',
    'alternate dumbbell curl': 'Dumbbell Alternate Biceps Curl',
    'dumbbell alternating curl': 'Dumbbell Alternate Biceps Curl',
    'dumbbell alternate curl': 'Dumbbell Alternate Biceps Curl',
    'dumbbell alternating bicep curl': 'Dumbbell Alternate Biceps Curl',
    'dumbbell alternate bicep curl': 'Dumbbell Alternate Biceps Curl',
    'alternating dumbbell bicep curl': 'Dumbbell Alternate Biceps Curl',
    'standing alternating dumbbell curl': 'Dumbbell Alternate Biceps Curl',

    // Tricep kickback variants
    'tricep kickback': 'Dumbbell Kickback',
    'dumbbell tricep kickback': 'Dumbbell Kickback',
    'dumbbell kickback': 'Dumbbell Kickback',
    'bent over tricep kickback': 'Dumbbell Kickback',
    'bent over dumbbell kickback': 'Dumbbell Kickback',
    'bench tricep kickback': 'Dumbbell Kickback',
    'one arm tricep kickback': 'Dumbbell One Arm Kickback',
    'single arm tricep kickback': 'Dumbbell One Arm Kickback',
    'one arm dumbbell kickback': 'Dumbbell One Arm Kickback',
    'single arm dumbbell kickback': 'Dumbbell One Arm Kickback',
    'one arm dumbbell tricep kickback': 'Dumbbell One Arm Kickback',
    'single arm dumbbell tricep kickback': 'Dumbbell One Arm Kickback',
    'dumbbell one arm tricep kickback': 'Dumbbell One Arm Kickback',
    'dumbbell single arm kickback': 'Dumbbell One Arm Kickback',
    'standing tricep kickback': 'Dumbbell Standing Kickback',
    'standing dumbbell kickback': 'Dumbbell Standing Kickback',
    'standing dumbbell tricep kickback': 'Dumbbell Standing Kickback',
    'two arm tricep kickback': 'Dumbbell Standing Kickback',
    'two arm dumbbell kickback': 'Dumbbell Standing Kickback',

    // Bird dog variants
    'bird dog': 'Bird Dog',
    'birddog': 'Bird Dog',
    'alternating bird dog': 'Bird Dog',
    'alternate bird dog': 'Bird Dog',
    'quadruped bird dog': 'Bird Dog',
    'bird dog hold': 'Bird Dog',
    'bird dog reach': 'Bird Dog',
    'bird dog crunch': 'Bird Dog',
  };

  static const _tokenSynonyms = <String, String>{
    'single': 'one',
    'alternating': 'alternate',
    'db': 'dumbbell',
    'bb': 'barbell',
    'biceps': 'bicep',
    'triceps': 'tricep',
  };

  static const _specializedModifiers = <String>{
    'band',
    'cable',
    'ball',
    'bosu',
    'smith',
    'sled',
    'kettlebell',
    'suspension',
    'lever',
    'trx',
    'stork',
    'lunge',
    'squat',
    'blaster',
    'stability',
    'medicine',
    'roller',
  };

  static String _clean(String s) {
    return s
        .toLowerCase()
        .replaceAll(RegExp(r'[-_/]+'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _stemWord(String w) {
    var stemmed = w;
    if (stemmed.endsWith('ies') && stemmed.length > 3) {
      stemmed = '${stemmed.substring(0, stemmed.length - 3)}y';
    } else if (stemmed.endsWith('es') &&
        !stemmed.endsWith('ses') &&
        stemmed.length > 3) {
      stemmed = stemmed.substring(0, stemmed.length - 2);
    } else if (stemmed.endsWith('s') &&
        !stemmed.endsWith('ss') &&
        stemmed.length > 2) {
      stemmed = stemmed.substring(0, stemmed.length - 1);
    }
    return _tokenSynonyms[stemmed] ?? stemmed;
  }

  static String _stem(String s) {
    final words = _clean(s).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return words.map(_stemWord).join(' ');
  }

  static void _buildIndexes(List<Exercise> exercises) {
    _exactMap = {};
    _stemMap = {};
    for (final ex in exercises) {
      final c = _clean(ex.name);
      final s = _stem(c);
      _exactMap!.putIfAbsent(c, () => ex);
      _stemMap!.putIfAbsent(s, () => ex);
    }
  }

  /// Loads all OpenGym exercises from the bundled asset plus curated
  /// supplemental entries (such as Bird Dog).
  static Future<List<Exercise>> loadAll() async {
    if (_cached != null) return _cached!;
    try {
      final jsonStr = await rootBundle.loadString(
        'assets/transmute/opengym_exercises.json',
      );
      final list = json.decode(jsonStr) as List<dynamic>;
      final loaded = list
          .map((e) => Exercise.fromJson(e as Map<String, dynamic>))
          .toList();
      final existingNames = loaded.map((e) => _clean(e.name)).toSet();
      for (final extra in _supplementalExercises) {
        if (existingNames.add(_clean(extra.name))) {
          loaded.add(extra);
        }
      }
      _cached = List<Exercise>.unmodifiable(loaded);
      _buildIndexes(_cached!);
      return _cached!;
    } catch (_) {
      return const [];
    }
  }

  /// Synchronously attempts to find the best OpenGym match for [name].
  /// Returns null if catalog is not yet loaded or no candidate matches.
  static Exercise? findMatchSync(String name) {
    if (_cached == null || _exactMap == null) return null;
    final c = _clean(name);
    if (c.isEmpty) return null;
    if (_exactMap!.containsKey(c)) return _exactMap![c];

    final s = _stem(c);
    if (_stemMap!.containsKey(s)) return _stemMap![s];

    final aliasTarget = _curatedAliases[s];
    if (aliasTarget != null) {
      final aliased =
          _exactMap![_clean(aliasTarget)] ?? _stemMap![_stem(aliasTarget)];
      if (aliased != null) return aliased;
    }

    // Token overlap matching with precision and apparatus-mismatch penalties.
    final tokens = s.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toSet();
    const noise = {
      'practice',
      'existing',
      'routine',
      'supported',
      'modified',
      'per',
      'side',
      'with',
      'on',
      'the',
      'a',
      'to',
    };
    final coreTokens = tokens.difference(noise);
    if (coreTokens.isEmpty) return null;

    Exercise? bestMatch;
    var bestScore = double.negativeInfinity;
    for (final ex in _cached!) {
      final exTokens = _stem(
        ex.name,
      ).split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toSet();
      final overlap = coreTokens.intersection(exTokens).length;
      if (overlap == 0) continue;

      final queryCoverage = overlap / coreTokens.length;
      final candidatePrecision = overlap / exTokens.length;

      // Reject weak single-word coincidences (e.g. "Bird Dog" -> "Upward Facing Dog").
      if (coreTokens.length >= 2 && overlap < 2 && queryCoverage < 0.6) {
        continue;
      }
      if (coreTokens.length == 1 && candidatePrecision < 0.5) {
        continue;
      }

      final extraTokens = exTokens.difference(coreTokens);
      final unrequestedSpecial = extraTokens
          .intersection(_specializedModifiers)
          .length;

      final score =
          (overlap * 3.0) +
          (queryCoverage * 2.5) +
          (candidatePrecision * 2.0) -
          (extraTokens.length * 0.35) -
          (unrequestedSpecial * 1.5);

      if (score > bestScore) {
        bestScore = score;
        bestMatch = ex;
      }
    }
    return bestMatch;
  }

  /// Asynchronously finds the best OpenGym match for [name].
  static Future<Exercise?> findMatch(String name) async {
    await loadAll();
    return findMatchSync(name);
  }

  /// Enriches an [exercise] with OpenGym demonstration media and execution cues
  /// if they are missing on the original record.
  static Exercise enrich(Exercise exercise) {
    final match = findMatchSync(exercise.name);
    if (match == null) return exercise;

    return Exercise(
      id: exercise.id,
      name: exercise.name,
      category: exercise.category,
      muscleGroup: exercise.muscleGroup ?? match.muscleGroup,
      bodyPart: exercise.bodyPart ?? match.bodyPart,
      equipment: exercise.equipment ?? match.equipment,
      targetMuscle: exercise.targetMuscle ?? match.targetMuscle,
      primaryMuscles: exercise.primaryMuscles.isNotEmpty
          ? exercise.primaryMuscles
          : match.primaryMuscles,
      secondaryMuscles: exercise.secondaryMuscles.isNotEmpty
          ? exercise.secondaryMuscles
          : match.secondaryMuscles,
      instructions: exercise.instructions.isNotEmpty
          ? exercise.instructions
          : match.instructions,
      imageUrl: exercise.imageUrl ?? match.imageUrl,
      gifUrl: exercise.gifUrl ?? match.gifUrl,
      demoUrl: exercise.demoUrl ?? match.demoUrl,
      demoSourceName: exercise.demoSourceName ?? match.demoSourceName ?? 'OpenGym',
    );
  }

  /// Merges server exercises with OpenGym exercises, ensuring all server
  /// exercises are enriched with OpenGym media/cues and deduplicated.
  static List<Exercise> mergeWithServerExercises({
    required List<Exercise> serverExercises,
    required List<Exercise> openGymExercises,
  }) {
    final seen = <String>{};
    final merged = <Exercise>[];

    // First, enrich and include all server exercises
    for (final s in serverExercises) {
      final enriched = enrich(s);
      final key = _clean(s.name);
      if (seen.add(key)) {
        merged.add(enriched);
      }
    }

    // Then, include all OpenGym exercises that haven't been added yet
    for (final og in openGymExercises) {
      final key = _clean(og.name);
      if (seen.add(key)) {
        merged.add(og);
      }
    }

    return merged;
  }

  /// Searches exercises matching [query] with optional [bodyPart] and [equipment] filters.
  static Future<List<Exercise>> search({
    String query = '',
    String? bodyPart,
    String? equipment,
    String? muscleGroup,
    List<Exercise>? baseExercises,
    int limit = 1500,
  }) async {
    final openGym = await loadAll();
    final all = baseExercises != null && baseExercises.isNotEmpty
        ? mergeWithServerExercises(
            serverExercises: baseExercises,
            openGymExercises: openGym,
          )
        : openGym;
    final q = query.trim().toLowerCase();
    final bp = bodyPart?.trim().toLowerCase();
    final eq = equipment?.trim().toLowerCase();
    final mg = muscleGroup?.trim().toLowerCase();

    return all.where((e) {
      if (bp != null && bp.isNotEmpty && e.bodyPart?.toLowerCase() != bp) {
        return false;
      }
      if (eq != null && eq.isNotEmpty && e.equipment?.toLowerCase() != eq) {
        return false;
      }
      if (mg != null && mg.isNotEmpty && e.muscleGroup?.toLowerCase() != mg) {
        return false;
      }
      if (q.isNotEmpty) {
        final nameMatch = e.name.toLowerCase().contains(q);
        final targetMatch = e.targetMuscle?.toLowerCase().contains(q) ?? false;
        final eqMatch = e.equipment?.toLowerCase().contains(q) ?? false;
        if (!nameMatch && !targetMatch && !eqMatch) return false;
      }
      return true;
    }).take(limit).toList();
  }

  /// Distinct body parts in the OpenGym catalog.
  static const bodyParts = [
    'back',
    'cardio',
    'chest',
    'lower arms',
    'lower legs',
    'neck',
    'shoulders',
    'upper arms',
    'upper legs',
    'waist',
  ];

  /// Distinct equipment types in the OpenGym catalog.
  static const equipmentTypes = [
    'barbell',
    'dumbbell',
    'cable',
    'body weight',
    'band',
    'kettlebell',
    'leverage machine',
    'smith machine',
    'olympic barbell',
    'ez barbell',
    'trap bar',
    'assisted',
    'medicine ball',
    'stability ball',
    'roller',
    'weighted',
  ];
}
