import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:convert';

import '../domain/models.dart';
import '../domain/repositories.dart';
import '../data/opengym_catalog.dart';

class SecureSessionStore {
  const SecureSessionStore(this._storage, {this.namespace = ''});
  final FlutterSecureStorage _storage;
  final String namespace;
  FlutterSecureStorage get storage => _storage;
  String get _access => 'transmute.${namespace}access';
  String get _refresh => 'transmute.${namespace}refresh';
  String get _expires => 'transmute.${namespace}expires';
  Future<void> save(AuthSession session) async {
    await _storage.write(key: _access, value: session.accessToken);
    await _storage.write(key: _refresh, value: session.refreshToken);
    await _storage.write(
      key: _expires,
      value: session.expiresAt.toIso8601String(),
    );
  }

  Future<({String access, String refresh, DateTime expires})?> read() async {
    final access = await _storage.read(key: _access);
    final refresh = await _storage.read(key: _refresh);
    final expires = await _storage.read(key: _expires);
    if (access == null || refresh == null || expires == null) return null;
    return (access: access, refresh: refresh, expires: DateTime.parse(expires));
  }

  Future<void> clear() => _storage.deleteAll();
}

/// The Expo client renews a short-lived access token once when an authenticated
/// request receives a 401.  Set sync has the same requirement: without this,
/// a workout that outlives its access token is incorrectly left in the local
/// queue and can never be completed until the user starts over.
void configureAccessTokenRefresh(Dio dio, SecureSessionStore store) {
  dio.interceptors.add(_AccessTokenRefreshInterceptor(dio, store));
}

class _AccessTokenRefreshInterceptor extends Interceptor {
  _AccessTokenRefreshInterceptor(this._dio, this._store);

  static const _retried = 'transmute.access-token-refreshed';
  final Dio _dio;
  final SecureSessionStore _store;
  Future<AuthSession?>? _refreshing;

  bool _canRefresh(RequestOptions request) =>
      request.extra[_retried] != true &&
      request.path != '/v1/auth/login' &&
      request.path != '/v1/auth/register' &&
      request.path != '/v1/auth/refresh' &&
      request.path != '/v1/auth/logout';

  @override
  void onError(DioException error, ErrorInterceptorHandler handler) async {
    if (error.response?.statusCode != 401 ||
        !_canRefresh(error.requestOptions)) {
      handler.next(error);
      return;
    }

    try {
      // Several providers can start at once when a route opens (Settings is
      // one example). If an earlier 401 already refreshed the shared Dio
      // client, this request must reuse that token rather than attempting a
      // second refresh with the rotated, now-invalid refresh token.
      final failedAuthorization =
          error.requestOptions.headers['Authorization'] as String?;
      final currentAuthorization =
          _dio.options.headers['Authorization'] as String?;
      if (currentAuthorization != null &&
          currentAuthorization.isNotEmpty &&
          currentAuthorization != failedAuthorization) {
        final request = error.requestOptions;
        request.headers['Authorization'] = currentAuthorization;
        request.extra[_retried] = true;
        handler.resolve(await _dio.fetch<dynamic>(request));
        return;
      }

      final session = await _refresh();
      if (session == null) {
        handler.next(error);
        return;
      }
      final request = error.requestOptions;
      request.headers['Authorization'] = 'Bearer ${session.accessToken}';
      request.extra[_retried] = true;
      handler.resolve(await _dio.fetch<dynamic>(request));
    } on DioException catch (retryError) {
      handler.next(retryError);
    } catch (_) {
      handler.next(error);
    }
  }

  Future<AuthSession?> _refresh() {
    final existing = _refreshing;
    if (existing != null) return existing;
    final task = _performRefresh();
    _refreshing = task;
    return task.whenComplete(() => _refreshing = null);
  }

  Future<AuthSession?> _performRefresh() async {
    final stored = await _store.read();
    if (stored == null) return null;
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/v1/auth/refresh',
        data: {'refreshToken': stored.refresh},
        options: Options(extra: {_retried: true}),
      );
      final session = _auth(response.data!);
      await _store.save(session);
      _dio.options.headers['Authorization'] = 'Bearer ${session.accessToken}';
      return session;
    } on DioException {
      return null;
    }
  }
}

class RestTimerStore {
  const RestTimerStore(this._storage);
  final FlutterSecureStorage _storage;
  String _key(String sessionId) => 'transmute.rest.$sessionId';

  Future<DateTime?> read(String sessionId) async {
    final raw = await _storage.read(key: _key(sessionId));
    if (raw == null) return null;
    final deadline = DateTime.tryParse(raw)?.toUtc();
    if (deadline == null || !deadline.isAfter(DateTime.now().toUtc())) {
      await _storage.delete(key: _key(sessionId));
      return null;
    }
    return deadline;
  }

  Future<void> write(String sessionId, DateTime? deadline) => deadline == null
      ? _storage.delete(key: _key(sessionId))
      : _storage.write(
          key: _key(sessionId),
          value: deadline.toUtc().toIso8601String(),
        );
}

abstract interface class PendingSetPersistence {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecurePendingSetPersistence implements PendingSetPersistence {
  const SecurePendingSetPersistence(this._storage);
  final FlutterSecureStorage _storage;
  @override
  Future<void> delete(String key) => _storage.delete(key: key);
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

/// Explicit adapter for the existing Expo/Fastify `/v1` contract. It does not
/// use the retired standalone-demo endpoints documented in older revisions.
class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository(this._dio, this._store);
  final Dio _dio;
  final SecureSessionStore _store;
  @override
  Future<AuthSession> login(String username, String password) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/auth/login',
        data: {'username': username, 'password': password},
      ),
    );
    final session = _auth(body.data!);
    await _store.save(session);
    _dio.options.headers['Authorization'] = 'Bearer ${session.accessToken}';
    return session;
  }

  @override
  Future<AuthSession> register(
    String username,
    String password, {
    String? displayName,
  }) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/auth/register',
        data: {
          'username': username.trim(),
          'password': password,
          if (displayName?.trim().isNotEmpty == true)
            'name': displayName!.trim(),
        },
      ),
    );
    final session = _auth(body.data!);
    await _store.save(session);
    _dio.options.headers['Authorization'] = 'Bearer ${session.accessToken}';
    return session;
  }

  @override
  Future<AuthSession?> restore() async {
    final cached = await _store.read();
    if (cached == null) return null;
    try {
      if (cached.expires.isAfter(
        DateTime.now().add(const Duration(minutes: 1)),
      )) {
        final me = await _request(
          () => _dio.get<Map<String, dynamic>>(
            '/v1/me',
            options: Options(
              headers: {'Authorization': 'Bearer ${cached.access}'},
            ),
          ),
        );
        final session = AuthSession(
          accessToken: cached.access,
          refreshToken: cached.refresh,
          expiresAt: cached.expires,
          user: _user(me.data!['user'] as Map<String, dynamic>),
        );
        _dio.options.headers['Authorization'] = 'Bearer ${session.accessToken}';
        return session;
      }
      final response = await _request(
        () => _dio.post<Map<String, dynamic>>(
          '/v1/auth/refresh',
          data: {'refreshToken': cached.refresh},
        ),
      );
      final session = _auth(response.data!);
      await _store.save(session);
      _dio.options.headers['Authorization'] = 'Bearer ${session.accessToken}';
      return session;
    } on AppFailure {
      await _store.clear();
      return null;
    }
  }

  @override
  Future<void> logout() async {
    final cached = await _store.read();
    if (cached != null) {
      try {
        await _dio.post<void>(
          '/v1/auth/logout',
          data: {'refreshToken': cached.refresh},
        );
      } catch (_) {}
    }
    await _store.clear();
    _dio.options.headers.remove('Authorization');
  }
}

class ApiPlanRepository implements PlanRepository {
  ApiPlanRepository(this._dio);
  final Dio _dio;
  Future<Map<String, dynamic>> _record() async => (await _request(
    () => _dio.get<Map<String, dynamic>>('/v1/record'),
  )).data!;
  @override
  Future<List<WorkoutPlan>> listPlans() async {
    final record = await _record();
    return _plans(record, _recordWeightUnit(record));
  }

  @override
  Future<WorkoutPlan> getPlan(String planId) async {
    final record = await _record();
    return _plans(
          record,
          _recordWeightUnit(record),
        ).where((plan) => plan.id == planId).cast<WorkoutPlan?>().firstOrNull ??
        (throw const AppFailure(
          'plan_not_found',
          'That workout plan is unavailable.',
        ));
  }

  @override
  Future<WorkoutPlan> createPlan(String name, {String? description}) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/plans',
        data: {
          'name': name,
          if (description?.isNotEmpty == true) 'description': description,
          'empty': true,
        },
      ),
    );
    final created = body.data!['plan'] as Map<String, dynamic>;
    return getPlan(created['id'] as String);
  }

  @override
  Future<AiWorkoutPlanDraft> generateAiWorkoutDraft(String prompt) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/ai/workout-drafts',
        data: {'prompt': prompt},
      ),
    );
    return _aiWorkoutDraft(body.data!['draft'] as Map<String, dynamic>);
  }

  @override
  Future<WorkoutPlan> importAiWorkoutPlan(AiWorkoutPlanDraft draft) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/ai/workout-plans',
        data: {'plan': _aiWorkoutDraftBody(draft)},
      ),
    );
    final plan = body.data!['plan'] as Map<String, dynamic>;
    return getPlan(plan['id'] as String);
  }

  @override
  Future<WorkoutPlan> renamePlan(String planId, String name) async {
    await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/plans/$planId',
        data: {'name': name},
      ),
    );
    return getPlan(planId);
  }

  @override
  Future<void> deletePlan(String planId) async {
    await _request(() => _dio.delete<void>('/v1/plans/$planId'));
  }

  @override
  Future<WorkoutPlanDay> addDay(String planId, String name) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/plans/$planId/days',
        data: {'dayName': name},
      ),
    );
    final value = body.data!['day'] as Map<String, dynamic>;
    return WorkoutPlanDay(
      id: value['id'] as String,
      name: value['name'] as String,
      sortOrder: value['sortOrder'] as int,
      exercises: const [],
    );
  }

  @override
  Future<WorkoutPlanDay> renameDay(
    String planId,
    String dayId,
    String name,
  ) async {
    await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/plan-days/$dayId',
        data: {'dayName': name},
      ),
    );
    return (await getPlan(planId)).days.where((day) => day.id == dayId).first;
  }

  @override
  Future<void> deleteDay(String planId, String dayId) async {
    await _request(() => _dio.delete<void>('/v1/plan-days/$dayId'));
  }

  @override
  Future<WorkoutPlanDay> reorderDay(
    String planId,
    String dayId,
    ReorderDirection direction,
  ) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/plan-days/$dayId/reorder',
        data: {'direction': direction.name},
      ),
    );
    return (await getPlan(planId)).days.firstWhere((day) => day.id == dayId);
  }

  @override
  Future<PlanExercise> addExerciseToDay(
    String planId,
    String dayId,
    String exerciseId,
  ) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/plan-days/$dayId/exercises',
        data: {'exerciseId': exerciseId},
      ),
    );
    return (await getPlan(
      planId,
    )).days.where((day) => day.id == dayId).first.exercises.last;
  }

  @override
  Future<void> removeExerciseFromDay(
    String planId,
    String dayId,
    String planExerciseId,
  ) async {
    await _request(
      () => _dio.delete<void>('/v1/plan-day-exercises/$planExerciseId'),
    );
  }

  @override
  Future<PlanExercise> reorderExerciseInDay(
    String planId,
    String dayId,
    String planExerciseId,
    ReorderDirection direction,
  ) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/plan-day-exercises/$planExerciseId/reorder',
        data: {'direction': direction.name},
      ),
    );
    return (await getPlan(planId)).days
        .firstWhere((day) => day.id == dayId)
        .exercises
        .firstWhere((exercise) => exercise.id == planExerciseId);
  }

  @override
  Future<PlanExercise> updatePrescription(
    String planId,
    String dayId,
    String planExerciseId, {
    required int targetSets,
    required int targetReps,
    ExerciseTrackingMode trackingMode = ExerciseTrackingMode.reps,
    int? targetDurationSeconds,
    double? targetWeightKg,
  }) async {
    final unit = _recordWeightUnit(await _record());
    await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/plan-day-exercises/$planExerciseId',
        data: {
          'targetSets': targetSets,
          'targetReps': targetReps,
          'trackingMode': trackingMode.name,
          'targetDurationSeconds': targetDurationSeconds,
          'targetWeight': targetWeightKg == null
              ? null
              : fromKg(targetWeightKg, unit),
        },
      ),
    );
    return (await getPlan(planId)).days
        .where((day) => day.id == dayId)
        .first
        .exercises
        .where((entry) => entry.id == planExerciseId)
        .first;
  }

  @override
  Future<Exercise> createExercise({
    required String name,
    required String category,
    String? muscleGroup,
  }) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/exercises',
        data: {
          'name': name,
          'category': category,
          if (muscleGroup?.isNotEmpty == true) 'muscleGroup': muscleGroup,
        },
      ),
    );
    return _exercise(body.data!['exercise'] as Map<String, dynamic>);
  }

  @override
  Future<Exercise> updateExerciseDemo(
    String exerciseId, {
    required String demoUrl,
    String? sourceName,
  }) async {
    await _request(
      () => _dio.put<Map<String, dynamic>>(
        '/v1/exercises/$exerciseId/demo',
        data: {
          'demoUrl': demoUrl,
          if (sourceName?.isNotEmpty == true) 'sourceName': sourceName,
        },
      ),
    );
    return (await searchExercises('')).firstWhere(
      (exercise) => exercise.id == exerciseId,
      orElse: () => throw const AppFailure(
        'exercise_not_found',
        'The demonstration was saved, but the exercise record could not be refreshed.',
      ),
    );
  }

  @override
  Future<List<CatalogExercise>> searchCalistreeExercises(String query) async {
    final value = query.trim();
    if (value.length < 2) return const [];
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/calistree/exercises',
        queryParameters: {'q': value},
      ),
    );
    return (body.data!['results'] as List<dynamic>)
        .map(
          (item) => CatalogExercise(
            name: (item as Map<String, dynamic>)['name'] as String,
            slug: item['slug'] as String,
          ),
        )
        .toList();
  }

  @override
  Future<PlanExercise> importCalistreeExerciseToDay(
    String planId,
    String dayId,
    String slug, {
    int targetSets = 3,
    int? targetReps,
    double? targetWeightKg,
  }) async {
    final unit = _recordWeightUnit(await _record());
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/plan-days/$dayId/calistree-exercises',
        data: {
          'slug': slug,
          'targetSets': targetSets,
          ...?(targetReps == null
              ? null
              : <String, dynamic>{'targetReps': targetReps}),
          ...?(targetWeightKg == null
              ? null
              : <String, dynamic>{
                  'targetWeight': fromKg(targetWeightKg, unit),
                }),
        },
      ),
    );
    final plan = await getPlan(planId);
    return plan.days.where((day) => day.id == dayId).first.exercises.last;
  }

  @override
  Future<List<Exercise>> searchExercises(String query) async {
    await OpenGymCatalog.loadAll();
    final record = await _record();
    final all = (record['exercises'] as List<dynamic>).map(
      (value) => OpenGymCatalog.enrich(_exercise(value as Map<String, dynamic>)),
    );
    final needle = query.trim().toLowerCase();
    final serverResults = all
        .where(
          (item) => needle.isEmpty || item.name.toLowerCase().contains(needle),
        )
        .toList();

    // Query OpenGym 1,324 exercises catalog
    final openGymResults = await OpenGymCatalog.search(
      query: needle,
      limit: 60,
    );

    final combined = <Exercise>[...serverResults];
    final seenNames = serverResults.map((e) => e.name.toLowerCase()).toSet();

    for (final exercise in openGymResults) {
      if (!seenNames.contains(exercise.name.toLowerCase())) {
        seenNames.add(exercise.name.toLowerCase());
        combined.add(exercise);
      }
    }

    return combined.take(60).toList();
  }

  @override
  Future<List<RoutineShare>> listRoutineShares(String routineDayId) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/routine-shares',
        queryParameters: {'routineDayId': routineDayId},
      ),
    );
    return (body.data!['shares'] as List<dynamic>)
        .map((value) => _routineShare(value as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<RoutineShare> createRoutineShare(String routineDayId) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/routine-shares',
        data: {'routineDayId': routineDayId},
      ),
    );
    return _routineShare(body.data!['share'] as Map<String, dynamic>);
  }

  @override
  Future<void> revokeRoutineShare(String token) =>
      _request(() => _dio.delete<void>('/v1/routine-shares/$token'));

  @override
  Future<RoutineShareSnapshot> getRoutineShare(String token) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/routine-shares/$token'),
    );
    return _routineShareSnapshot(body.data!['share'] as Map<String, dynamic>);
  }

  @override
  Future<WorkoutPlanDay> importRoutineShare(
    String token, {
    required String planId,
    String? name,
  }) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/routine-shares/$token/import',
        data: {
          'routineId': planId,
          if (name?.trim().isNotEmpty == true) 'name': name!.trim(),
        },
      ),
    );
    final day = body.data!['day'] as Map<String, dynamic>;
    return WorkoutPlanDay(
      id: day['id'] as String,
      name: day['name'] as String,
      sortOrder: day['sortOrder'] as int,
      exercises: const [],
    );
  }
}

