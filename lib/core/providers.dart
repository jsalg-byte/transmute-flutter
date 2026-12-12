import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api/api_repositories.dart';
import 'data/pending_set_sync.dart';
import 'data/mock_repositories.dart';
import 'data/opengym_catalog.dart';
import 'domain/models.dart';
import 'domain/daily_transmutation.dart';
import 'domain/recovery.dart';
import 'domain/repositories.dart';

enum RepositoryMode { mock, api }

enum AuthStatus { loading, signedOut, signedIn }

class AuthState {
  const AuthState(
    this.status, [
    this.user,
    this.error,
    this.freshRegistration = false,
  ]);
  final AuthStatus status;
  final User? user;
  final String? error;
  final bool freshRegistration;
}

/// The app starts in the configured mode, but an API build can enter the
/// isolated fixture without needing a second build or a server restart.
final repositoryModeProvider =
    NotifierProvider<RepositoryModeController, RepositoryMode>(
      RepositoryModeController.new,
    );

class RepositoryModeController extends Notifier<RepositoryMode> {
  static RepositoryMode get configuredDefault =>
      const String.fromEnvironment(
            'TRANSMUTE_REPOSITORY_MODE',
            defaultValue: 'mock',
          ) ==
          'api'
      ? RepositoryMode.api
      : RepositoryMode.mock;

  @override
  RepositoryMode build() => configuredDefault;

  void select(RepositoryMode mode) => state = mode;

  void resetToDefault() => state = build();
}

final apiLoginAvailableProvider = Provider<bool>(
  (_) => const String.fromEnvironment('TRANSMUTE_API_BASE_URL').isNotEmpty,
);
final dioProvider = Provider<Dio>((ref) {
  final configuredBaseUrl = const String.fromEnvironment(
    'TRANSMUTE_API_BASE_URL',
  );
  if (configuredBaseUrl.isEmpty) {
    throw StateError('API mode requires TRANSMUTE_API_BASE_URL.');
  }
  // A same-origin web deployment (such as the temporary phone tunnel) uses
  // the browser's current HTTPS origin rather than passing a relative URL to
  // Dio, which expects an absolute base URL.
  final baseUrl = configuredBaseUrl == '/'
      ? Uri.base.origin
      : configuredBaseUrl;
  final dio = Dio(
    BaseOptions(
      baseUrl: baseUrl,
      headers: const {'Accept': 'application/json'},
      connectTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
    ),
  );
  configureAccessTokenRefresh(dio, ref.watch(secureStoreProvider));
  return dio;
});
final mockStoreProvider = Provider<MockStore>((_) => MockStore());
final secureStoreProvider = Provider<SecureSessionStore>(
  (_) => SecureSessionStore(const FlutterSecureStorage()),
);
final demoSecureStoreProvider = Provider<SecureSessionStore>(
  (_) => SecureSessionStore(const FlutterSecureStorage(), namespace: 'demo.'),
);
final pendingSetStoreProvider = Provider<PendingSetStore>(
  (ref) => PendingSetStore(
    SecurePendingSetPersistence(ref.watch(secureStoreProvider).storage),
  ),
);
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockAuthRepository(ref.watch(demoSecureStoreProvider))
      : ApiAuthRepository(
          ref.watch(dioProvider),
          ref.watch(secureStoreProvider),
        ),
);
final planRepositoryProvider = Provider<PlanRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockPlanRepository(ref.watch(mockStoreProvider))
      : ApiPlanRepository(ref.watch(dioProvider)),
);
final sessionRepositoryProvider = Provider<SessionRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockSessionRepository(
          ref.watch(mockStoreProvider),
          failFirstCreateSet: const bool.fromEnvironment(
            'TRANSMUTE_MOCK_FAIL_FIRST_SET',
          ),
        )
      : ApiSessionRepository(
          ref.watch(dioProvider),
          RestTimerStore(ref.watch(secureStoreProvider).storage),
        ),
);
final exerciseRankRepositoryProvider = Provider<ExerciseRankRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockExerciseRankRepository(ref.watch(mockStoreProvider))
      : ApiExerciseRankRepository(ref.watch(dioProvider)),
);
final exerciseRanksProvider =
    FutureProvider.family<
      List<ExerciseRank>,
      ({String query, ExerciseTrackingMode? mode})
    >(
      (ref, filters) => ref
          .watch(exerciseRankRepositoryProvider)
          .listRanks(query: filters.query, mode: filters.mode),
    );
final exerciseRankProvider = FutureProvider.family<ExerciseRank, String>(
  (ref, exerciseId) =>
      ref.watch(exerciseRankRepositoryProvider).getRank(exerciseId),
);
final rankOverviewProvider = FutureProvider<RankOverview>(
  (ref) => ref.watch(exerciseRankRepositoryProvider).getOverview(),
);
final overallRankHistoryProvider =
    FutureProvider<List<OverallRankHistoryPoint>>(
      (ref) => ref.watch(exerciseRankRepositoryProvider).getHistory(),
    );