class ApiQuickAddRepository implements QuickAddRepository {
  ApiQuickAddRepository(this._dio);
  final Dio _dio;

  @override
  Future<void> create({
    required String exerciseId,
    required WeightUnit weightUnit,
    double? weightKg,
    int? reps,
    int? durationSeconds,
  }) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/quick-add',
        data: {
          'exerciseId': exerciseId,
          'weight': weightKg == null ? null : fromKg(weightKg, weightUnit),
          'reps': reps,
          'durationSeconds': durationSeconds,
        },
      ),
    );
  }
}

class ApiExerciseRankRepository implements ExerciseRankRepository {
  ApiExerciseRankRepository(this._dio);
  final Dio _dio;

  @override
  Future<List<ExerciseRank>> listRanks({
    String query = '',
    ExerciseTrackingMode? mode,
  }) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/exercise-ranks',
        queryParameters: {
          if (query.trim().isNotEmpty) 'q': query.trim(),
          if (mode != null) 'mode': mode.name,
          'limit': 100,
        },
      ),
    );
    return (body.data!['ranks'] as List<dynamic>)
        .map((item) => _exerciseRank(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<ExerciseRank> getRank(String exerciseId) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/exercise-ranks/$exerciseId'),
    );
    return _exerciseRank(body.data!['rank'] as Map<String, dynamic>);
  }

  @override
  ExerciseRank preview({
    required Exercise exercise,
    required ExerciseTrackingMode mode,
    required double value,
    double? baselineValue,
  }) => _rankPreview(exercise, mode, value, baselineValue);

  @override
  Future<RankOverview> getOverview() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/ranks/overview'),
    );
    final data = body.data!;
    return RankOverview(
      overall: _overallRank(data['overall'] as Map<String, dynamic>),
      groups: (data['groups'] as List<dynamic>)
          .map((item) => _muscleRank(item as Map<String, dynamic>))
          .toList(),
      lastSessionChanges:
          ((data['lastSessionChanges'] as List<dynamic>?) ?? const [])
              .cast<String>(),
    );
  }

  @override
  Future<List<OverallRankHistoryPoint>> getHistory() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/ranks/history'),
    );
    return (body.data!['history'] as List<dynamic>)
        .map((item) => _overallHistory(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<RankAnalysisData> getAnalysis() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/ranks/analysis'),
    );
    final data = body.data!;
    return RankAnalysisData(
      categories: ((data['categories'] as List<dynamic>?) ?? const [])
          .map((item) => _rankCategorySummary(item as Map<String, dynamic>))
          .toList(),
      tierDistribution: ((data['tierDistribution'] as List<dynamic>?) ?? const [])
          .map((item) => _rankTierCount(item as Map<String, dynamic>))
          .toList(),
      weeklyRankUps: ((data['weeklyRankUps'] as List<dynamic>?) ?? const [])
          .map((item) => _weeklyRankUpCount(item as Map<String, dynamic>))
          .toList(),
      upcomingTargets: ((data['upcomingTargets'] as List<dynamic>?) ?? const [])
          .map((item) => _rankUpcomingTarget(item as Map<String, dynamic>))
          .toList(),
    );
  }
}

class ApiSessionRepository implements SessionRepository {
  ApiSessionRepository(this._dio, this._restStore);
  final Dio _dio;
  final RestTimerStore _restStore;
  final _rest = <String, DateTime?>{};
  final _setExercise = <String, String>{};
  final _sessionWeightUnits = <String, WeightUnit>{};
  bool? _offlineSetSyncSupported;
  Future<Map<String, dynamic>> _record() async => (await _request(
    () => _dio.get<Map<String, dynamic>>('/v1/record'),
  )).data!;
  Future<WorkoutSession> _detail(
    String id, {
    String? planId,
    String? planDayId,
  }) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/sessions/$id'),
    );
    final weightUnit = _expoSessionWeightUnit(body.data!);
    final session = _session(
      body.data!,
      planId: planId,
      planDayId: planDayId,
      restEndsAt: _rest[id] ?? await _restStore.read(id),
      setExercise: _setExercise,
      weightUnit: weightUnit,
    );
    _sessionWeightUnits[session.id] = weightUnit;
    return session;
  }

  @override
  Future<WorkoutSession?> activeSession() async {
    final record = await _record();
    final active =
        (record['dashboard'] as Map<String, dynamic>)['activeSession'];
    if (active == null) return null;
    final item = active as Map<String, dynamic>;
    return _detail(item['id'] as String);
  }

  @override
  Future<WorkoutSession> getSession(String id) => _detail(id);
  @override
  Future<WorkoutSession> startSession(
    String planId, [
    String? planDayId,
  ]) async {
    if (planDayId == null)
      throw const AppFailure(
        'day_required',
        'Choose a training day before starting.',
      );
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/sessions',
        data: {'routineDayId': planDayId},
      ),
    );
    final session = body.data!['session'] as Map<String, dynamic>;
    return _detail(
      session['id'] as String,
      planId: planId,
      planDayId: planDayId,
    );
  }

  @override
  Future<WorkoutSession> startFreeformSession() async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>('/v1/sessions/freeform'),
    );
    final session = body.data!['session'] as Map<String, dynamic>;
    return _detail(session['id'] as String);
  }

  @override
  Future<WorkoutSession> updateRest(String id, DateTime? restEndsAt) async {
    _rest[id] = restEndsAt;
    await _restStore.write(id, restEndsAt);
    return _detail(id);
  }

  @override
  Future<SessionExercise> addExercise(
    String sessionId,
    String exerciseId,
  ) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/sessions/$sessionId/exercises',
        data: {'exerciseId': exerciseId},
      ),
    );
    return (await _detail(
      sessionId,
    )).exercises.where((row) => row.exerciseId == exerciseId).first;
  }

  @override
  Future<SessionExercise> importCalistreeExercise(
    String sessionId,
    String slug,
  ) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/sessions/$sessionId/calistree-exercises',
        data: {'slug': slug},
      ),
    );
    final entry = body.data!['entry'] as Map<String, dynamic>;
    return (await _detail(
      sessionId,
    )).exercises.where((row) => row.exerciseId == entry['exerciseId']).first;
  }

  @override
  Future<void> removeExercise(
    String sessionId,
    String sessionExerciseId,
  ) async => throw const AppFailure(
    'session_exercise_remove_unavailable',
    'The current Expo API does not support removing an exercise from a started session.',
  );

  @override
  Future<bool> supportsOfflineSetSync() async {
    if (_offlineSetSyncSupported != null) return _offlineSetSyncSupported!;
    try {
      final body = await _request(
        () => _dio.get<Map<String, dynamic>>('/v1/capabilities'),
      );
      return _offlineSetSyncSupported = body.data?['offlineSetSync'] == true;
    } on AppFailure {
      // Older deployments remain online-only. Never queue a command unless
      // the server has explicitly promised idempotent replay support.
      return _offlineSetSyncSupported = false;
    }
  }

  @override
  Future<SetLogResult> createSet(
    String sessionExerciseId,
    double weightKg,
    int reps, {
    bool isWarmup = false,
    int? durationSeconds,
    String? clientOperationId,
  }) async {
    final sessionId = await _activeId();
    final weightUnit = _sessionWeightUnits[sessionId];
    if (weightUnit == null) {
      throw const AppFailure(
        'session_weight_unit_missing',
        'Reload the workout before logging a set.',
      );
    }
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/sessions/$sessionId/sets',
        data: {
          'exerciseId': sessionExerciseId,
          if (durationSeconds == null) 'weight': fromKg(weightKg, weightUnit),
          if (durationSeconds == null) 'reps': reps,
          'durationSeconds': ?durationSeconds,
          'isWarmup': isWarmup,
          'clientOperationId': ?clientOperationId,
        },
      ),
    );
    final set = body.data!['set'] as Map<String, dynamic>;
    _setExercise[set['id'] as String] = sessionExerciseId;
    final record = body.data!['personalRecord'] as Map<String, dynamic>?;
    return SetLogResult(
      set: _set(set, weightUnit),
      personalRecord: record == null
          ? null
          : _personalRecord(record, weightUnit),
    );
  }

  @override
  Future<LoggedSet> updateSet(
    String id,
    double weightKg,
    int reps, {
    bool isWarmup = false,
    int? durationSeconds,
  }) async {
    final exerciseId = _setExercise[id];
    if (exerciseId == null)
      throw const AppFailure(
        'set_context_missing',
        'Reload the workout before editing this set.',
      );
    final sessionId = await _activeId();
    final weightUnit = _sessionWeightUnits[sessionId];
    if (weightUnit == null) {
      throw const AppFailure(
        'session_weight_unit_missing',
        'Reload the workout before editing this set.',
      );
    }
    await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/sets/$id',
        data: {
          'exerciseId': exerciseId,
          if (durationSeconds == null) 'weight': fromKg(weightKg, weightUnit),
          if (durationSeconds == null) 'reps': reps,
          'durationSeconds': ?durationSeconds,
          'isWarmup': isWarmup,
        },
      ),
    );
    return (await _detail(
      sessionId,
    )).exercises.expand((row) => row.sets).where((set) => set.id == id).first;
  }

  @override
  Future<void> deleteSet(String id) async {
    await _request(() => _dio.delete<void>('/v1/sets/$id'));
    _setExercise.remove(id);
  }

  @override
  Future<WorkoutSession> complete(String id) async {
    final response = await _request(
      () => _dio.post<Map<String, dynamic>>('/v1/sessions/$id/complete'),
    );
    _rest.remove(id);
    await _restStore.write(id, null);
    final updates =
        ((response.data!['rankUpdates'] as List<dynamic>?) ?? const []).map((
          item,
        ) {
          final value = item as Map<String, dynamic>;
          return ExerciseRankUpdate(
            exerciseId: value['exerciseId'] as String,
            tier: switch (value['tier'] as String) {
              'Bronze' => ExerciseRankTier.bronze,
              'Silver' => ExerciseRankTier.silver,
              'Gold' => ExerciseRankTier.gold,
              'Platinum' => ExerciseRankTier.platinum,
              _ => ExerciseRankTier.transmuted,
            },
            established: value['established'] as bool,
          );
        }).toList();
    return (await _detail(id)).copyWith(rankUpdates: updates);
  }

  @override
  Future<void> discard(String id) async {
    try {
      await _request(() => _dio.delete<void>('/v1/sessions/$id'));
    } catch (_) {
      // Treat as idempotent discard if already removed
    }
    _rest.remove(id);
    await _restStore.write(id, null);
  }

  @override
  Future<void> deleteCompletedSession(String id) => discard(id);

  @override
  Future<List<CompletedSessionSummary>> completedHistory() async {
    final record = await _record();
    final raw = (record['sessions'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .where((item) => item['status'] == 'completed')
        .toList();
    final sessions = await Future.wait(
      raw.map((item) => _detail(item['id'] as String)),
    );
    return sessions
        .map(
          (item) => CompletedSessionSummary(
            id: item.id,
            planId: item.planId,
            planDayId: item.planDayId,
            planName: item.planName,
            planDayName: item.planDayName,
            startedAt: item.startedAt,
            completedAt: item.completedAt!,
            durationSeconds: item.duration.inSeconds,
            workingSetCount: item.workingSetCount,
            totalVolumeKg: item.totalVolumeKg,
          ),
        )
        .toList();
  }

  Future<String> _activeId() async {
    final active = await activeSession();
    if (active == null)
      throw const AppFailure(
        'session_not_active',
        'This workout is no longer active.',
      );
    return active.id;
  }
}

class ApiRecoveryRepository implements RecoveryRepository {
  ApiRecoveryRepository(this._dio);
  final Dio _dio;
  @override
  Future<List<RecoveryCheckin>> listCheckins() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/recovery-checkins'),
    );
    return (body.data!['checkins'] as List<dynamic>).map((value) {
      final item = value as Map<String, dynamic>;
      return RecoveryCheckin(
        date: DateTime.parse(item['checked_on'] as String),
        recoveryScore: item['energy'] as int,
        sleepHours: (item['sleep_duration_minutes'] as num?)?.toDouble() == null
            ? null
            : (item['sleep_duration_minutes'] as num).toDouble() / 60,
        sorenessScore: item['soreness'] as int?,
        stressScore: item['stress'] as int?,
        note: item['note'] as String?,
      );
    }).toList();
  }

  @override
  Future<RecoveryCheckin> saveCheckin(RecoveryCheckin checkin) async {
    final date =
        '${checkin.date.year.toString().padLeft(4, '0')}-${checkin.date.month.toString().padLeft(2, '0')}-${checkin.date.day.toString().padLeft(2, '0')}';
    await _request(
      () => _dio.put<Map<String, dynamic>>(
        '/v1/recovery-checkins/$date',
        data: {
          'recoveryScore': checkin.recoveryScore,
          if (checkin.sleepHours != null) 'sleepHours': checkin.sleepHours,
          if (checkin.sorenessScore != null)
            'sorenessScore': checkin.sorenessScore,
          if (checkin.stressScore != null) 'stressScore': checkin.stressScore,
          if (checkin.note?.isNotEmpty == true) 'note': checkin.note,
        },
      ),
    );
    return checkin;
  }
}