final rankAnalysisProvider = FutureProvider<RankAnalysisData>(
  (ref) => ref.watch(exerciseRankRepositoryProvider).getAnalysis(),
);
final quickAddRepositoryProvider = Provider<QuickAddRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockQuickAddRepository(ref.watch(mockStoreProvider))
      : ApiQuickAddRepository(ref.watch(dioProvider)),
);
final recoveryRepositoryProvider = Provider<RecoveryRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockRecoveryRepository(ref.watch(mockStoreProvider))
      : ApiRecoveryRepository(ref.watch(dioProvider)),
);
final recoveryCheckinsProvider = FutureProvider<List<RecoveryCheckin>>(
  (ref) => ref.watch(recoveryRepositoryProvider).listCheckins(),
);
final fastingRepositoryProvider = Provider<FastingRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockFastingRepository(ref.watch(mockStoreProvider))
      : ApiFastingRepository(ref.watch(dioProvider)),
);
final fastingRecordProvider = FutureProvider<FastingRecord>(
  (ref) => ref.watch(fastingRepositoryProvider).read(),
);
final progressRepositoryProvider = Provider<ProgressRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockProgressRepository(ref.watch(mockStoreProvider))
      : ApiProgressRepository(ref.watch(dioProvider)),
);
final progressPhotoBytesProvider = FutureProvider.autoDispose
    .family<Uint8List, String>(
      (ref, id) => ref.watch(progressRepositoryProvider).readImageBytes(id),
    );
final progressRecordProvider = FutureProvider<ProgressRecord>(
  (ref) => ref.watch(progressRepositoryProvider).read(),
);
final trainingAnalyticsProvider =
    FutureProvider.family<
      TrainingAnalytics,
      ({TrainingPeriod period, TrainingMetric metric})
    >(
      (ref, params) => ref
          .watch(progressRepositoryProvider)
          .getTrainingAnalytics(period: params.period, metric: params.metric),
    );
final nutritionRepositoryProvider = Provider<NutritionRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockNutritionRepository(ref.watch(mockStoreProvider))
      : ApiNutritionRepository(ref.watch(dioProvider)),
);
final nutritionRecordProvider = FutureProvider<NutritionRecord>(
  (ref) => ref.watch(nutritionRepositoryProvider).read(),
);
final dailyNutritionTargetProvider = FutureProvider.family<DailyNutritionTarget?, String?>(
  (ref, date) => ref.watch(nutritionRepositoryProvider).getDailyTarget(date: date),
);
final nutritionDiaryDayProvider = FutureProvider.family<NutritionDiaryDay, String>(
  (ref, date) => ref.watch(nutritionRepositoryProvider).getDiaryDay(date),
);
final recipesProvider = FutureProvider.family<List<Recipe>, String?>((ref, query) {
  return ref.watch(nutritionRepositoryProvider).getRecipes(query: query);
});
final recipeDetailProvider = FutureProvider.family<Recipe, String>((ref, id) {
  return ref.watch(nutritionRepositoryProvider).getRecipe(id);
});
final arcanaRepositoryProvider = Provider<ArcanaRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockArcanaRepository()
      : ApiArcanaRepository(ref.watch(dioProvider)),
);
final arcanaProvider = AsyncNotifierProvider<ArcanaController, ArcanaData>(
  ArcanaController.new,
);

/// Owns the server-backed Arcana projection and its two allowed mutations.
///
/// Stages and evidence are deliberately never calculated here: both mock and
/// API repositories return the canonical projection after a pin or
/// reconciliation. Keeping the previous data visible while a mutation runs
/// also leaves the collection usable if a request fails.
class ArcanaController extends AsyncNotifier<ArcanaData> {
  ArcanaRepository get _repository => ref.read(arcanaRepositoryProvider);

  @override
  Future<ArcanaData> build() {
    final mode = ref.watch(repositoryModeProvider);
    final authStatus = ref.watch(
      authControllerProvider.select((state) => state.status),
    );
    if (mode == RepositoryMode.api && authStatus == AuthStatus.loading) {
      return Completer<ArcanaData>().future;
    }
    return ref.watch(arcanaRepositoryProvider).read();
  }

  Future<ArcanaData> refresh() async {
    state = const AsyncLoading();
    try {
      final next = await _repository.read();
      state = AsyncData(next);
      return next;
    } catch (error, stackTrace) {
      state = AsyncError(error, stackTrace);
      rethrow;
    }
  }

  Future<ArcanaData> pin(ArcanaSlot slot, String cardId) async {
    final next = await _repository.pin(slot, cardId);
    state = AsyncData(next);
    return next;
  }

  Future<ArcanaData> reconcile() async {
    final next = await _repository.reconcile();
    state = AsyncData(next);
    return next;
  }
}

final friendsRepositoryProvider = Provider<FriendsRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockFriendsRepository(ref.watch(mockStoreProvider))
      : ApiFriendsRepository(ref.watch(dioProvider)),
);
final friendsProvider = FutureProvider<FriendsRecord>(
  (ref) => ref.watch(friendsRepositoryProvider).read(),
);
final sharedSessionProvider =
    FutureProvider.family<SharedWorkoutSession, String>(
      (ref, sessionId) =>
          ref.watch(friendsRepositoryProvider).getSharedSession(sessionId),
    );
final socialPreferencesProvider = FutureProvider<SocialPrivacyPreferences>(
  (ref) => ref.watch(friendsRepositoryProvider).getSocialPreferences(),
);
final socialActivityFeedProvider = FutureProvider<PaginatedFriendActivity>(
  (ref) => ref.watch(friendsRepositoryProvider).getActivityFeed(),
);
final friendsLeaderboardProvider =
    FutureProvider.family<LeaderboardResponse, String?>(
      (ref, period) =>
          ref.watch(friendsRepositoryProvider).getFriendsLeaderboard(period: period),
    );