Future<Response<T>> _request<T>(Future<Response<T>> Function() request) async {
  try {
    return await request();
  } on DioException catch (error) {
    final data = error.response?.data;
    final rawError = data is Map ? data['error'] : null;
    final serverCode = data is Map ? data['code'] : null;
    final message = rawError is String
        ? rawError
        : rawError is Map && rawError['message'] is String
        ? rawError['message'] as String
        : 'Unable to reach the Transmute service. Check your connection and retry.';
    final status = error.response?.statusCode;
    final network = switch (error.type) {
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => true,
      _ => false,
    };
    final code = serverCode == 'active_session_exists'
        ? 'active_session_exists'
        : switch (status) {
            401 => 'unauthorized',
            404 => 'not_found',
            409 => 'conflict',
            400 || 422 => 'validation_error',
            int value when value >= 500 => 'server_error',
            _ when network => 'network_error',
            _ => 'request_failed',
          };
    throw AppFailure(
      code,
      message,
      retryable: network || (status ?? 0) >= 500,
      activeSessionId: data is Map && data['activeSessionId'] is String
          ? data['activeSessionId'] as String
          : null,
    );
  }
}

AuthSession _auth(Map<String, dynamic> map) => AuthSession(
  accessToken: map['accessToken'] as String,
  refreshToken: map['refreshToken'] as String,
  expiresAt: DateTime.now().add(
    Duration(seconds: map['accessTokenExpiresInSeconds'] as int),
  ),
  user: _user(map['user'] as Map<String, dynamic>),
);
User _user(Map<String, dynamic> map) => User(
  id: map['id'] as String,
  username: map['username'] as String,
  displayName: map['name'] as String?,
  weightUnit: WeightUnit.lb,
);
Exercise _exercise(Map<String, dynamic> map) => Exercise(
  id: map['id'] as String,
  name: map['name'] as String,
  category: map['category'] as String,
  muscleGroup: (map['muscleGroup'] ?? map['muscle_group']) as String?,
  demoUrl: (map['demoUrl'] ?? map['demo_url']) as String?,
  demoSourceName: (map['demoSourceName'] ?? map['demo_source_name']) as String?,
);
AiWorkoutPlanDraft _aiWorkoutDraft(Map<String, dynamic> map) =>
    AiWorkoutPlanDraft(
      name: map['name'] as String,
      description: map['description'] as String?,
      days: (map['days'] as List<dynamic>).map((value) {
        final day = value as Map<String, dynamic>;
        return AiWorkoutDay(
          name: day['name'] as String,
          exercises: (day['exercises'] as List<dynamic>).map((value) {
            final exercise = value as Map<String, dynamic>;
            return AiWorkoutExercise(
              exerciseName: exercise['exerciseName'] as String,
              targetSets: (exercise['targetSets'] as num).toInt(),
              targetReps: (exercise['targetReps'] as num?)?.toInt(),
              targetWeightKg: double.tryParse(
                '${exercise['targetWeight'] ?? ''}',
              ),
            );
          }).toList(),
        );
      }).toList(),
    );
Map<String, dynamic> _aiWorkoutDraftBody(AiWorkoutPlanDraft draft) => {
  'name': draft.name,
  if (draft.description?.isNotEmpty == true) 'description': draft.description,
  'days': draft.days
      .map(
        (day) => {
          'name': day.name,
          'exercises': day.exercises
              .map(
                (exercise) => {
                  'exerciseName': exercise.exerciseName,
                  'targetSets': exercise.targetSets,
                  if (exercise.targetReps != null)
                    'targetReps': exercise.targetReps,
                  if (exercise.targetWeightKg != null)
                    'targetWeight': exercise.targetWeightKg,
                },
              )
              .toList(),
        },
      )
      .toList(),
};
WeightUnit _recordWeightUnit(Map<String, dynamic> record) =>
    ((record['settings'] as Map<String, dynamic>)['weight_unit'] as String) ==
        'kg'
    ? WeightUnit.kg
    : WeightUnit.lb;

List<WorkoutPlan> _plans(Map<String, dynamic> record, WeightUnit weightUnit) =>
    (record['workoutPlans'] as List<dynamic>).map((value) {
      final plan = value as Map<String, dynamic>;
      return WorkoutPlan(
        id: plan['id'] as String,
        name: plan['name'] as String,
        description: plan['description'] as String?,
        updatedAt: DateTime.parse(plan['createdAt'] as String),
        days: (plan['days'] as List<dynamic>).map((value) {
          final day = value as Map<String, dynamic>;
          return WorkoutPlanDay(
            id: day['id'] as String,
            name: day['name'] as String,
            sortOrder: day['sortOrder'] as int,
            exercises: (day['exercises'] as List<dynamic>).map((value) {
              final entry = value as Map<String, dynamic>;
              return PlanExercise(
                id: entry['id'] as String,
                exercise: Exercise(
                  id: entry['exerciseId'] as String,
                  name: entry['name'] as String,
                  category: entry['category'] as String,
                  muscleGroup: entry['muscleGroup'] as String?,
                  demoUrl: entry['demoUrl'] as String?,
                  demoSourceName: entry['demoSourceName'] as String?,
                ),
                sortOrder: entry['sortOrder'] as int,
                targetSets: (entry['targetSets'] as num?)?.toInt() ?? 3,
                targetReps: (entry['targetReps'] as num?)?.toInt() ?? 10,
                trackingMode: ExerciseTrackingMode.values.byName(
                  (entry['trackingMode'] as String?) ?? 'reps',
                ),
                targetDurationSeconds: (entry['targetDurationSeconds'] as num?)
                    ?.toInt(),
                targetWeightKg: entry['targetWeight'] == null
                    ? null
                    : toKg(_number(entry['targetWeight']), weightUnit),
              );
            }).toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
          );
        }).toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
      );
    }).toList();
WorkoutSession _session(
  Map<String, dynamic> body, {
  required String? planId,
  required String? planDayId,
  DateTime? restEndsAt,
  required Map<String, String> setExercise,
  required WeightUnit weightUnit,
}) {
  final info = body['session'] as Map<String, dynamic>;
  final previous = <String, List<PreviousPerformance>>{};
  for (final value in (body['previousPerformances'] as List<dynamic>)) {
    final row = value as Map<String, dynamic>;
    final exerciseId = row['exerciseId'] as String;
    previous
        .putIfAbsent(exerciseId, () => [])
        .add(
          PreviousPerformance(
            sessionId: 'previous',
            completedAt: DateTime.parse(row['startedAt'] as String),
            weightKg: toKg(
              double.tryParse('${row['weight'] ?? ''}') ?? 0,
              weightUnit,
            ),
            reps: row['reps'] as int,
            setOrder: (row['order'] as num?)?.toInt() ?? 1,
            durationSeconds: (row['durationSeconds'] as num?)?.toInt(),
          ),
        );
  }
  for (final performances in previous.values) {
    performances.sort((left, right) => left.setOrder.compareTo(right.setOrder));
  }
  final sets = (body['sets'] as List<dynamic>)
      .map((value) => _set(value as Map<String, dynamic>, weightUnit))
      .toList();
  for (final set in sets) {
    setExercise[set.id] = set.sessionExerciseId;
  }
  return WorkoutSession(
    id: info['id'] as String,
    origin: switch (info['origin'] as String?) {
      'freeform' => WorkoutSessionOrigin.freeform,
      'quick_add' => WorkoutSessionOrigin.quickAdd,
      _ => WorkoutSessionOrigin.planDay,
    },
    planId: (info['routineId'] as String?) ?? planId,
    planName:
        (info['routineName'] as String?) ??
        ((info['origin'] as String?) == 'freeform'
            ? 'Empty Workout'
            : 'Quick Add'),
    planDayId: (info['routineDayId'] as String?) ?? planDayId,
    planDayName:
        (info['dayName'] as String?) ??
        ((info['origin'] as String?) == 'freeform' ? 'Freeform' : 'Quick Add'),
    status: SessionStatus.values.byName(info['status'] as String),
    startedAt: DateTime.parse(info['startedAt'] as String),
    completedAt: info['endedAt'] == null
        ? null
        : DateTime.parse(info['endedAt'] as String),
    updatedAt: DateTime.parse(info['startedAt'] as String),
    restEndsAt: restEndsAt,
    exercises: (body['exercises'] as List<dynamic>).map((value) {
      final row = value as Map<String, dynamic>;
      final id = row['id'] as String;
      final sessionPrevious = previous[id] ?? const <PreviousPerformance>[];
      return SessionExercise(
        id: id,
        exerciseId: id,
        name: row['name'] as String,
        muscleGroup: row['muscleGroup'] as String?,
        demoUrl: row['demoUrl'] as String?,
        demoSourceName: row['demoSourceName'] as String?,
        sortOrder: 0,
        targetSets: (row['targetSets'] as num?)?.toInt() ?? 3,
        targetReps: (row['targetReps'] as num?)?.toInt() ?? 10,
        trackingMode: ExerciseTrackingMode.values.byName(
          (row['trackingMode'] as String?) ?? 'reps',
        ),
        targetDurationSeconds: (row['targetDurationSeconds'] as num?)?.toInt(),
        targetWeightKg: row['targetWeight'] == null
            ? null
            : toKg(_number(row['targetWeight']), weightUnit),
        previousPerformance: sessionPrevious.isEmpty
            ? null
            : sessionPrevious.last,
        previousPerformances: sessionPrevious,
        sets: sets.where((set) => set.sessionExerciseId == id).toList(),
      );
    }).toList(),
  );
}

class ApiFastingRepository implements FastingRepository {
  ApiFastingRepository(this._dio);
  final Dio _dio;

  @override
  Future<FastingRecord> read() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/record'),
    );
    final fasting = body.data!['fasting'] as Map<String, dynamic>;
    return FastingRecord(
      active: fasting['active'] == null
          ? null
          : _activeFast(fasting['active'] as Map<String, dynamic>),
      logs: (fasting['logs'] as List<dynamic>)
          .map((item) => _fastingLog(item as Map<String, dynamic>))
          .toList(),
    );
  }

  @override
  Future<ActiveFast> start({int? targetMinutes, String? note}) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/fasting',
        data: {
          'action': 'start',
          'targetMinutes': ?targetMinutes,
          'note': ?note,
        },
      ),
    );
    return _activeFastResponse(body.data!['active'] as Map<String, dynamic>);
  }

  @override
  Future<bool> end({String? note}) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/fasting',
        data: {'action': 'end', 'note': ?note},
      ),
    );
    return body.data!['discarded'] == true;
  }

  @override
  Future<void> deleteLog(String id) async {
    await _request(() => _dio.delete<void>('/v1/fasting/$id'));
  }
}