final leagueStandingsProvider =
    FutureProvider.family<LeagueResponse, String?>(
      (ref, period) =>
          ref.watch(friendsRepositoryProvider).getLeagueStandings(period: period),
    );
final friendProfileProvider = FutureProvider.family<FriendProfile, String>(
  (ref, userId) =>
      ref.watch(friendsRepositoryProvider).getFriendProfile(userId),
);
final preferencesRepositoryProvider = Provider<PreferencesRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockPreferencesRepository(ref.watch(mockStoreProvider))
      : ApiPreferencesRepository(ref.watch(dioProvider)),
);
final preferencesProvider = FutureProvider<UserPreferences>(
  (ref) => ref.watch(preferencesRepositoryProvider).read(),
);

/// Canonical weight-unit source for all visual surfaces.
///
/// Prefers the signed-in user's hydrated unit while preferences are loading or
/// invalidating across account switches (such as demo → newly created account),
/// and stays in sync once live preferences resolve.
final preferredWeightUnitProvider = Provider<WeightUnit>((ref) {
  final auth = ref.watch(authControllerProvider);
  final prefsAsync = ref.watch(preferencesProvider);
  final authUser = auth.user;
  if (authUser != null) {
    if (!prefsAsync.isLoading && prefsAsync.hasValue) {
      return prefsAsync.requireValue.weightUnit;
    }
    return authUser.weightUnit;
  }
  return prefsAsync.asData?.value.weightUnit ?? WeightUnit.lb;
});
const defaultThemePreference = ThemePreference(
  palette: ThemePalette.transmute,
  brightness: PreferenceBrightness.light,
);

final themePreferenceProvider = FutureProvider<ThemePreference?>(
  (ref) => ref.watch(preferencesRepositoryProvider).getTheme(),
);

/// Applies a choice as soon as the person makes it. The API remains the
/// durable source for the next launch, but a slow or failed save must not make
/// the theme switch look unresponsive.
final themeOverrideProvider =
    NotifierProvider<ThemeOverrideController, ThemePreference?>(
      ThemeOverrideController.new,
    );

final effectiveThemePreferenceProvider = Provider<ThemePreference>((ref) {
  final savedPreference = ref.watch(preferencesProvider).asData?.value.theme;
  return ref.watch(themeOverrideProvider) ??
      ref.watch(themePreferenceProvider).asData?.value ??
      savedPreference ??
      defaultThemePreference;
});

/// The alternate component system is intentionally a local device setting.
/// The account theme API currently owns only the palette and light/dark mode,
/// so this preserves that server contract without silently dropping a style.
final cuteThemeEnabledProvider =
    AsyncNotifierProvider<CuteThemePreferenceController, bool>(
      CuteThemePreferenceController.new,
    );

class CuteThemePreferenceController extends AsyncNotifier<bool> {
  static const _key = 'transmute.theme.cute-pastel';

  @override
  Future<bool> build() async {
    try {
      return await ref.read(secureStoreProvider).storage.read(key: _key) ==
          'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    final previous = state.asData?.value ?? false;
    state = AsyncData(enabled);
    try {
      await ref
          .read(secureStoreProvider)
          .storage
          .write(key: _key, value: enabled.toString());
    } catch (_) {
      state = AsyncData(previous);
      rethrow;
    }
  }
}

/// An accessibility preference that only changes the Cute Pastel system.
/// It is kept local to the device, alongside the Cute Pastel opt-in, because
/// the account theme API does not own design-system accessibility variants.
final cuteColorBlindModeProvider =
    AsyncNotifierProvider<CuteColorBlindModeController, bool>(
      CuteColorBlindModeController.new,
    );

class CuteColorBlindModeController extends AsyncNotifier<bool> {
  static const _key = 'transmute.theme.cute-pastel.red-green-safe';

  @override
  Future<bool> build() async {
    try {
      return await ref.read(secureStoreProvider).storage.read(key: _key) ==
          'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    final previous = state.asData?.value ?? false;
    state = AsyncData(enabled);
    try {
      await ref
          .read(secureStoreProvider)
          .storage
          .write(key: _key, value: enabled.toString());
    } catch (_) {
      state = AsyncData(previous);
      rethrow;
    }
  }
}

class ThemeOverrideController extends Notifier<ThemePreference?> {
  @override
  ThemePreference? build() => null;

  void set(ThemePreference? preference) => state = preference;
}

final goalRepositoryProvider = Provider<GoalRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockGoalRepository(ref.watch(mockStoreProvider))
      : ApiGoalRepository(ref.watch(dioProvider)),
);
final goalsProvider = FutureProvider<List<Goal>>(
  (ref) => ref.watch(goalRepositoryProvider).listGoals(),
);

final bodyweightRepositoryProvider = Provider<BodyweightRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockBodyweightRepository(ref.watch(mockStoreProvider))
      : ApiBodyweightRepository(ref.watch(dioProvider)),
);
final bodyweightMeasurementsProvider =
    FutureProvider<List<BodyweightMeasurement>>(
      (ref) => ref.watch(bodyweightRepositoryProvider).listMeasurements(),
    );
final latestBodyweightProvider = Provider<BodyweightMeasurement?>((ref) {
  final measurements = ref.watch(bodyweightMeasurementsProvider).asData?.value;
  if (measurements == null || measurements.isEmpty) return null;
  return measurements.first;
});