class ApiProgressRepository implements ProgressRepository {
  ApiProgressRepository(this._dio);
  final Dio _dio;

  @override
  Future<ProgressRecord> read() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/record'),
    );
    final record = body.data!;
    return ProgressRecord(
      photos: (record['progress'] as List<dynamic>)
          .map((item) => _progressPhoto(item as Map<String, dynamic>))
          .toList(),
      sessions: (record['sessions'] as List<dynamic>)
          .map((item) => _progressSession(item as Map<String, dynamic>))
          .toList(),
    );
  }

  @override
  Future<TrainingAnalytics> getTrainingAnalytics({
    TrainingPeriod period = TrainingPeriod.fourteenDays,
    TrainingMetric metric = TrainingMetric.volume,
  }) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/progress/training',
        queryParameters: {
          'period': period.wireValue,
          'metric': metric.wireValue,
        },
      ),
    );
    final data = body.data!;
    final summaryData = data['summary'] as Map<String, dynamic>;
    final dailyList = (data['daily'] as List<dynamic>?) ?? const [];
    return TrainingAnalytics(
      period: period,
      metric: metric,
      summary: TrainingAnalyticsSummary(
        workoutCount: summaryData['workoutCount'] as int,
        totalDurationSeconds: summaryData['totalDurationSeconds'] as int,
        totalVolumeKg: (summaryData['totalVolumeKg'] as num).toDouble(),
        totalReps: summaryData['totalReps'] as int,
        workingSetCount: summaryData['workingSetCount'] as int,
        personalRecordCount: summaryData['personalRecordCount'] as int,
      ),
      daily: dailyList
          .map(
            (item) => TrainingDailyBucket(
              date: item['date'] as String,
              sessionCount: item['sessionCount'] as int,
              durationSeconds: item['durationSeconds'] as int,
              volumeKg: (item['volumeKg'] as num).toDouble(),
              reps: item['reps'] as int,
            ),
          )
          .toList(),
    );
  }

  @override
  Future<void> create(ProgressPhotoUpload upload) async {
    if (!upload.mimeType.startsWith('image/')) {
      throw const AppFailure('invalid_progress_photo', 'Choose an image file.');
    }
    if (upload.bytes.lengthInBytes == 0 ||
        upload.bytes.lengthInBytes > 20 * 1024 * 1024) {
      throw const AppFailure(
        'progress_photo_too_large',
        'Choose an image smaller than 20 MB.',
      );
    }
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/progress/upload',
        queryParameters: {
          'fileName': upload.fileName,
          'capturedAt': _date(upload.capturedAt),
          if (upload.note != null) 'note': upload.note,
        },
        data: upload.bytes,
        options: Options(contentType: upload.mimeType),
      ),
    );
  }

  @override
  Future<Uint8List> readImageBytes(String id) async {
    final response = await _request(
      () => _dio.get<List<int>>(
        '/v1/progress/$id/image',
        options: Options(responseType: ResponseType.bytes),
      ),
    );
    final bytes = response.data;
    if (bytes == null || bytes.isEmpty) {
      throw const AppFailure(
        'progress_image_unavailable',
        'That progress photo is unavailable.',
      );
    }
    return Uint8List.fromList(bytes);
  }

  @override
  Future<void> updateCapturedAt(String id, DateTime capturedAt) async {
    await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/progress/$id',
        data: {'capturedAt': _date(capturedAt)},
      ),
    );
  }

  @override
  Future<void> delete(String id) async {
    await _request(() => _dio.delete<void>('/v1/progress/$id'));
  }
}

class ApiNutritionRepository implements NutritionRepository {
  ApiNutritionRepository(this._dio);
  final Dio _dio;

  @override
  Future<NutritionRecord> read() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/record'),
    );
    final nutrition = body.data!['nutrition'] as Map<String, dynamic>;
    return NutritionRecord(
      foods: (nutrition['foods'] as List<dynamic>)
          .map((item) => _food(item as Map<String, dynamic>))
          .toList(),
      meals: (nutrition['meals'] as List<dynamic>)
          .map((item) => _nutritionMeal(item as Map<String, dynamic>))
          .toList(),
    );
  }

  @override
  Future<DailyNutritionTarget?> getDailyTarget({String? date}) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/nutrition/targets'),
    );
    final targetMap = body.data?['target'] as Map<String, dynamic>?;
    if (targetMap == null) return null;
    return DailyNutritionTarget(
      id: targetMap['id'] as String,
      caloriesTarget: (targetMap['caloriesTarget'] as num).toInt(),
      proteinGTarget: _number(targetMap['proteinGTarget']),
      carbsGTarget: _number(targetMap['carbsGTarget']),
      fatGTarget: _number(targetMap['fatGTarget']),
      effectiveDate: targetMap['effectiveDate'] as String,
    );
  }

  @override
  Future<DailyNutritionTarget> saveDailyTarget({
    required int caloriesTarget,
    double proteinGTarget = 0,
    double carbsGTarget = 0,
    double fatGTarget = 0,
    String? effectiveDate,
  }) async {
    final payload = <String, dynamic>{
      'caloriesTarget': caloriesTarget,
      'proteinGTarget': proteinGTarget,
      'carbsGTarget': carbsGTarget,
      'fatGTarget': fatGTarget,
    };
    if (effectiveDate != null) payload['effectiveDate'] = effectiveDate;
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/nutrition/targets',
        data: payload,
      ),
    );
    final targetMap = body.data!['target'] as Map<String, dynamic>;
    return DailyNutritionTarget(
      id: targetMap['id'] as String,
      caloriesTarget: (targetMap['caloriesTarget'] as num).toInt(),
      proteinGTarget: _number(targetMap['proteinGTarget']),
      carbsGTarget: _number(targetMap['carbsGTarget']),
      fatGTarget: _number(targetMap['fatGTarget']),
      effectiveDate: targetMap['effectiveDate'] as String,
    );
  }

  @override
  Future<NutritionDiaryDay> getDiaryDay(String date) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/nutrition/diary',
        queryParameters: {'date': date},
      ),
    );
    final data = body.data!;
    final targetMap = data['target'] as Map<String, dynamic>?;
    final target = targetMap == null
        ? null
        : DailyNutritionTarget(
            id: targetMap['id'] as String,
            caloriesTarget: (targetMap['caloriesTarget'] as num).toInt(),
            proteinGTarget: _number(targetMap['proteinGTarget']),
            carbsGTarget: _number(targetMap['carbsGTarget']),
            fatGTarget: _number(targetMap['fatGTarget']),
            effectiveDate: targetMap['effectiveDate'] as String,
          );
    final consumed = data['consumed'] as Map<String, dynamic>;
    final mealsList = (data['meals'] as List<dynamic>)
        .map((item) => _nutritionDiaryMeal(item as Map<String, dynamic>))
        .toList();

    return NutritionDiaryDay(
      date: data['date'] as String,
      target: target,
      consumedCalories: (consumed['calories'] as num).toInt(),
      consumedProteinG: _number(consumed['proteinG']),
      consumedCarbsG: _number(consumed['carbsG']),
      consumedFatG: _number(consumed['fatG']),
      remainingCalories: (data['remainingCalories'] as num?)?.toInt(),
      meals: mealsList,
    );
  }

  @override
  Future<Food> createFood(Food food) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/foods',
        data: {
          'name': food.name,
          'barcodeUpc': ?food.barcodeUpc,
          'caloriesKcal': food.caloriesKcal.round(),
          'proteinG': food.proteinG,
          'carbsG': food.carbsG,
          'fatG': food.fatG,
          'servingSizeValue': ?food.servingSizeValue,
          'servingSizeUnit': ?food.servingSizeUnit?.name.replaceFirst(
            'flOz',
            'fl oz',
          ),
          'servingSizeText': ?food.servingSizeText,
        },
      ),
    );
    final created = body.data!['food'] as Map<String, dynamic>;
    return Food(
      id: created['id'] as String,
      name: created['name'] as String,
      caloriesKcal: (created['calories_kcal'] as num).toDouble(),
      proteinG: _number(created['protein_g']),
      carbsG: _number(created['carbs_g']),
      fatG: _number(created['fat_g']),
      barcodeUpc: food.barcodeUpc,
      servingSizeValue: food.servingSizeValue,
      servingSizeUnit: food.servingSizeUnit,
      servingSizeText: food.servingSizeText,
    );
  }

  @override
  Future<void> createMeal(
    MealType type,
    List<MealItemInput> items, {
    DateTime? consumedAt,
  }) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/meals',
        data: {
          'mealType': type.name,
          if (consumedAt != null)
            'consumedAt': consumedAt.toUtc().toIso8601String(),
          'items': items
              .map((item) => {'foodId': item.foodId, 'grams': item.grams})
              .toList(),
        },
      ),
    );
  }

  @override
  Future<void> updateMeal(
    String id, {
    required MealType type,
    required double grams,
    required DateTime consumedAt,
  }) async {
    await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/meals/$id',
        data: {
          'mealType': type.name,
          'grams': grams,
          'consumedAt': consumedAt.toUtc().toIso8601String(),
        },
      ),
    );
  }

  @override
  Future<void> deleteMeal(String id) async {
    await _request(() => _dio.delete<void>('/v1/meals/$id'));
  }

  @override
  Future<void> uploadMealPhoto(
    String mealId,
    ProgressPhotoUpload upload,
  ) async {
    if (!upload.mimeType.startsWith('image/') ||
        upload.bytes.isEmpty ||
        upload.bytes.lengthInBytes > 20 * 1024 * 1024) {
      throw const AppFailure(
        'invalid_meal_photo',
        'Choose an image smaller than 20 MB.',
      );
    }
    final signed = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/meals/$mealId/photo/presign',
        data: {'fileName': upload.fileName, 'contentType': upload.mimeType},
      ),
    );
    try {
      await Dio().put<void>(
        signed.data!['url'] as String,
        data: upload.bytes,
        options: Options(headers: {'content-type': upload.mimeType}),
      );
    } on DioException catch (_) {
      throw const AppFailure(
        'meal_photo_upload_failed',
        'The meal photo could not be uploaded.',
      );
    }
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/meals/$mealId/photo',
        data: {
          'objectKey': signed.data!['key'] as String,
          'mimeType': upload.mimeType,
          'sizeBytes': upload.bytes.lengthInBytes,
        },
      ),
    );
  }

  @override
  Future<NutritionLookup> lookupBarcode(String code) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/barcodes/$code'),
    );
    final value = body.data!;
    return NutritionLookup(
      found: value['found'] == true,
      source: value['source'] as String,
      food: value['food'] == null
          ? null
          : _barcodeFood(value['food'] as Map<String, dynamic>),
    );
  }

  @override
  Future<NutritionLookup> parseNutritionLabel(List<int> bytes) async {
    if (bytes.length > 9 * 1024 * 1024) {
      throw const AppFailure(
        'label_too_large',
        'Choose a readable nutrition-label image smaller than 9 MB.',
      );
    }
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/nutrition-label/parse',
        data: {'imageBase64': base64Encode(bytes)},
      ),
    );
    final value = body.data!;
    final parsed = value['parsed'] as Map<String, dynamic>;
    return NutritionLookup(
      found: true,
      source: value['source'] as String,
      confidence: _number(parsed['parseConfidence']),
      food: Food(
        id: 'draft',
        name: parsed['name'] as String? ?? '',
        caloriesKcal: _number(parsed['caloriesKcal']),
        proteinG: _number(parsed['proteinG']),
        carbsG: _number(parsed['carbsG']),
        fatG: _number(parsed['fatG']),
        servingSizeValue: parsed['servingSizeValue'] == null
            ? null
            : _number(parsed['servingSizeValue']),
        servingSizeUnit: _servingUnit(parsed['servingSizeUnit']),
        servingSizeText: parsed['servingSizeText'] as String?,
      ),
    );
  }

  @override
  Future<FoodPhotoAnalysis> analyzeFoodPhoto(List<int> bytes) async {
    if (bytes.length > 9 * 1024 * 1024) {
      throw const AppFailure(
        'food_photo_too_large',
        'Choose a food photo smaller than 9 MB.',
      );
    }
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/nutrition-photo/analyze',
        data: {'imageBase64': base64Encode(bytes)},
      ),
    );
    final value = body.data!;
    final candidatesList = (value['candidates'] as List<dynamic>?) ?? [];
    return FoodPhotoAnalysis(
      source: value['source'] as String? ?? 'ai',
      suggestedPortionGrams: value['suggestedPortionGrams'] == null
          ? null
          : _number(value['suggestedPortionGrams']),
      candidates: candidatesList.map((item) {
        final map = item as Map<String, dynamic>;
        return FoodCandidate(
          name: map['name'] as String? ?? 'Food',
          caloriesKcal: _number(map['caloriesKcal']),
          proteinG: _number(map['proteinG']),
          carbsG: _number(map['carbsG']),
          fatG: _number(map['fatG']),
          servingSizeValue: map['servingSizeValue'] == null
              ? null
              : _number(map['servingSizeValue']),
          servingSizeUnit: _servingUnit(map['servingSizeUnit']),
          servingSizeText: map['servingSizeText'] as String?,
          confidence: map['confidence'] == null ? null : _number(map['confidence']),
          estimatedPortionGrams: map['estimatedPortionGrams'] == null
              ? null
              : _number(map['estimatedPortionGrams']),
        );
      }).toList(),
    );
  }

  @override
  Future<List<Recipe>> getRecipes({String? query}) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/recipes',
        queryParameters: {
          if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
        },
      ),
    );
    final list = (body.data!['recipes'] as List<dynamic>?) ?? [];
    return list.map((item) => _recipe(item as Map<String, dynamic>)).toList();
  }

  @override
  Future<Recipe> getRecipe(String recipeId) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/recipes/$recipeId'),
    );
    return _recipe(body.data!['recipe'] as Map<String, dynamic>);
  }

  @override
  Future<void> logRecipeAsMeal({
    required String recipeId,
    required double portionServings,
    required MealType mealType,
    required DateTime consumedAt,
  }) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/recipes/$recipeId/log',
        data: {
          'portionServings': portionServings,
          'mealType': mealType.name,
          'consumedAt': consumedAt.toUtc().toIso8601String(),
        },
      ),
    );
  }
}