final progressionRepositoryProvider = Provider<ProgressionRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockProgressionRepository(ref.watch(mockStoreProvider))
      : ApiProgressionRepository(ref.watch(dioProvider)),
);

final progressionProvider = FutureProvider<ProgressionData>(
  (ref) => ref.watch(progressionRepositoryProvider).getProgression(),
);

final streakRepositoryProvider = Provider<StreakRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockStreakRepository(ref.watch(mockStoreProvider))
      : ApiStreakRepository(ref.watch(dioProvider)),
);

final streakProvider = FutureProvider.family<StreakData, ({int? year, int? month})>(
  (ref, params) => ref.watch(streakRepositoryProvider).getStreaks(
        year: params.year,
        month: params.month,
      ),
);

final planningRepositoryProvider = Provider<PlanningRepository>(
  (ref) => ref.watch(repositoryModeProvider) == RepositoryMode.mock
      ? MockPlanningRepository(ref.watch(mockStoreProvider))
      : ApiPlanningRepository(ref.watch(dioProvider)),
);
final trainingBlocksProvider = FutureProvider<List<TrainingBlock>>(
  (ref) => ref.watch(planningRepositoryProvider).listBlocks(),
);
final weeklyReviewsProvider = FutureProvider<List<WeeklyReview>>(
  (ref) => ref.watch(planningRepositoryProvider).listReviews(),
);

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    Future<void>.microtask(restore);
    return const AuthState(AuthStatus.loading);
  }

  Future<void> restore() async {
    try {
      final isMock = ref.read(repositoryModeProvider) == RepositoryMode.mock;
      // Secure storage can stall indefinitely in some browser contexts. Do not
      // leave the public entry route on its loading splash forever; API mode
      // gets room for the configured network timeouts, while the local mock
      // store should resolve quickly.
      final restore = ref.read(authRepositoryProvider).restore();
      // The web secure-storage adapter may stall rather than reject. Native
      // storage and API requests have their own platform/network timeouts.
      final session = await (kIsWeb
          ? restore.timeout(Duration(seconds: isMock ? 3 : 35))
          : restore);
      if (session == null) {
        state = const AuthState(AuthStatus.signedOut);
      } else {
        _invalidateUserScopedProviders();
        state = AuthState(
          AuthStatus.signedIn,
          await _withSavedWeightUnit(session.user),
        );
      }
    } catch (_) {
      state = const AuthState(AuthStatus.signedOut);
    }
  }

  Future<void> login(String username, String password) async {
    state = const AuthState(AuthStatus.loading);
    try {
      final session = await ref
          .read(authRepositoryProvider)
          .login(username, password);
      _invalidateUserScopedProviders();
      final hydratedUser = await _withSavedWeightUnit(session.user);
      state = AuthState(AuthStatus.signedIn, hydratedUser);
    } on AppFailure catch (error) {
      state = AuthState(AuthStatus.signedOut, null, error.message);
    } catch (_) {
      state = const AuthState(
        AuthStatus.signedOut,
        null,
        'Unable to sign in right now. Check your username, password, and connection, then try again.',
      );
    }
  }

  Future<void> register(
    String username,
    String password, {
    String? displayName,
  }) async {
    state = const AuthState(AuthStatus.loading);
    try {
      final session = await ref
          .read(authRepositoryProvider)
          .register(username, password, displayName: displayName);
      _invalidateUserScopedProviders();
      final hydratedUser = await _withSavedWeightUnit(session.user);
      state = AuthState(AuthStatus.signedIn, hydratedUser, null, true);
    } on AppFailure catch (error) {
      state = AuthState(AuthStatus.signedOut, null, error.message);
    } catch (_) {
      state = const AuthState(
        AuthStatus.signedOut,
        null,
        'Unable to create the account right now. Check your connection and try again.',
      );
    }
  }

  Future<void> logout() async {
    final wasMock = ref.read(repositoryModeProvider) == RepositoryMode.mock;
    await ref.read(authRepositoryProvider).logout();
    ref.read(repositoryModeProvider.notifier).resetToDefault();
    if (wasMock) {
      ref.invalidate(mockStoreProvider);
    }
    _invalidateUserScopedProviders();
    ref.read(themeOverrideProvider.notifier).set(null);
    state = const AuthState(AuthStatus.signedOut);
  }

  void _invalidateUserScopedProviders() {
    ref.invalidate(preferencesProvider);
    ref.invalidate(themePreferenceProvider);
    ref.invalidate(socialPreferencesProvider);
    ref.invalidate(activeSessionProvider);
    ref.invalidate(plansProvider);
    ref.invalidate(historyProvider);
    ref.invalidate(recentRecordProvider);
    ref.invalidate(lastPerformedPlanDayProvider);
    ref.invalidate(workoutEntryProvider);
    ref.invalidate(dailyOverviewProvider);
    ref.invalidate(dailyRecommendationProvider);
    ref.invalidate(nextWorkoutRecommendationProvider);
    ref.invalidate(exerciseRanksProvider);
    ref.invalidate(rankOverviewProvider);
    ref.invalidate(overallRankHistoryProvider);
    ref.invalidate(rankAnalysisProvider);
    ref.invalidate(trainingAnalyticsProvider);
    ref.invalidate(progressRecordProvider);
    ref.invalidate(bodyweightMeasurementsProvider);
    ref.invalidate(goalsProvider);
    ref.invalidate(progressionProvider);
    ref.invalidate(streakProvider);
    ref.invalidate(nutritionRecordProvider);
    ref.invalidate(fastingRecordProvider);
    ref.invalidate(recoveryCheckinsProvider);
    ref.invalidate(friendsProvider);
    ref.invalidate(arcanaProvider);
    ref.invalidate(trainingBlocksProvider);
    ref.invalidate(weeklyReviewsProvider);
  }

  void setWeightUnit(WeightUnit unit) {
    final user = state.user;
    if (user == null) return;
    ref.invalidate(preferencesProvider);
    state = AuthState(
      AuthStatus.signedIn,
      User(
        id: user.id,
        username: user.username,
        displayName: user.displayName,
        weightUnit: unit,
      ),
    );
  }

  Future<User> _withSavedWeightUnit(User user) async {
    try {
      final preferences = await ref.read(preferencesRepositoryProvider).read();
      return User(
        id: user.id,
        username: user.username,
        displayName: user.displayName,
        weightUnit: preferences.weightUnit,
      );
    } catch (_) {
      // The session response has no weight-unit field. Keep its documented
      // fallback if preferences cannot be read, rather than blocking sign-in.
      return user;
    }
  }

  void finishWelcome() {
    final user = state.user;
    if (user != null) state = AuthState(AuthStatus.signedIn, user);
  }
}