Recipe _recipe(Map<String, dynamic> map) {
  final ingredientsList = (map['ingredients'] as List<dynamic>?) ?? [];
  final instructionsList = (map['instructions'] as List<dynamic>?) ?? [];

  return Recipe(
    id: map['id'] as String,
    title: map['title'] as String,
    description: map['description'] as String? ?? '',
    authorName: map['authorName'] as String? ?? 'Transmute Alchemist',
    servings: (map['servings'] as num?)?.toInt() ?? 1,
    servingCaloriesKcal: _number(map['servingCaloriesKcal']),
    servingProteinG: _number(map['servingProteinG']),
    servingCarbsG: _number(map['servingCarbsG']),
    servingFatG: _number(map['servingFatG']),
    servingSizeGrams: map['servingSizeGrams'] == null
        ? 100
        : _number(map['servingSizeGrams']),
    servingSizeUnit: _servingUnit(map['servingSizeUnit']) ?? ServingUnit.g,
    imageUrl: map['imageUrl'] as String?,
    ingredients: ingredientsList.map((item) {
      final ing = item as Map<String, dynamic>;
      return RecipeIngredient(
        name: ing['name'] as String? ?? '',
        amount: _number(ing['amount']),
        unit: ing['unit'] as String? ?? 'g',
      );
    }).toList(),
    instructions: instructionsList.map((item) => item.toString()).toList(),
    version: (map['version'] as num?)?.toInt() ?? 1,
    isCurated: map['isCurated'] == true,
  );
}

class ApiArcanaRepository implements ArcanaRepository {
  ApiArcanaRepository(this._dio);
  final Dio _dio;

  @override
  Future<ArcanaData> read() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/arcana'),
    );
    return mapArcanaResponse(body.data!);
  }

  @override
  Future<ArcanaData> pin(ArcanaSlot slot, String cardId) async {
    final body = await _request(
      () => _dio.put<Map<String, dynamic>>(
        '/v1/arcana/pins',
        data: {'slot': slot.name, 'cardId': cardId},
      ),
    );
    return mapArcanaResponse(body.data!);
  }

  @override
  Future<ArcanaData> reconcile() async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>('/v1/arcana/reconcile'),
    );
    return mapArcanaResponse(body.data!['arcana'] as Map<String, dynamic>);
  }
}

class ApiFriendsRepository implements FriendsRepository {
  ApiFriendsRepository(this._dio);
  final Dio _dio;

  @override
  Future<FriendsRecord> read() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/record'),
    );
    return _friends(body.data!['friends'] as Map<String, dynamic>);
  }

  @override
  Future<SharedWorkoutSession> getSharedSession(String sessionId) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/sessions/$sessionId/share'),
    );
    return _sharedWorkoutSession(body.data!);
  }

  @override
  Future<void> sendRequest(String username) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/friends',
        data: {'username': username.trim()},
      ),
    );
  }

  @override
  Future<void> accept(String requestId) async {
    await _request(() => _dio.post<void>('/v1/friends/$requestId/accept'));
  }

  @override
  Future<void> reject(String requestId) async {
    await _request(() => _dio.post<void>('/v1/friends/$requestId/reject'));
  }

  @override
  Future<void> remove(String userId) async {
    await _request(() => _dio.delete<void>('/v1/friends/$userId'));
  }

  @override
  Future<PaginatedFriendActivity> getActivityFeed({String? cursor, int? limit}) async {
    final queryParams = <String, dynamic>{};
    if (cursor != null) queryParams['cursor'] = cursor;
    if (limit != null) queryParams['limit'] = limit;
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/friends/activity',
        queryParameters: queryParams,
      ),
    );
    final data = body.data!;
    final list = ((data['activity'] as List<dynamic>?) ?? const [])
        .map((item) => _friendActivity(item as Map<String, dynamic>))
        .toList();
    return PaginatedFriendActivity(
      activity: list,
      nextCursor: data['nextCursor'] as String?,
    );
  }

  @override
  Future<SocialPrivacyPreferences> getSocialPreferences() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/social/preferences'),
    );
    final data = body.data!;
    return SocialPrivacyPreferences(
      socialActivityOptIn: data['socialActivityOptIn'] as bool? ?? true,
      leagueOptIn: data['leagueOptIn'] as bool? ?? false,
      arcanaThreadOptIn: data['arcanaThreadOptIn'] as bool? ?? true,
    );
  }

  @override
  Future<SocialPrivacyPreferences> updateSocialPreferences({
    bool? socialActivityOptIn,
    bool? leagueOptIn,
    bool? arcanaThreadOptIn,
  }) async {
    final payload = <String, dynamic>{};
    if (socialActivityOptIn != null) payload['socialActivityOptIn'] = socialActivityOptIn;
    if (leagueOptIn != null) payload['leagueOptIn'] = leagueOptIn;
    if (arcanaThreadOptIn != null) payload['arcanaThreadOptIn'] = arcanaThreadOptIn;
    final body = await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/social/preferences',
        data: payload,
      ),
    );
    final data = body.data!;
    return SocialPrivacyPreferences(
      socialActivityOptIn: data['socialActivityOptIn'] as bool? ?? true,
      leagueOptIn: data['leagueOptIn'] as bool? ?? false,
      arcanaThreadOptIn: data['arcanaThreadOptIn'] as bool? ?? true,
    );
  }

  @override
  Future<FriendInvitation> createInvitation() async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>('/v1/friends/invitations'),
    );
    final data = body.data!;
    return FriendInvitation(
      token: data['token'] as String,
      url: data['url'] as String,
      createdAt: DateTime.parse(data['createdAt'] as String),
    );
  }

  @override
  Future<ResolvedFriendInvitation> resolveInvitation(String token) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/friends/invitations/$token'),
    );
    final data = body.data!;
    return ResolvedFriendInvitation(
      inviterId: data['inviterId'] as String,
      username: data['username'] as String,
      name: data['name'] as String?,
    );
  }

  @override
  Future<void> revokeInvitation(String token) async {
    await _request(() => _dio.delete<void>('/v1/friends/invitations/$token'));
  }

  @override
  Future<LeaderboardResponse> getFriendsLeaderboard({String? period}) async {
    final queryParams = <String, dynamic>{};
    if (period != null) queryParams['period'] = period;
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/leaderboards/friends',
        queryParameters: queryParams,
      ),
    );
    final data = body.data!;
    final entries = ((data['entries'] as List<dynamic>?) ?? const [])
        .map((e) => _leaderboardEntry(e as Map<String, dynamic>))
        .toList();
    final currentEntry = data['currentUserEntry'] == null
        ? null
        : _leaderboardEntry(data['currentUserEntry'] as Map<String, dynamic>);
    return LeaderboardResponse(
      period: data['period'] as String,
      tieRule: data['tieRule'] as String,
      entries: entries,
      currentUserEntry: currentEntry,
    );
  }

  @override
  Future<LeagueResponse> getLeagueStandings({String? period}) async {
    final queryParams = <String, dynamic>{};
    if (period != null) queryParams['period'] = period;
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>(
        '/v1/leagues',
        queryParameters: queryParams,
      ),
    );
    final data = body.data!;
    final entries = ((data['entries'] as List<dynamic>?) ?? const [])
        .map((e) => _leagueStandingEntry(e as Map<String, dynamic>))
        .toList();
    final currentEntry = data['currentUserEntry'] == null
        ? null
        : _leagueStandingEntry(data['currentUserEntry'] as Map<String, dynamic>);
    return LeagueResponse(
      period: data['period'] as String,
      cohortSize: data['cohortSize'] as int,
      tieRule: data['tieRule'] as String,
      isEligible: data['isEligible'] as bool,
      eligibleExerciseCount: data['eligibleExerciseCount'] as int,
      isOptedIn: data['isOptedIn'] as bool,
      entries: entries,
      currentUserEntry: currentEntry,
    );
  }

  @override
  Future<FriendProfile> getFriendProfile(String userId) async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/friends/$userId/profile'),
    );
    return _friendProfile(body.data!);
  }

  @override
  Future<SessionKudosSummary> toggleSessionKudos(
    String sessionId,
    KudosKind kind,
  ) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/sessions/$sessionId/kudos',
        data: {'kind': kind.name},
      ),
    );
    return _sessionKudos(body.data!, fallbackSessionId: sessionId);
  }
}

class ApiPreferencesRepository implements PreferencesRepository {
  ApiPreferencesRepository(this._dio);
  final Dio _dio;

  @override
  Future<UserPreferences> read() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/preferences'),
    );
    return _preferences(body.data!['settings'] as Map<String, dynamic>);
  }

  @override
  Future<UserPreferences> setWeightUnit(WeightUnit unit) async {
    await _request(
      () => _dio.put<Map<String, dynamic>>(
        '/v1/preferences/weight-unit',
        data: {'weightUnit': unit == WeightUnit.kg ? 'kg' : 'lbs'},
      ),
    );
    return read();
  }

  @override
  Future<UserPreferences> setActivePlan(String? planId) async {
    await _request(
      () => _dio.put<Map<String, dynamic>>(
        '/v1/preferences/active-plan',
        data: {'routineId': planId},
      ),
    );
    return read();
  }

  @override
  Future<ThemePreference?> getTheme() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/preferences/theme'),
    );
    final preference = body.data!['preference'];
    return preference == null
        ? null
        : _themePreference(preference as Map<String, dynamic>);
  }

  @override
  Future<ThemePreference> setTheme(ThemePreference preference) async {
    final body = await _request(
      () => _dio.put<Map<String, dynamic>>(
        '/v1/preferences/theme',
        data: _themePreferenceBody(preference),
      ),
    );
    return _themePreference(body.data!['preference'] as Map<String, dynamic>);
  }
}

class ApiGoalRepository implements GoalRepository {
  ApiGoalRepository(this._dio);
  final Dio _dio;
  @override
  Future<List<Goal>> listGoals() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/goals'),
    );
    return (body.data!['goals'] as List<dynamic>)
        .map((value) => _goal(value as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<Goal> createGoal(Goal goal) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/goals',
        data: {
          'title': goal.title,
          'category': goal.category.name,
          'baselineValue': goal.baseline,
          'targetValue': goal.target,
          'unit': goal.unit,
          'targetDate': goal.targetDate.toIso8601String().substring(0, 10),
          if (goal.exerciseId != null) 'exerciseId': goal.exerciseId,
          if (goal.trackingMode != null) 'trackingMode': goal.trackingMode!.name,
        },
      ),
    );
    return _goal(body.data!['goal'] as Map<String, dynamic>);
  }

  @override
  Future<Goal> updateStatus(String goalId, GoalStatus status) async {
    final body = await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/goals/$goalId',
        data: {'status': status.name},
      ),
    );
    return _goal(body.data!['goal'] as Map<String, dynamic>);
  }

  @override
  Future<void> deleteGoal(String goalId) =>
      _request(() => _dio.delete<void>('/v1/goals/$goalId'));

  @override
  Future<void> assess(
    String goalId,
    double value,
    String note, {
    String? decision,
  }) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/goals/$goalId/assessments',
        data: {
          'value': value,
          'note': note,
          if (decision?.isNotEmpty == true) 'decision': decision,
        },
      ),
    );
  }
}

class ApiBodyweightRepository implements BodyweightRepository {
  ApiBodyweightRepository(this._dio);
  final Dio _dio;

  @override
  Future<List<BodyweightMeasurement>> listMeasurements() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/bodyweight'),
    );
    return (body.data!['measurements'] as List<dynamic>)
        .map((value) => _bodyweightMeasurement(value as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<BodyweightMeasurement> logMeasurement({
    required String measuredAt,
    required double weightKg,
    String? notes,
  }) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/bodyweight',
        data: {
          'measuredAt': measuredAt,
          'weightKg': weightKg,
          if (notes != null && notes.isNotEmpty) 'notes': notes,
        },
      ),
    );
    return _bodyweightMeasurement(
      body.data!['measurement'] as Map<String, dynamic>,
    );
  }

  @override
  Future<void> deleteMeasurement(String id) =>
      _request(() => _dio.delete<void>('/v1/bodyweight/$id'));
}

class ApiProgressionRepository implements ProgressionRepository {
  ApiProgressionRepository(this._dio);
  final Dio _dio;

  @override
  Future<ProgressionData> getProgression() async {
    final response = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/progression'),
    );
    return _progressionData(response.data!);
  }

  @override
  Future<void> claimReward(String rewardId) async {
    await _request(
      () => _dio.post<Map<String, dynamic>>('/v1/rewards/$rewardId/claim'),
    );
  }
}

class ApiStreakRepository implements StreakRepository {
  ApiStreakRepository(this._dio);
  final Dio _dio;

  @override
  Future<StreakData> getStreaks({int? year, int? month}) async {
    final query = <String, dynamic>{};
    if (year != null) query['year'] = year;
    if (month != null) query['month'] = month;
    final response = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/streaks', queryParameters: query),
    );
    return _streakData(response.data!);
  }

  @override
  Future<void> updateTimezone(String timezone) async {
    await _request(
      () => _dio.patch<Map<String, dynamic>>('/v1/user/timezone', data: {'timezone': timezone}),
    );
  }
}

class ApiPlanningRepository implements PlanningRepository {
  ApiPlanningRepository(this._dio);
  final Dio _dio;
  @override
  Future<List<TrainingBlock>> listBlocks() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/training-blocks'),
    );
    return (body.data!['blocks'] as List<dynamic>)
        .map((item) => _block(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<TrainingBlock> createBlock(TrainingBlock block) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/training-blocks',
        data: {
          'name': block.name,
          'startDate': _date(block.startDate),
          'endDate': _date(block.endDate),
          'targetSessionsPerWeek': block.targetSessionsPerWeek,
          if (block.note?.isNotEmpty == true) 'note': block.note,
        },
      ),
    );
    return _block(body.data!['block'] as Map<String, dynamic>);
  }

  @override
  Future<TrainingBlock> updateBlock(
    String blockId, {
    TrainingBlockStatus? status,
    String? note,
    String? endedReason,
    String? replacementBlockId,
  }) async {
    final body = await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/training-blocks/$blockId',
        data: {
          'status': ?status?.name,
          'note': ?note,
          'endedReason': ?endedReason,
          'replacementBlockId': ?replacementBlockId,
        },
      ),
    );
    return _block(body.data!['block'] as Map<String, dynamic>);
  }

  @override
  Future<ScheduledBlockSession> scheduleSession(
    String blockId,
    ScheduledBlockSession session,
  ) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/training-blocks/$blockId/sessions',
        data: {
          'scheduledFor': _date(session.scheduledFor),
          'status': session.status.name,
          'isDeload': session.isDeload,
          'isRecoverySession': session.isRecoverySession,
          'note': ?session.note,
        },
      ),
    );
    return _scheduledSession(body.data!['session'] as Map<String, dynamic>);
  }

  @override
  Future<ScheduledBlockSession> updateScheduledSession(
    String sessionId, {
    DateTime? scheduledFor,
    ScheduledBlockSessionStatus? status,
    bool? isDeload,
    bool? isRecoverySession,
    String? note,
  }) async {
    final body = await _request(
      () => _dio.patch<Map<String, dynamic>>(
        '/v1/training-block-sessions/$sessionId',
        data: {
          'scheduledFor': ?(scheduledFor == null ? null : _date(scheduledFor)),
          'status': ?status?.name,
          'isDeload': ?isDeload,
          'isRecoverySession': ?isRecoverySession,
          'note': ?note,
        },
      ),
    );
    return _scheduledSession(body.data!['session'] as Map<String, dynamic>);
  }

  @override
  Future<List<WeeklyReview>> listReviews() async {
    final body = await _request(
      () => _dio.get<Map<String, dynamic>>('/v1/weekly-reviews'),
    );
    return (body.data!['reviews'] as List<dynamic>)
        .map((item) => _review(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<WeeklyReview> createReview(WeeklyReview review) async {
    final body = await _request(
      () => _dio.post<Map<String, dynamic>>(
        '/v1/weekly-reviews',
        data: {
          'weekStart': _date(review.weekStart),
          'weekEnd': _date(review.weekEnd),
          'reflection': review.reflection,
          'decision': review.decision,
          if (review.adjustments?.isNotEmpty == true)
            'adjustments': review.adjustments,
        },
      ),
    );
    return _review(body.data!['review'] as Map<String, dynamic>);
  }
}

String _date(DateTime value) => value.toIso8601String().substring(0, 10);
TrainingBlock _block(Map<String, dynamic> map) => TrainingBlock(
  id: map['id'] as String,
  name: map['title'] as String,
  startDate: DateTime.parse(map['start_date'] as String),
  endDate: DateTime.parse(map['end_date'] as String),
  targetSessionsPerWeek: map['weekly_target'] as int,
  status: TrainingBlockStatus.values.byName(map['status'] as String),
  note: map['primary_goal'] as String?,
  endedReason: map['ended_reason'] as String?,
  replacementBlockId: map['replacement_block_id'] as String?,
  sessions: ((map['sessions'] as List<dynamic>?) ?? const [])
      .map((item) => _scheduledSession(item as Map<String, dynamic>))
      .toList(),
);
ScheduledBlockSession _scheduledSession(Map<String, dynamic> map) =>
    ScheduledBlockSession(
      id: map['id'] as String,
      scheduledFor: DateTime.parse(map['scheduled_on'] as String),
      status: ScheduledBlockSessionStatus.values.byName(
        map['status'] as String,
      ),
      isDeload: map['is_deload'] as bool? ?? false,
      isRecoverySession: map['is_recovery_session'] as bool? ?? false,
      note: map['skip_reason'] as String?,
    );
WeeklyReview _review(Map<String, dynamic> map) => WeeklyReview(
  id: map['id'] as String,
  weekStart: DateTime.parse(map['period_start'] as String),
  weekEnd: DateTime.parse(map['period_end'] as String),
  reflection: map['what_worked'] as String,
  decision: map['decision'] as String,
  adjustments: map['what_did_not'] as String?,
);

Goal _goal(Map<String, dynamic> map) => Goal(
  id: map['id'] as String,
  title: map['metric_type'] as String,
  category: GoalCategory.values.byName(map['domain'] as String),
  baseline: (map['baseline_value'] as num).toDouble(),
  target: (map['target_value'] as num).toDouble(),
  unit: map['measurement_method'] as String,
  targetDate: DateTime.parse(map['target_date'] as String),
  status: GoalStatus.values.byName(map['status'] as String),
  exerciseId: map['exercise_id'] as String?,
  trackingMode: map['tracking_mode'] != null
      ? ExerciseTrackingMode.values.byName(map['tracking_mode'] as String)
      : null,
  exerciseName: map['exercise_name'] as String?,
  assessments: ((map['assessments'] as List<dynamic>?) ?? const [])
      .map((item) => _assessment(item as Map<String, dynamic>))
      .toList(),
);

BodyweightMeasurement _bodyweightMeasurement(Map<String, dynamic> map) =>
    BodyweightMeasurement(
      id: map['id'] as String,
      measuredAt: map['measuredAt'] as String,
      weightKg: (map['weightKg'] as num).toDouble(),
      notes: map['notes'] as String?,
      createdAt: map['createdAt'] != null
          ? DateTime.tryParse(map['createdAt'] as String)
          : null,
    );

ProgressionData _progressionData(Map<String, dynamic> map) => ProgressionData(
  lifetimeXp: map['lifetimeXp'] as int? ?? 0,
  currentLevel: map['currentLevel'] as int? ?? 1,
  currentLevelXp: map['currentLevelXp'] as int? ?? 0,
  nextLevelThreshold: map['nextLevelThreshold'] as int? ?? 100,
  xpToNextLevel: map['xpToNextLevel'] as int? ?? 100,
  levelProgressRatio: (map['levelProgressRatio'] as num?)?.toDouble() ?? 0.0,
  todayXpEarned: map['todayXpEarned'] as int? ?? 0,
  todayXpCap: map['todayXpCap'] as int? ?? 300,
  recentTransactions: ((map['recentTransactions'] as List<dynamic>?) ?? const [])
      .map((t) => ProgressionTransaction(
            id: t['id'] as String,
            sourceType: t['sourceType'] as String,
            xpAmount: t['xpAmount'] as int,
            reason: t['reason'] as String,
            eventDate: t['eventDate'] as String,
            createdAt: DateTime.parse(t['createdAt'] as String),
          ))
      .toList(),
  milestones: ((map['milestones'] as List<dynamic>?) ?? const [])
      .map((m) => MilestoneQuest(
            id: m['id'] as String,
            title: m['title'] as String,
            subtitle: m['subtitle'] as String,
            category: m['category'] as String,
            progress: (m['progress'] as num).toDouble(),
            currentValue: m['currentValue'] as num,
            targetValue: m['targetValue'] as num,
            unit: m['unit'] as String,
            actionRoute: m['actionRoute'] as String,
            actionLabel: m['actionLabel'] as String,
          ))
      .toList(),
  rewards: ((map['rewards'] as List<dynamic>?) ?? const [])
      .map((r) => RewardItem(
            id: r['id'] as String,
            name: r['name'] as String,
            description: r['description'] as String,
            requiredLevel: r['requiredLevel'] as int,
            emblemKey: r['emblemKey'] as String,
            isClaimed: r['isClaimed'] as bool? ?? false,
            canClaim: r['canClaim'] as bool? ?? false,
            claimedAt: r['claimedAt'] != null
                ? DateTime.tryParse(r['claimedAt'] as String)
                : null,
          ))
      .toList(),
);

StreakData _streakData(Map<String, dynamic> map) {
  final calMonth = map['calendarMonth'] as Map<String, dynamic>? ?? {};
  final rawDays = (calMonth['days'] as List<dynamic>?) ?? const [];
  final days = rawDays.map((d) {
    final dm = d as Map<String, dynamic>;
    final statusStr = dm['status'] as String? ?? 'rest';
    final type = switch (statusStr) {
      'qualified' => CalendarDayType.qualified,
      'completed' => CalendarDayType.completed,
      'future' => CalendarDayType.future,
      _ => CalendarDayType.rest,
    };
    return CalendarDayStatus(
      date: dm['date'] as String,
      type: type,
      workingSetCount: dm['workingSetCount'] as int? ?? 0,
      workoutCount: dm['workoutCount'] as int? ?? 0,
      totalDurationSeconds: dm['totalDurationSeconds'] as int? ?? 0,
    );
  }).toList();

  final rawWeek = (map['weekDays'] as List<dynamic>?) ?? const [];
  final weekDays = rawWeek.map((w) {
    final wm = w as Map<String, dynamic>;
    return StreakWeekDay(
      dayOfWeek: wm['dayOfWeek'] as String? ?? '',
      date: wm['date'] as String? ?? '',
      isQualified: wm['isQualified'] as bool? ?? false,
      isToday: wm['isToday'] as bool? ?? false,
      isFuture: wm['isFuture'] as bool? ?? false,
    );
  }).toList();

  return StreakData(
    currentStreak: map['currentStreak'] as int? ?? 0,
    bestStreak: map['bestStreak'] as int? ?? 0,
    lastQualifiedDate: map['lastQualifiedDate'] as String?,
    weekDays: weekDays,
    calendarMonth: CalendarMonthData(
      year: calMonth['year'] as int? ?? DateTime.now().year,
      month: calMonth['month'] as int? ?? DateTime.now().month,
      days: days,
    ),
  );
}

GoalAssessment _assessment(Map<String, dynamic> map) => GoalAssessment(
  id: map['id'] as String,
  assessedAt: DateTime.parse(map['assessed_on'] as String),
  value: (map['value'] as num).toDouble(),
  reason: map['decision_reason'] as String? ?? '',
  decision: map['decision'] as String?,
);

ExerciseRank _exerciseRank(Map<String, dynamic> map) {
  final tracking = map['trackingMode'] as String?;
  final metric = map['metric'] as String?;
  return ExerciseRank(
    exercise: Exercise(
      id: map['exerciseId'] as String,
      name: map['exerciseName'] as String,
      category: map['category'] as String,
      muscleGroup: map['muscleGroup'] as String?,
    ),
    trackingMode: tracking == null
        ? null
        : ExerciseTrackingMode.values.byName(tracking),
    metric: switch (metric) {
      'estimated_1rm_kg' => ExerciseRankMetric.estimatedOneRepMaxKg,
      'max_reps' => ExerciseRankMetric.maxReps,
      'max_duration_seconds' => ExerciseRankMetric.maxDurationSeconds,
      _ => null,
    },
    baselineValue: (map['baselineValue'] as num?)?.toDouble(),
    bestValue: (map['bestValue'] as num?)?.toDouble(),
    tier: switch (map['tier'] as String?) {
      'Bronze' => ExerciseRankTier.bronze,
      'Silver' => ExerciseRankTier.silver,
      'Gold' => ExerciseRankTier.gold,
      'Platinum' => ExerciseRankTier.platinum,
      'Transmuted' => ExerciseRankTier.transmuted,
      _ => null,
    },
    subdivision: map['subdivision'] as int?,
    progressPoints: map['progressPoints'] as int?,
    nextThreshold: (map['nextThreshold'] as num?)?.toDouble(),
    ruleVersion: map['ruleVersion'] as int?,
    calculatedAt: map['calculatedAt'] == null
        ? null
        : DateTime.parse(map['calculatedAt'] as String),
    evidence: ((map['evidence'] as List<dynamic>?) ?? const []).map((item) {
      final evidence = item as Map<String, dynamic>;
      return ExerciseRankEvidence(
        sessionId: evidence['sessionId'] as String,
        completedAt: DateTime.parse(evidence['completedAt'] as String),
        value: (evidence['value'] as num).toDouble(),
      );
    }).toList(),
  );
}

ExerciseRankTier? _rankTier(String? value) => switch (value) {
  'Bronze' => ExerciseRankTier.bronze,
  'Silver' => ExerciseRankTier.silver,
  'Gold' => ExerciseRankTier.gold,
  'Platinum' => ExerciseRankTier.platinum,
  'Transmuted' => ExerciseRankTier.transmuted,
  _ => null,
};

OverallRank _overallRank(Map<String, dynamic> map) => OverallRank(
  eligibleExerciseCount: map['eligibleExerciseCount'] as int,
  mappedGroupCount: map['mappedGroupCount'] as int,
  placementEligible: map['placementEligible'] as bool,
  score: (map['score'] as num?)?.toDouble(),
  tier: _rankTier(map['tier'] as String?),
  delta: (map['delta'] as num?)?.toDouble(),
  calculatedAt: map['calculatedAt'] == null
      ? null
      : DateTime.parse(map['calculatedAt'] as String),
  evidenceExerciseIds:
      ((map['evidenceExerciseIds'] as List<dynamic>?) ?? const [])
          .cast<String>(),
);

MuscleRank _muscleRank(Map<String, dynamic> map) => MuscleRank(
  groupId: map['groupId'] as String,
  label: map['label'] as String,
  regionId: map['regionId'] as String,
  bodySide: map['bodySide'] as String,
  eligibleExerciseCount: map['eligibleExerciseCount'] as int,
  score: (map['score'] as num?)?.toDouble(),
  tier: _rankTier(map['tier'] as String?),
  delta: (map['delta'] as num?)?.toDouble(),
  calculatedAt: map['calculatedAt'] == null
      ? null
      : DateTime.parse(map['calculatedAt'] as String),
  evidenceExerciseIds:
      ((map['evidenceExerciseIds'] as List<dynamic>?) ?? const [])
          .cast<String>(),
);

OverallRankHistoryPoint _overallHistory(Map<String, dynamic> map) =>
    OverallRankHistoryPoint(
      calculatedAt: DateTime.parse(map['calculatedAt'] as String),
      eligibleExerciseCount: map['eligibleExerciseCount'] as int,
      score: (map['score'] as num?)?.toDouble(),
      tier: _rankTier(map['tier'] as String?),
    );

RankCategorySummary _rankCategorySummary(Map<String, dynamic> map) =>
    RankCategorySummary(
      category: map['category'] as String,
      rankedCount: map['rankedCount'] as int,
      totalCount: map['totalCount'] as int,
      averageRatio: (map['averageRatio'] as num?)?.toDouble(),
      averageTier: _rankTier(map['averageTier'] as String?),
    );

RankTierCount _rankTierCount(Map<String, dynamic> map) => RankTierCount(
      tier: _rankTier(map['tier'] as String?) ?? ExerciseRankTier.bronze,
      count: map['count'] as int,
    );

WeeklyRankUpCount _weeklyRankUpCount(Map<String, dynamic> map) =>
    WeeklyRankUpCount(
      weekStart: map['weekStart'] as String,
      count: map['count'] as int,
    );

RankUpcomingTarget _rankUpcomingTarget(Map<String, dynamic> map) =>
    RankUpcomingTarget(
      exerciseId: map['exerciseId'] as String,
      exerciseName: map['exerciseName'] as String,
      category: map['category'] as String,
      muscleGroup: map['muscleGroup'] as String?,
      trackingMode: map['trackingMode'] == 'timed'
          ? ExerciseTrackingMode.timed
          : ExerciseTrackingMode.reps,
      metric: switch (map['metric'] as String?) {
        'max_duration_seconds' => ExerciseRankMetric.maxDurationSeconds,
        'max_reps' => ExerciseRankMetric.maxReps,
        _ => ExerciseRankMetric.estimatedOneRepMaxKg,
      },
      currentValue: (map['currentValue'] as num).toDouble(),
      baselineValue: (map['baselineValue'] as num).toDouble(),
      tier: _rankTier(map['tier'] as String?) ?? ExerciseRankTier.bronze,
      progressPoints: map['progressPoints'] as int,
      nextThreshold: (map['nextThreshold'] as num?)?.toDouble(),
    );

ExerciseRank _rankPreview(
  Exercise exercise,
  ExerciseTrackingMode mode,
  double value,
  double? baseline,
) {
  final actualBaseline = baseline ?? value;
  final ratio = value / actualBaseline;
  const levels = <(ExerciseRankTier, double, double?)>[
    (ExerciseRankTier.bronze, 1, 1.05),
    (ExerciseRankTier.silver, 1.05, 1.15),
    (ExerciseRankTier.gold, 1.15, 1.30),
    (ExerciseRankTier.platinum, 1.30, 1.50),
    (ExerciseRankTier.transmuted, 1.50, null),
  ];
  final level = levels.reversed.firstWhere((item) => ratio >= item.$2);
  final progress = level.$3 == null
      ? 100
      : (100 * (ratio - level.$2) / (level.$3! - level.$2)).floor().clamp(
          0,
          99,
        );
  return ExerciseRank(
    exercise: exercise,
    trackingMode: mode,
    metric: mode == ExerciseTrackingMode.timed
        ? ExerciseRankMetric.maxDurationSeconds
        : ExerciseRankMetric.estimatedOneRepMaxKg,
    baselineValue: baseline,
    bestValue: value,
    tier: baseline == null ? null : level.$1,
    progressPoints: baseline == null ? null : progress,
    nextThreshold: baseline == null || level.$3 == null
        ? null
        : baseline * level.$3!,
    ruleVersion: 1,
  );
}

ActiveFast _activeFast(Map<String, dynamic> map) => ActiveFast(
  id: map['id'] as String,
  startedAt: DateTime.parse(map['started_at'] as String),
  targetMinutes: map['target_minutes'] as int?,
  note: map['note'] as String?,
);
ActiveFast _activeFastResponse(Map<String, dynamic> map) => ActiveFast(
  id: map['id'] as String,
  startedAt: DateTime.parse(map['startedAt'] as String),
  targetMinutes: map['targetMinutes'] as int?,
  note: map['note'] as String?,
);
FastingLog _fastingLog(Map<String, dynamic> map) => FastingLog(
  id: map['id'] as String,
  startedAt: DateTime.parse(map['started_at'] as String),
  endedAt: DateTime.parse(map['ended_at'] as String),
  durationMinutes: map['duration_minutes'] as int,
  targetMinutes: map['target_minutes'] as int?,
  note: map['note'] as String?,
);
ProgressPhoto _progressPhoto(Map<String, dynamic> map) => ProgressPhoto(
  id: map['id'] as String,
  capturedAt: DateTime.parse(map['captured_at'] as String),
  mimeType: map['mime_type'] as String,
  note: map['note'] as String?,
  imageUrl: map['imageUrl'] as String?,
);
ProgressSession _progressSession(Map<String, dynamic> map) => ProgressSession(
  id: map['id'] as String,
  startedAt: DateTime.parse(map['started_at'] as String),
  endedAt: map['ended_at'] == null
      ? null
      : DateTime.parse(map['ended_at'] as String),
  status: SessionStatus.values.byName(map['status'] as String),
  planName: map['routine_name'] as String?,
  planDayName: map['day_name'] as String?,
);
double _number(Object? value) =>
    value is num ? value.toDouble() : double.parse('$value');
ServingUnit? _servingUnit(Object? value) {
  final raw = value as String?;
  if (raw == null) return null;
  for (final unit in ServingUnit.values) {
    if (servingUnitLabel(unit) == raw) return unit;
  }
  return null;
}

Food _food(Map<String, dynamic> map) => Food(
  id: map['id'] as String,
  name: map['name'] as String,
  barcodeUpc: map['barcode_upc'] as String?,
  caloriesKcal: _number(map['calories_kcal']),
  proteinG: _number(map['protein_g']),
  carbsG: _number(map['carbs_g']),
  fatG: _number(map['fat_g']),
  servingSizeValue: map['serving_size_g'] == null
      ? null
      : _number(map['serving_size_g']),
  servingSizeUnit: _servingUnit(map['serving_size_unit']),
  servingSizeText: map['serving_size_text'] as String?,
);
NutritionMeal _nutritionMeal(Map<String, dynamic> map) => NutritionMeal(
  id: map['id'] as String,
  foodId: map['food_id'] as String,
  foodName: map['name'] as String,
  mealType: MealType.values.byName(map['meal_type'] as String),
  grams: _number(map['quantity']),
  // The API stores instants in UTC; nutrition day grouping is local to the user.
  consumedAt: DateTime.parse(map['consumed_at'] as String).toLocal(),
  caloriesKcal: _number(map['calories_kcal']),
  proteinG: _number(map['protein_g']),
  carbsG: _number(map['carbs_g']),
  fatG: _number(map['fat_g']),
  servingSizeValue: map['serving_size_g'] == null
      ? null
      : _number(map['serving_size_g']),
  servingSizeUnit: _servingUnit(map['serving_size_unit']),
  servingSizeText: map['serving_size_text'] as String?,
  imageUrl: map['imageUrl'] as String?,
);
NutritionMeal _nutritionDiaryMeal(Map<String, dynamic> map) => NutritionMeal(
  id: map['id'] as String,
  foodId: map['foodId'] as String,
  foodName: map['foodName'] as String,
  mealType: MealType.values.byName(map['mealType'] as String),
  grams: _number(map['grams']),
  consumedAt: DateTime.parse(map['consumedAt'] as String).toLocal(),
  caloriesKcal: _number(map['caloriesKcal']),
  proteinG: _number(map['proteinG']),
  carbsG: _number(map['carbsG']),
  fatG: _number(map['fatG']),
  servingSizeValue: map['servingSizeValue'] == null
      ? null
      : _number(map['servingSizeValue']),
  servingSizeUnit: _servingUnit(map['servingSizeUnit']),
  servingSizeText: map['servingSizeText'] as String?,
  imageUrl: map['imageUrl'] as String?,
);
Food _barcodeFood(Map<String, dynamic> map) => Food(
  id: map['id'] as String? ?? 'draft',
  name: map['name'] as String,
  barcodeUpc: map['barcodeUpc'] as String?,
  caloriesKcal: _number(map['caloriesKcal']),
  proteinG: _number(map['proteinG']),
  carbsG: _number(map['carbsG']),
  fatG: _number(map['fatG']),
  servingSizeValue: map['servingSizeValue'] == null
      ? null
      : _number(map['servingSizeValue']),
  servingSizeUnit: _servingUnit(map['servingSizeUnit']),
  servingSizeText: map['servingSizeText'] as String?,
);
ArcanaData mapArcanaResponse(Map<String, dynamic> map) {
  final rawPins = map['pins'] is Map
      ? (map['pins'] as Map).cast<String, dynamic>()
      : const <String, dynamic>{};
  return ArcanaData(
    ruleVersion: (map['ruleVersion'] as num?)?.toInt() ?? 1,
    cards: ((map['cards'] as List<dynamic>?) ?? const [])
        .whereType<Map>()
        .map((item) => _arcanaCard(item.cast<String, dynamic>()))
        .toList(),
    pins: {
      for (final slot in ArcanaSlot.values) slot: rawPins[slot.name] as String?,
    },
  );
}

FriendsRecord _friends(Map<String, dynamic> map) => FriendsRecord(
  incoming: ((map['incoming'] as List<dynamic>?) ?? const [])
      .map((item) => _friendRequest(item as Map<String, dynamic>))
      .toList(),
  outgoing: ((map['outgoing'] as List<dynamic>?) ?? const [])
      .map((item) => _friendRequest(item as Map<String, dynamic>))
      .toList(),
  activity: ((map['activity'] as List<dynamic>?) ?? const [])
      .map((item) => _friendActivity(item as Map<String, dynamic>))
      .toList(),
);
SharedWorkoutSession _sharedWorkoutSession(Map<String, dynamic> map) {
  final owner = map['owner'] as Map<String, dynamic>;
  final session = map['session'] as Map<String, dynamic>;
  return SharedWorkoutSession(
    ownerId: owner['id'] as String,
    ownerUsername: owner['username'] as String,
    ownerName: owner['name'] as String?,
    sessionId: session['id'] as String,
    status: session['status'] as String,
    startedAt: DateTime.parse(session['startedAt'] as String),
    endedAt: session['endedAt'] == null
        ? null
        : DateTime.parse(session['endedAt'] as String),
    routineName: session['routineName'] as String?,
    dayName: session['dayName'] as String?,
    weightUnit: session['weightUnit'] == 'kg' ? WeightUnit.kg : WeightUnit.lb,
    sets: (map['sets'] as List<dynamic>)
        .map((item) => _sharedWorkoutSet(item as Map<String, dynamic>))
        .toList(),
    kudos: map['kudos'] is Map<String, dynamic>
        ? _sessionKudos(
            map['kudos'] as Map<String, dynamic>,
            fallbackSessionId: session['id'] as String,
          )
        : null,
  );
}

SharedWorkoutSet _sharedWorkoutSet(Map<String, dynamic> map) =>
    SharedWorkoutSet(
      id: map['id'] as String,
      exerciseName: map['exerciseName'] as String,
      order: map['order'] as int,
      reps: map['reps'] as int,
      weight: map['weight'] == null ? null : _number(map['weight']),
      isWarmup: map['isWarmup'] == true,
      durationSeconds: (map['durationSeconds'] as num?)?.toInt(),
    );

RoutineShare _routineShare(Map<String, dynamic> map) => RoutineShare(
  id: map['id'] as String,
  token: map['token'] as String,
  routineDayId: map['routineDayId'] as String,
  status: RoutineShareStatus.values.byName(map['status'] as String),
  createdAt: DateTime.parse(map['createdAt'] as String),
  expiresAt: DateTime.parse(map['expiresAt'] as String),
  snapshot: _routineShareSnapshot(map['snapshot'] as Map<String, dynamic>),
);

RoutineShareSnapshot _routineShareSnapshot(Map<String, dynamic> map) =>
    RoutineShareSnapshot(
      routineName: map['routineName'] as String,
      folderName: map['folderName'] as String,
      ownerName: map['ownerName'] as String?,
      ownerUsername: map['ownerUsername'] as String?,
      exercises: (map['exercises'] as List<dynamic>)
          .map((value) => _routineShareExercise(value as Map<String, dynamic>))
          .toList(),
    );

RoutineShareExercise _routineShareExercise(Map<String, dynamic> map) =>
    RoutineShareExercise(
      exerciseId: map['exerciseId'] as String,
      name: map['name'] as String,
      category: map['category'] as String,
      muscleGroup: map['muscleGroup'] as String?,
      targetSets: (map['targetSets'] as num).toInt(),
      targetReps: (map['targetReps'] as num).toInt(),
      trackingMode: ExerciseTrackingMode.values.byName(
        map['trackingMode'] as String,
      ),
      targetDurationSeconds: (map['targetDurationSeconds'] as num?)?.toInt(),
      targetWeightKg: map['targetWeightKg'] == null
          ? null
          : _number(map['targetWeightKg']),
    );
FriendRequest _friendRequest(Map<String, dynamic> map) => FriendRequest(
  id: map['id'] as String,
  status: map['status'] as String,
  userId: map['userId'] as String,
  username: map['username'] as String,
  name: map['name'] as String?,
);
FriendActivity _friendActivity(Map<String, dynamic> map) => FriendActivity(
  id: map['id'] as String,
  userId: map['userId'] as String,
  username: map['username'] as String,
  name: map['name'] as String?,
  startedAt: DateTime.parse(map['startedAt'] as String),
  status: map['status'] as String,
  routineName: map['routineName'] as String?,
  dayName: map['dayName'] as String?,
  setCount: map['setCount'] as int,
  kudos: map['kudos'] is Map<String, dynamic>
      ? _sessionKudos(
          map['kudos'] as Map<String, dynamic>,
          fallbackSessionId: map['id'] as String,
        )
      : null,
);

SessionKudosSummary _sessionKudos(
  Map<String, dynamic> map, {
  required String fallbackSessionId,
}) {
  final rawCounts = (map['counts'] as Map?) ?? const {};
  final counts = <KudosKind, int>{
    for (final kind in KudosKind.values)
      kind: (rawCounts[kind.name] as num?)?.toInt() ?? 0,
  };
  final rawViewer = (map['viewerKinds'] as List?) ?? const [];
  final viewerKinds = <KudosKind>[
    for (final item in rawViewer)
      for (final kind in KudosKind.values)
        if (kind.name == item.toString()) kind,
  ];
  return SessionKudosSummary(
    sessionId: map['sessionId'] as String? ?? fallbackSessionId,
    counts: counts,
    viewerKinds: viewerKinds,
    total: (map['total'] as num?)?.toInt() ??
        counts.values.fold<int>(0, (sum, value) => sum + value),
  );
}

FriendProfile _friendProfile(Map<String, dynamic> map) {
  final user = map['user'] as Map<String, dynamic>;
  final rawSummary = map['arcanaSummary'] as Map<String, dynamic>?;
  final rawThread = (map['arcanaThread'] as List<dynamic>?) ?? const [];
  final rawRecent = (map['recentActivity'] as List<dynamic>?) ?? const [];
  return FriendProfile(
    userId: user['id'] as String,
    username: user['username'] as String,
    name: user['name'] as String?,
    rankTier: map['rankTier'] as String?,
    monthlyXp: (map['monthlyXp'] as num?)?.toInt() ?? 0,
    monthlyQualifiedSessions:
        (map['monthlyQualifiedSessions'] as num?)?.toInt() ?? 0,
    arcanaThreadOptIn: map['arcanaThreadOptIn'] as bool? ?? true,
    arcanaSummary: rawSummary == null
        ? null
        : FriendArcanaSummary(
            revealedCount: (rawSummary['revealedCount'] as num?)?.toInt() ?? 0,
            masteredCount: (rawSummary['masteredCount'] as num?)?.toInt() ?? 0,
            totalCount: (rawSummary['totalCount'] as num?)?.toInt() ?? 15,
          ),
    arcanaThread: [
      for (final item in rawThread.whereType<Map<String, dynamic>>())
        FriendArcanaThreadCard(
          slot: ArcanaSlot.values.firstWhere(
            (slot) => slot.name == item['slot'],
            orElse: () => ArcanaSlot.present,
          ),
          cardId: item['cardId'] as String,
          number: item['number'] as String,
          name: item['name'] as String,
          stage: ArcanaStage.values.firstWhere(
            (stage) => stage.name == item['stage'],
            orElse: () => ArcanaStage.revealed,
          ),
        ),
    ],
    recentActivity: rawRecent
        .whereType<Map<String, dynamic>>()
        .map(_friendActivity)
        .toList(),
  );
}

LeaderboardEntry _leaderboardEntry(Map<String, dynamic> map) => LeaderboardEntry(
  rank: map['rank'] as int,
  userId: map['userId'] as String,
  username: map['username'] as String,
  name: map['name'] as String?,
  xp: (map['xp'] as num).toInt(),
  qualifiedSessions: (map['qualifiedSessions'] as num).toInt(),
  isCurrentUser: map['isCurrentUser'] as bool? ?? false,
);

LeagueStandingEntry _leagueStandingEntry(Map<String, dynamic> map) => LeagueStandingEntry(
  rank: map['rank'] as int,
  userId: map['userId'] as String,
  username: map['username'] as String,
  name: map['name'] as String?,
  tier: map['tier'] as String? ?? 'Initiate',
  xp: (map['xp'] as num).toInt(),
  qualifiedSessions: (map['qualifiedSessions'] as num).toInt(),
  isCurrentUser: map['isCurrentUser'] as bool? ?? false,
);
UserPreferences _preferences(Map<String, dynamic> map) => UserPreferences(
  weightUnit: map['weight_unit'] == 'kg' ? WeightUnit.kg : WeightUnit.lb,
  activePlanId: map['active_routine_id'] as String?,
  theme: _themeFromOverrides(map['theme_overrides']),
);
ThemePreference? _themeFromOverrides(Object? value) {
  if (value is! Map<String, dynamic> || value['mobileTheme'] == null) {
    return null;
  }
  return _themePreference(value['mobileTheme'] as Map<String, dynamic>);
}

ThemePreference _themePreference(Map<String, dynamic> map) => ThemePreference(
  palette: _palette(map['theme'] as String),
  brightness: (map['mode'] as String) == 'dark'
      ? PreferenceBrightness.dark
      : PreferenceBrightness.light,
);
ThemePalette _palette(String value) => switch (value) {
  'flame-alchemist' => ThemePalette.flameAlchemist,
  'hawkeye' => ThemePalette.hawkeye,
  'automail-mechanic' => ThemePalette.automailMechanic,
  'avarice' => ThemePalette.avarice,
  'scarred-man' => ThemePalette.scarredMan,
  'armor-bound-soul' => ThemePalette.armorBoundSoul,
  _ => ThemePalette.transmute,
};
Map<String, dynamic> _themePreferenceBody(ThemePreference preference) => {
  'theme': switch (preference.palette) {
    ThemePalette.flameAlchemist => 'flame-alchemist',
    ThemePalette.hawkeye => 'hawkeye',
    ThemePalette.automailMechanic => 'automail-mechanic',
    ThemePalette.avarice => 'avarice',
    ThemePalette.scarredMan => 'scarred-man',
    ThemePalette.armorBoundSoul => 'armor-bound-soul',
    ThemePalette.transmute => 'transmute',
  },
  'mode': preference.brightness == PreferenceBrightness.dark ? 'dark' : 'light',
};
ArcanaCard _arcanaCard(Map<String, dynamic> map) {
  final stage = _arcanaStageOrNull(map['stage']) ?? ArcanaStage.unrevealed;
  final stageEvidence = _arcanaEvidenceByStage(map['stageEvidence']);
  final rawEarnedAt = map['earnedAt'];
  final parsedEarnedAt = rawEarnedAt is String
      ? DateTime.tryParse(rawEarnedAt)
      : null;
  return ArcanaCard(
    id: map['id'] as String,
    number: map['number'] as String,
    name: map['name'] as String,
    focus: map['focus'] as String,
    source: map['source'] as String? ?? 'original-geometric',
    stage: stage,
    earnedAt: parsedEarnedAt ?? stageEvidence[stage]?.earnedAt,
    stageEvidence: stageEvidence,
    nextMilestone: map['nextMilestone'] is Map
        ? _arcanaMilestone(
            (map['nextMilestone'] as Map).cast<String, dynamic>(),
          )
        : null,
  );
}

ArcanaStage? _arcanaStageOrNull(Object? value) {
  if (value is! String) return null;
  for (final stage in ArcanaStage.values) {
    if (stage.name == value) return stage;
  }
  return null;
}

/// Normalizes Arcana `stageEvidence` payloads while preserving one canonical
/// model. Persisted `user_arcana_states` rows can arrive as:
/// - a canonical `{stageName: {summary, stats, earnedAt}}` map,
/// - a single- or multi-encoded JSON string,
/// - a legacy nested stage map inside one stage entry, or
/// - a character-spread map (`{"0": "{", "1": "\"", ..., "refined": {...}}`)
///   created when a JSON string was spread into a new stage object.
Map<ArcanaStage, ArcanaEvidence> _arcanaEvidenceByStage(Object? value) {
  final evidence = <ArcanaStage, ArcanaEvidence>{};
  _collectArcanaEvidence(value, evidence, depth: 0);
  return evidence;
}

void _collectArcanaEvidence(
  Object? value,
  Map<ArcanaStage, ArcanaEvidence> out, {
  required int depth,
}) {
  if (value == null || depth > 6) return;
  final raw = _tryArcanaJsonMap(value);
  if (raw == null) return;

  // Recover any JSON string that was character-spread into numeric keys
  // ("0": "{", "1": "\"", ...) before processing explicit stage keys so
  // newer stage records win on conflict.
  final spreadChars = <int, String>{};
  for (final entry in raw.entries) {
    final index = int.tryParse(entry.key);
    if (index != null &&
        index >= 0 &&
        entry.value is String &&
        (entry.value as String).length == 1) {
      spreadChars[index] = entry.value as String;
    }
  }
  if (spreadChars.length >= 2) {
    final orderedKeys = spreadChars.keys.toList()..sort();
    final reconstructed = orderedKeys.map((i) => spreadChars[i]!).join();
    _collectArcanaEvidence(reconstructed, out, depth: depth + 1);
  }

  for (final entry in raw.entries) {
    final stage = _arcanaStageOrNull(entry.key);
    if (stage == null) continue;
    final candidate = _tryArcanaJsonMap(entry.value);
    if (candidate == null) continue;

    final nestedStageEntries = candidate.entries
        .where((item) => _arcanaStageOrNull(item.key) != null)
        .toList();
    if (nestedStageEntries.isNotEmpty) {
      _collectArcanaEvidence(candidate, out, depth: depth + 1);
      // If the same map also carried direct evidence fields, keep them too.
      if (candidate.containsKey('summary') ||
          candidate.containsKey('stats') ||
          candidate.containsKey('earnedAt')) {
        out[stage] = _arcanaEvidence(candidate);
      }
      continue;
    }

    out[stage] = _arcanaEvidence(candidate);
  }
}

Map<String, dynamic>? _tryArcanaJsonMap(Object? value) {
  Object? current = value;
  for (var i = 0; i < 6; i += 1) {
    if (current is Map<String, dynamic>) return current;
    if (current is Map) return current.cast<String, dynamic>();
    if (current is String) {
      final trimmed = current.trim();
      if (trimmed.isEmpty) return null;
      try {
        current = jsonDecode(trimmed);
      } catch (_) {
        return null;
      }
      continue;
    }
    return null;
  }
  return null;
}

ArcanaEvidence _arcanaEvidence(Map<String, dynamic> map) => ArcanaEvidence(
  summary: map['summary'] as String?,
  stats: map['stats'] is Map
      ? (map['stats'] as Map).cast<String, Object?>()
      : const {},
  earnedAt: map['earnedAt'] is String
      ? DateTime.tryParse(map['earnedAt'] as String)
      : null,
);
ArcanaMilestone _arcanaMilestone(Map<String, dynamic> map) => ArcanaMilestone(
  stage: _arcanaStageOrNull(map['stage']) ?? ArcanaStage.revealed,
  description: map['description'] as String? ?? '',
  current: (map['current'] as num?)?.toInt() ?? 0,
  target: (map['target'] as num?)?.toInt() ?? 4,
);

WeightUnit _expoSessionWeightUnit(Map<String, dynamic> body) =>
    (body['session'] as Map<String, dynamic>)['weightUnit'] == 'kg'
    ? WeightUnit.kg
    : WeightUnit.lb;

LoggedSet _set(Map<String, dynamic> map, WeightUnit weightUnit) => LoggedSet(
  id: map['id'] as String,
  sessionExerciseId: map['exerciseId'] as String,
  setOrder: map['setOrder'] as int,
  weightKg: map['weight'] == null
      ? 0
      : toKg(_number(map['weight']), weightUnit),
  reps: map['reps'] as int,
  completedAt: DateTime.parse(map['createdAt'] as String),
  isWarmup: map['isWarmup'] == true,
  durationSeconds: (map['durationSeconds'] as num?)?.toInt(),
);
PersonalRecord _personalRecord(
  Map<String, dynamic> map,
  WeightUnit weightUnit,
) {
  final current = map['current'] as Map<String, dynamic>;
  final previous = map['previous'] as Map<String, dynamic>;
  return PersonalRecord(
    exerciseName: map['exerciseName'] as String,
    kind: map['kind'] == 'estimated_1rm'
        ? PersonalRecordKind.estimatedOneRepMax
        : PersonalRecordKind.reps,
    currentReps: current['reps'] as int,
    currentWeightKg: current['weight'] == null
        ? 0
        : toKg(_number(current['weight']), weightUnit),
    previousReps: previous['reps'] as int,
    previousWeightKg: previous['weight'] == null
        ? 0
        : toKg(_number(previous['weight']), weightUnit),
  );
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