final plansProvider = FutureProvider<List<WorkoutPlan>>(
  (ref) => ref.watch(planRepositoryProvider).listPlans(),
);
final planProvider = FutureProvider.family<WorkoutPlan, String>(
  (ref, id) => ref.watch(planRepositoryProvider).getPlan(id),
);
final historyProvider = FutureProvider<List<CompletedSessionSummary>>(
  (ref) => ref.watch(sessionRepositoryProvider).completedHistory(),
);

/// The legacy API returns joined routine/day names, but no routine/day IDs.
/// Match those exact names from the shared history instead of synthetic IDs.
final lastPerformedPlanDayProvider = FutureProvider<Map<String, DateTime>>((
  ref,
) async {
  final sessions = await ref.watch(historyProvider.future);
  final latest = <String, DateTime>{};
  for (final session in sessions) {
    final completedAt = session.completedAt;
    final key = planDayHistoryKey(session.planName, session.planDayName);
    final prior = latest[key];
    if (prior == null || completedAt.isAfter(prior)) {
      latest[key] = completedAt;
    }
  }
  return latest;
});

String planDayHistoryKey(String planId, String planDayId) =>
    '$planId::$planDayId';

final sessionDetailProvider = FutureProvider.family<WorkoutSession, String>(
  (ref, id) => ref.watch(sessionRepositoryProvider).getSession(id),
);
final exerciseSearchProvider = FutureProvider.family<List<Exercise>, String>(
  (ref, query) => ref.watch(planRepositoryProvider).searchExercises(query),
);
final calistreeSearchProvider =
    FutureProvider.family<List<CatalogExercise>, String>(
      (ref, query) =>
          ref.watch(planRepositoryProvider).searchCalistreeExercises(query),
    );

final openGymCatalogProvider = FutureProvider<List<Exercise>>((ref) {
  return OpenGymCatalog.loadAll();
});

final bookmarkedExercisesProvider =
    AsyncNotifierProvider<BookmarkedExercisesController, Set<String>>(
      BookmarkedExercisesController.new,
    );

class BookmarkedExercisesController extends AsyncNotifier<Set<String>> {
  static const _key = 'transmute.bookmarked_exercise_ids';

  @override
  Future<Set<String>> build() async {
    try {
      final raw = await ref.read(secureStoreProvider).storage.read(key: _key);
      if (raw == null || raw.isEmpty) return <String>{};
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.map((e) => e.toString()).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> toggle(String exerciseId) async {
    final current = Set<String>.from(state.value ?? <String>{});
    if (current.contains(exerciseId)) {
      current.remove(exerciseId);
    } else {
      current.add(exerciseId);
    }
    state = AsyncData(current);
    try {
      await ref
          .read(secureStoreProvider)
          .storage
          .write(key: _key, value: jsonEncode(current.toList()));
    } catch (_) {
      // Keep optimistic state if storage fails
    }
  }

  bool isBookmarked(String exerciseId) {
    return state.value?.contains(exerciseId) ?? false;
  }
}

final unifiedExerciseCatalogProvider =
    FutureProvider<List<Exercise>>((ref) async {
      final baseList = await ref.watch(planRepositoryProvider).searchExercises('');
      final openGymList = await OpenGymCatalog.loadAll();
      return OpenGymCatalog.mergeWithServerExercises(
        serverExercises: baseList,
        openGymExercises: openGymList,
      );
    });

class OpenGymSearchParams {
  const OpenGymSearchParams({
    this.query = '',
    this.bodyPart,
    this.equipment,
    this.muscleGroup,
  });
  final String query;
  final String? bodyPart;
  final String? equipment;
  final String? muscleGroup;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OpenGymSearchParams &&
          runtimeType == other.runtimeType &&
          query == other.query &&
          bodyPart == other.bodyPart &&
          equipment == other.equipment &&
          muscleGroup == other.muscleGroup;

  @override
  int get hashCode => Object.hash(query, bodyPart, equipment, muscleGroup);
}

final openGymSearchProvider =
    FutureProvider.family<List<Exercise>, OpenGymSearchParams>(
      (ref, params) async {
        final serverList = await ref.watch(planRepositoryProvider).searchExercises('');
        return OpenGymCatalog.search(
          query: params.query,
          bodyPart: params.bodyPart,
          equipment: params.equipment,
          muscleGroup: params.muscleGroup,
          baseExercises: serverList,
        );
      },
    );

class RecentRecordItem {
  const RecentRecordItem({
    required this.id,
    required this.title,
    required this.meta,
    required this.at,
    required this.route,
  });
  final String id;
  final String title;
  final String meta;
  final DateTime at;
  final String route;
}

final recentRecordProvider = FutureProvider<List<RecentRecordItem>>((
  ref,
) async {
  final values = await Future.wait<Object>([
    ref.watch(historyProvider.future),
    ref.watch(nutritionRepositoryProvider).read(),
    ref.watch(progressRepositoryProvider).read(),
  ]);
  final sessions = values[0] as List<CompletedSessionSummary>;
  final nutrition = values[1] as NutritionRecord;
  final progress = values[2] as ProgressRecord;
  final entries = [
    ...sessions.map(
      (item) => RecentRecordItem(
        id: 'session-${item.id}',
        title: 'Session completed',
        meta: '${item.planName} · ${item.planDayName}',
        at: item.completedAt,
        route: '/history/${item.id}',
      ),
    ),
    ...nutrition.meals.map(
      (item) => RecentRecordItem(
        id: 'meal-${item.id}',
        title: 'Meal recorded',
        meta: item.foodName,
        at: item.consumedAt,
        route: '/nutrition',
      ),
    ),
    ...progress.photos.map(
      (item) => RecentRecordItem(
        id: 'progress-${item.id}',
        title: 'Progress updated',
        meta: item.note?.trim().isNotEmpty == true
            ? item.note!.trim()
            : 'Progress photo added',
        at: item.capturedAt,
        route: '/progress',
      ),
    ),
  ];
  entries.sort((left, right) => right.at.compareTo(left.at));
  return entries.take(4).toList();
});

class DailyOverview {
  const DailyOverview({
    required this.plans,
    required this.activePlanId,
    required this.lastCompletedPlanWorkout,
    required this.nextWorkout,
    required this.activeSession,
    required this.readiness,
  });
  final List<WorkoutPlan> plans;
  final String? activePlanId;
  final CompletedSessionSummary? lastCompletedPlanWorkout;
  final ({WorkoutPlan plan, WorkoutPlanDay day})? nextWorkout;
  final WorkoutSession? activeSession;
  final List<RecoveryGroup> readiness;
}

/// The data needed to choose a workout, independent of history and recovery.
/// Both the workout home and Today use this read model while the active-session
/// controller remains the sole source for Start/Resume state and writes.
class WorkoutEntry {
  const WorkoutEntry({required this.plans, required this.activePlanId});

  final List<WorkoutPlan> plans;
  final String? activePlanId;

  WorkoutPlan? get activePlan =>
      plans.where((plan) => plan.id == activePlanId).firstOrNull;
}

final workoutEntryProvider = FutureProvider<WorkoutEntry>((ref) async {
  final plansFuture = ref.watch(plansProvider.future);
  final preferencesFuture = ref.watch(preferencesProvider.future);
  final plans = await plansFuture;
  final preferences = await preferencesFuture;
  return WorkoutEntry(
    plans: preferences.activePlanId == null
        ? plans
        : [
            ...plans.where((plan) => plan.id == preferences.activePlanId),
            ...plans.where((plan) => plan.id != preferences.activePlanId),
          ],
    activePlanId: preferences.activePlanId,
  );
});

/// A recommendation is optional context. If its history read fails, the
/// workout entry card still has the saved plan days for manual selection.
final nextWorkoutRecommendationProvider =
    FutureProvider<({WorkoutPlan plan, WorkoutPlanDay day})?>((ref) async {
      final entryFuture = ref.watch(workoutEntryProvider.future);
      final historyFuture = ref.watch(historyProvider.future);
      final entry = await entryFuture;
      final history = await historyFuture;
      return nextPlannedWorkout(
        plans: entry.plans,
        activePlanId: entry.activePlanId,
        history: history,
      );
    });

final recoveryOverviewProvider = FutureProvider<List<RecoveryGroup>>((
  ref,
) async {
  final summaries = await ref.watch(historyProvider.future);
  if (summaries.isEmpty) return const [];
  final sessions = await Future.wait(
    summaries
        .take(20)
        .map((item) => ref.read(sessionRepositoryProvider).getSession(item.id)),
  );
  return deriveRecovery(sessions);
});

final dailyOverviewProvider = FutureProvider<DailyOverview>((ref) async {
  final entry = await ref.watch(workoutEntryProvider.future);
  final active = await ref.watch(activeSessionProvider.future);
  final summaries = await ref.watch(historyProvider.future);
  final readiness = await ref.watch(recoveryOverviewProvider.future);
  return DailyOverview(
    plans: entry.plans,
    activePlanId: entry.activePlanId,
    lastCompletedPlanWorkout: lastCompletedWorkoutForPlan(
      history: summaries,
      planId: entry.activePlanId,
    ),
    nextWorkout: nextPlannedWorkout(
      plans: entry.plans,
      activePlanId: entry.activePlanId,
      history: summaries,
    ),
    activeSession: active,
    readiness: readiness,
  );
});

final dailyRecommendationProvider = FutureProvider<DailyRecommendation>((
  ref,
) async {
  final overview = await ref.watch(dailyOverviewProvider.future);
  final values = await Future.wait<Object>([
    ref.watch(recoveryRepositoryProvider).listCheckins(),
    ref.watch(nutritionRepositoryProvider).read(),
    ref.watch(goalRepositoryProvider).listGoals(),
  ]);
  return deriveDailyTransmutation(
    plans: overview.plans,
    activeSession: overview.activeSession,
    readiness: overview.readiness,
    checkins: values[0] as List<RecoveryCheckin>,
    nutrition: values[1] as NutritionRecord,
    goals: values[2] as List<Goal>,
  );
});

final activeSessionProvider =
    AsyncNotifierProvider<ActiveSessionController, WorkoutSession?>(
      ActiveSessionController.new,
    );

class ActiveSessionController extends AsyncNotifier<WorkoutSession?> {
  Timer? _syncTimer;
  Future<PendingSetSyncReport>? _syncing;
  bool _offlineSyncAvailable = false;

  @override
  Future<WorkoutSession?> build() async {
    ref.onDispose(() => _syncTimer?.cancel());
    final session = await ref.read(sessionRepositoryProvider).activeSession();
    if (session == null) return null;
    _offlineSyncAvailable = await ref
        .read(sessionRepositoryProvider)
        .supportsOfflineSetSync();
    if (!_offlineSyncAvailable) return session;
    _scheduleSync();
    return _withPending(session);
  }

  String? get _userId => ref.read(authControllerProvider).user?.id;

  PendingSetSyncService get _pendingSync => PendingSetSyncService(
    ref.read(pendingSetStoreProvider),
    ref.read(sessionRepositoryProvider),
  );

  void _scheduleSync() {
    _syncTimer ??= Timer.periodic(const Duration(seconds: 7), (_) {
      unawaited(syncPending());
    });
  }

  void _stopSync() {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  Future<WorkoutSession> _withPending(WorkoutSession session) async {
    final userId = _userId;
    if (userId == null) return session;
    final pending = (await ref.read(pendingSetStoreProvider).read(userId))
        .where((item) => item.sessionId == session.id)
        .toList();
    if (pending.isEmpty) return session;
    return session.copyWith(
      exercises: session.exercises.map((exercise) {
        final logs = pending
            .where((item) => item.sessionExerciseId == exercise.id)
            .toList();
        return logs.isEmpty
            ? exercise
            : exercise.copyWith(
                sets: [
                  ...exercise.sets,
                  for (var index = 0; index < logs.length; index += 1)
                    logs[index].asPendingSet(exercise.sets.length + index + 1),
                ],
              );
      }).toList(),
    );
  }

  Future<WorkoutSession> start(String planId, String planDayId) async {
    return _start(
      () => ref.read(sessionRepositoryProvider).startSession(planId, planDayId),
    );
  }

  Future<WorkoutSession> startFreeform() =>
      _start(() => ref.read(sessionRepositoryProvider).startFreeformSession());

  Future<WorkoutSession> _start(
    Future<WorkoutSession> Function() create,
  ) async {
    try {
      final session = await create();
      _offlineSyncAvailable = await ref
          .read(sessionRepositoryProvider)
          .supportsOfflineSetSync();
      if (_offlineSyncAvailable) _scheduleSync();
      state = AsyncData(session);
      ref.invalidate(plansProvider);
      return session;
    } on AppFailure catch (error) {
      if (error.code == 'active_session_exists') await refresh();
      rethrow;
    }
  }

  Future<void> refresh() async => state = await AsyncValue.guard(() async {
    final session = await ref.read(sessionRepositoryProvider).activeSession();
    return session == null ? null : _withPending(session);
  });
  Future<void> setRest(DateTime? deadline) async {
    final current = state.value;
    if (current == null) return;
    try {
      final saved = await ref
          .read(sessionRepositoryProvider)
          .updateRest(current.id, deadline);
      state = AsyncData(saved);
    } catch (_) {
      state = AsyncData(current);
      rethrow;
    }
  }

  Future<void> addExercise(String exerciseId) async {
    final current = state.value;
    if (current == null) return;
    await ref
        .read(sessionRepositoryProvider)
        .addExercise(current.id, exerciseId);
    await refresh();
  }

  Future<void> importCalistreeExercise(String slug) async {
    final current = state.value;
    if (current == null) return;
    await ref
        .read(sessionRepositoryProvider)
        .importCalistreeExercise(current.id, slug);
    await refresh();
  }

  Future<void> removeExercise(String id) async {
    final current = state.value;
    if (current == null) return;
    await ref.read(sessionRepositoryProvider).removeExercise(current.id, id);
    await refresh();
  }

  Future<SetSubmissionResult> createSet(
    SessionExercise exercise,
    double weightKg,
    int reps, {
    bool isWarmup = false,
    int? durationSeconds,
  }) async {
    final current = state.value;
    if (current == null) return const SetSubmissionResult(queued: false);
    if (!_offlineSyncAvailable) {
      final result = await ref
          .read(sessionRepositoryProvider)
          .createSet(
            exercise.id,
            weightKg,
            reps,
            isWarmup: isWarmup,
            durationSeconds: durationSeconds,
          );
      await refresh();
      return SetSubmissionResult(
        personalRecord: result.personalRecord,
        queued: false,
      );
    }
    final userId = _userId;
    if (userId == null) {
      throw const AppFailure(
        'session_unavailable',
        'Sign in again to log this set.',
      );
    }
    final queued = PendingSetLog(
      operationId: newSetOperationId(),
      sessionId: current.id,
      sessionExerciseId: exercise.id,
      weightKg: weightKg,
      reps: reps,
      durationSeconds: durationSeconds,
      isWarmup: isWarmup,
      createdAt: DateTime.now().toUtc(),
    );
    await ref.read(pendingSetStoreProvider).enqueue(userId, queued);
    final pending = queued.asPendingSet(exercise.sets.length + 1);
    state = AsyncData(
      current.copyWith(
        exercises: current.exercises
            .map(
              (row) => row.id == exercise.id
                  ? row.copyWith(sets: [...row.sets, pending])
                  : row,
            )
            .toList(),
      ),
    );
    // Do not keep the Log button spinning while a slow server or stalled
    // refresh request completes. The durable queue and seven-second retry
    // timer keep the command safe; the first sync attempt may finish in the
    // background after the optimistic UI has returned.
    final report = await syncPending().timeout(
      const Duration(seconds: 8),
      onTimeout: () => const PendingSetSyncReport(),
    );
    final remains = (await ref.read(pendingSetStoreProvider).read(userId)).any(
      (item) => item.operationId == queued.operationId,
    );
    return SetSubmissionResult(
      personalRecord: report.synced.isEmpty
          ? null
          : report.synced.last.personalRecord,
      queued: remains,
    );
  }

  Future<PendingSetSyncReport> syncPending({bool retryBlocked = false}) async {
    final current = state.value;
    final userId = _userId;
    if (!_offlineSyncAvailable || current == null || userId == null) {
      return const PendingSetSyncReport();
    }
    final running = _syncing;
    if (running != null) return running;
    final task = _syncPending(current, userId, retryBlocked: retryBlocked);
    _syncing = task;
    try {
      return await task;
    } finally {
      _syncing = null;
    }
  }

  Future<PendingSetSyncReport> _syncPending(
    WorkoutSession current,
    String userId, {
    bool retryBlocked = false,
  }) async {
    final report = await _pendingSync.sync(
      userId,
      current.id,
      retryBlocked: retryBlocked,
    );
    if (report.synced.isEmpty) return report;
    try {
      final remote = await ref
          .read(sessionRepositoryProvider)
          .getSession(current.id);
      state = AsyncData(await _withPending(remote));
    } on AppFailure {
      // The queue already records the truth. Preserve the optimistic screen
      // until a subsequent reconnect can refresh the server projection.
    }
    return report;
  }

  Future<void> updateSet(
    String setId,
    double weightKg,
    int reps, {
    bool isWarmup = false,
    int? durationSeconds,
  }) async {
    await ref
        .read(sessionRepositoryProvider)
        .updateSet(
          setId,
          weightKg,
          reps,
          isWarmup: isWarmup,
          durationSeconds: durationSeconds,
        );
    await refresh();
  }

  Future<void> deleteSet(String setId) async {
    await ref.read(sessionRepositoryProvider).deleteSet(setId);
    await refresh();
  }

  Future<WorkoutSession> complete() async {
    final current = state.value!;
    if (_offlineSyncAvailable) {
      await syncPending();
      final userId = _userId;
      final unsynced = userId == null
          ? const <PendingSetLog>[]
          : (await ref.read(pendingSetStoreProvider).read(userId))
                .where((item) => item.sessionId == current.id)
                .toList();
      if (unsynced.isNotEmpty) {
        throw AppFailure(
          'pending_set_sync',
          'Sync the ${unsynced.length} pending ${unsynced.length == 1 ? 'set' : 'sets'} before finishing this workout.',
          retryable: true,
        );
      }
    }
    final result = await ref
        .read(sessionRepositoryProvider)
        .complete(current.id);
    _stopSync();
    state = const AsyncData(null);
    ref.invalidate(plansProvider);
    ref.invalidate(workoutEntryProvider);
    ref.invalidate(historyProvider);
    ref.invalidate(recentRecordProvider);
    ref.invalidate(lastPerformedPlanDayProvider);
    ref.invalidate(exerciseRanksProvider);
    ref.invalidate(rankOverviewProvider);
    ref.invalidate(overallRankHistoryProvider);
    ref.invalidate(rankAnalysisProvider);
    ref.invalidate(trainingAnalyticsProvider);
    ref.invalidate(progressionProvider);
    ref.invalidate(streakProvider);
    return result;
  }

  Future<void> discard() async {
    final current = state.value;
    if (current == null) {
      _stopSync();
      state = const AsyncData(null);
      ref.invalidate(plansProvider);
      ref.invalidate(workoutEntryProvider);
      ref.invalidate(historyProvider);
      ref.invalidate(recentRecordProvider);
      ref.invalidate(dailyOverviewProvider);
      ref.invalidate(nextWorkoutRecommendationProvider);
      return;
    }
    try {
      await ref.read(sessionRepositoryProvider).discard(current.id);
    } catch (_) {
      // Idempotent: safe if already deleted on server or mock store
    }
    final userId = _userId;
    if (userId != null) {
      await ref.read(pendingSetStoreProvider).removeSession(userId, current.id);
    }
    _stopSync();
    state = const AsyncData(null);
    ref.invalidate(plansProvider);
    ref.invalidate(workoutEntryProvider);
    ref.invalidate(historyProvider);
    ref.invalidate(recentRecordProvider);
    ref.invalidate(dailyOverviewProvider);
    ref.invalidate(nextWorkoutRecommendationProvider);
  }
}
