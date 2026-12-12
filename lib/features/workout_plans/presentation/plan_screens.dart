import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/domain/models.dart';
import '../../../core/domain/repositories.dart';
import '../../../core/providers.dart';
import '../../../shared/design_system/design_system.dart';
import '../../../shared/widgets/app_shell.dart';
import 'routine_dialogs.dart';

class PlanListScreen extends ConsumerWidget {
  const PlanListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plans = ref.watch(plansProvider);
    final active = ref.watch(activeSessionProvider);
    final compact = MediaQuery.sizeOf(context).width < 600;
    return AppShell(
      title: 'Routine folders',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Routine folders',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                ElevatedButton.icon(
                  onPressed: () => _newFolder(context, ref),
                  icon: const Icon(Icons.add),
                  label: const Text('New folder'),
                ),
                TextButton.icon(
                  onPressed: () => _newPlan(context, ref),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('Create or generate plan'),
                ),
              ],
            )
          else
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Text(
                  'Routine folders',
                  style: Theme.of(context).textTheme.displaySmall?.copyWith(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: () => _newPlan(context, ref),
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: const Text('Create or generate plan'),
                    ),
                    ElevatedButton.icon(
                      onPressed: () => _newFolder(context, ref),
                      icon: const Icon(Icons.add),
                      label: const Text('New folder'),
                    ),
                  ],
                ),
              ],
            ),
          const SizedBox(height: 12),
          active.when(
            skipLoadingOnRefresh: true,
            data: (session) => session == null
                ? const SizedBox()
                : TransmutePanel(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      leading: const Icon(Icons.play_circle_fill),
                      title: Text(
                        '${session.planName} · ${session.planDayName} is in progress',
                      ),
                      subtitle: const Text(
                        'One active workout is preserved for you.',
                      ),
                      trailing: ElevatedButton(
                        onPressed: () => context.go('/session'),
                        child: const Text('Resume'),
                      ),
                    ),
                  ),
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => const SizedBox(),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: plans.when(
              skipLoadingOnRefresh: true,
              data: (items) => _PlanList(items: items),
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => _Error(
                message: 'Unable to load workout plans.',
                onRetry: () => ref.invalidate(plansProvider),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _newFolder(BuildContext context, WidgetRef ref) async {
    final folder = await showRoutineNameDialog<WorkoutPlan>(
      context: context,
      title: 'New routine folder',
      label: 'Folder name',
      onSave: (name) => ref.read(planRepositoryProvider).createPlan(name),
    );
    if (folder == null) return;
    ref.invalidate(plansProvider);
    if (context.mounted) context.go('/plans/${folder.id}');
  }

  Future<void> _newPlan(BuildContext context, WidgetRef ref) async {
    final request = await showDialog<_PlanCreation>(
      context: context,
      builder: (_) => const _PlanCreationDialog(),
    );
    if (request == null) return;
    try {
      final plan = request.draft == null
          ? await ref
                .read(planRepositoryProvider)
                .createPlan(request.name!, description: request.description)
          : await ref
                .read(planRepositoryProvider)
                .importAiWorkoutPlan(request.draft!);
      ref.invalidate(plansProvider);
      if (context.mounted) context.go('/plans/${plan.id}');
    } on AppFailure catch (error) {
      if (context.mounted) _notice(context, error.message);
    }
  }
}

class _PlanCreation {
  const _PlanCreation.manual(this.name, this.description) : draft = null;
  const _PlanCreation.draft(this.draft) : name = null, description = null;
  final String? name;
  final String? description;
  final AiWorkoutPlanDraft? draft;
}

class _PlanCreationDialog extends ConsumerStatefulWidget {
  const _PlanCreationDialog();
  @override
  ConsumerState<_PlanCreationDialog> createState() =>
      _PlanCreationDialogState();
}

class _PlanCreationDialogState extends ConsumerState<_PlanCreationDialog> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _prompt = TextEditingController();
  bool _assistant = false;
  bool _generating = false;
  String? _error;
  AiWorkoutPlanDraft? _draft;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_assistant ? 'Plan assistant' : 'New workout plan'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: _assistant
            ? _assistantContent(context)
            : _manualContent(context),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      if (!_assistant)
        ElevatedButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.length < 2) {
              setState(
                () => _error = 'Enter a plan name with at least 2 characters.',
              );
              return;
            }
            Navigator.pop(
              context,
              _PlanCreation.manual(name, _description.text.trim()),
            );
          },
          child: const Text('Create'),
        )
      else if (_draft != null)
        ElevatedButton(
          onPressed: () => Navigator.pop(context, _PlanCreation.draft(_draft!)),
          child: const Text('Add this plan'),
        ),
    ],
  );

  Widget _manualContent(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      TextField(
        controller: _name,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Plan name'),
      ),
      TextField(
        controller: _description,
        decoration: const InputDecoration(labelText: 'Description (optional)'),
      ),
      const SizedBox(height: 16),
      const Text(
        'Describe your training goal, days, equipment, and limits. Review the generated plan before it is added.',
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() {
            _assistant = true;
            _error = null;
          }),
          icon: const Icon(Icons.auto_awesome_outlined),
          label: const Text('Plan with AI'),
        ),
      ),
      if (_error != null) _DialogError(message: _error!),
    ],
  );

  Widget _assistantContent(BuildContext context) {
    final unit = ref.watch(preferredWeightUnitProvider);
    if (_draft != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_draft!.name, style: Theme.of(context).textTheme.titleLarge),
          if (_draft!.description != null) Text(_draft!.description!),
          for (final day in _draft!.days) ...[
            const SizedBox(height: 12),
            Text(day.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            for (final exercise in day.exercises)
              Text(
                '${exercise.exerciseName} · ${exercise.targetSets} × ${exercise.targetReps ?? '—'}${exercise.targetWeightKg == null ? '' : ' at ${displayWeight(exercise.targetWeightKg!, unit)}'}',
              ),
          ],
          TextButton(
            onPressed: () => setState(() => _draft = null),
            child: const Text('Start over'),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _prompt,
          autofocus: true,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: 'What training do you want?',
            hintText:
                'Three days, dumbbells and a bench; build strength without aggravating my knee.',
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton(
          onPressed: _generating ? null : _generate,
          child: Semantics(
            liveRegion: _generating,
            label: _generating ? 'Building plan' : 'Generate plan',
            child: Stack(
              alignment: Alignment.center,
              children: [
                Opacity(
                  opacity: _generating ? 0 : 1,
                  child: const Text('Generate plan'),
                ),
                if (_generating)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
          ),
        ),
        TextButton(
          onPressed: _generating
              ? null
              : () => setState(() {
                  _assistant = false;
                  _error = null;
                }),
          child: const Text('Build manually'),
        ),
        if (_error != null) _DialogError(message: _error!),
      ],
    );
  }

  Future<void> _generate() async {
    setState(() {
      _generating = true;
      _error = null;
    });
    try {
      final draft = await ref
          .read(planRepositoryProvider)
          .generateAiWorkoutDraft(_prompt.text.trim());
      if (mounted) setState(() => _draft = draft);
    } on AppFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }
}

class _DialogError extends StatelessWidget {
  const _DialogError({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

class _PlanList extends StatelessWidget {
  const _PlanList({required this.items});
  final List<WorkoutPlan> items;
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty)
      return const Center(
        child: Text(
          'Create a folder, then add a routine to build your next session.',
        ),
      );
    return LayoutBuilder(
      builder: (context, box) {
        final count = box.maxWidth >= 900
            ? 3
            : box.maxWidth >= 560
            ? 2
            : 1;
        final compact = box.maxWidth < 560;
        final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: count,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: compact ? 142 : null,
          childAspectRatio: compact ? 1 : 1.5,
        );
        return GridView.builder(
          gridDelegate: gridDelegate,
          itemCount: items.length,
          itemBuilder: (_, index) {
            final plan = items[index];
            return TransmutePanel(
              padding: EdgeInsets.all(compact ? 12 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (compact) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            plan.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        IconButton.filledTonal(
                          tooltip: 'Open ${plan.name}',
                          onPressed: () => context.go('/plans/${plan.id}'),
                          icon: const Icon(Icons.arrow_forward),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      '${plan.days.length} routines · ${plan.exerciseCount} exercises',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ] else ...[
                    Text(
                      plan.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: Text(
                        plan.description ??
                            'A repeatable training prescription.',
                      ),
                    ),
                    Text(
                      '${plan.days.length} routines · ${plan.exerciseCount} exercises',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: ElevatedButton(
                        onPressed: () => context.go('/plans/${plan.id}'),
                        child: const Text('Open folder'),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class PlanDetailScreen extends ConsumerStatefulWidget {
  const PlanDetailScreen({super.key, required this.planId, this.initialDayId});
  final String planId;
  final String? initialDayId;
  @override
  ConsumerState<PlanDetailScreen> createState() => _PlanDetailScreenState();
}

class _PlanDetailScreenState extends ConsumerState<PlanDetailScreen> {
  String? _dayId;
  bool _settingActivePlan = false;
  @override
  void initState() {
    super.initState();
    _dayId = widget.initialDayId;
  }

  @override
  void didUpdateWidget(covariant PlanDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.planId != widget.planId ||
        oldWidget.initialDayId != widget.initialDayId) {
      _dayId = widget.initialDayId;
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = ref.watch(planProvider(widget.planId));
    final active = ref.watch(activeSessionProvider).value;
    final preferences = ref.watch(preferencesProvider);
    return AppShell(
      title: 'Routines',
      child: plan.when(
        skipLoadingOnRefresh: true,
        data: (value) {
          if (value.days.isNotEmpty &&
              !value.days.any((day) => day.id == _dayId))
            _dayId = value.days.first.id;
          final day = value.days
              .where((candidate) => candidate.id == _dayId)
              .cast<WorkoutPlanDay?>()
              .firstOrNull;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton.icon(
                onPressed: () => context.go('/plans'),
                icon: const Icon(Icons.arrow_back),
                label: const Text('All plans'),
              ),
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            value.name,
                            style: const TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Tooltip(
                          message: 'Rename workout plan',
                          child: TextButton.icon(
                            onPressed: () => _renamePlan(value),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Edit'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Workout plan options',
                    onSelected: (action) async {
                      if (action == 'delete') await _deletePlan(value);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                          leading: Icon(Icons.delete_outline),
                          title: Text('Delete workout plan'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (value.description != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(value.description!),
                ),
              const SizedBox(height: 8),
              if (preferences.asData?.value.activePlanId == value.id)
                const Chip(
                  avatar: Icon(Icons.check_circle_outline),
                  label: Text('Active workout plan'),
                )
              else
                OutlinedButton.icon(
                  onPressed: _settingActivePlan
                      ? null
                      : () => _setActivePlan(value.id),
                  icon: const Icon(Icons.playlist_add_check),
                  label: Text(
                    _settingActivePlan ? 'Saving…' : 'Set as active plan',
                  ),
                ),
              if (preferences.hasError &&
                  preferences.asData?.value.activePlanId != value.id)
                TextButton.icon(
                  onPressed: () => ref.invalidate(preferencesProvider),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry active plan status'),
                ),
              const SizedBox(height: 12),
              if (value.days.isEmpty)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('This routine folder is empty.'),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: () => _addDay(value),
                          icon: const Icon(Icons.add),
                          label: const Text('Add first routine'),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final item in value.days)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(item.name),
                            selected: item.id == _dayId,
                            onSelected: (_) => setState(() => _dayId = item.id),
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add),
                        label: const Text('Add routine'),
                        onPressed: () => _addDay(value),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (day != null)
                  Expanded(
                    child: _DayEditor(
                      plan: value,
                      day: day,
                      active: active,
                      refresh: _refresh,
                      start: () => _start(value, day),
                    ),
                  ),
              ],
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) =>
            _Error(message: 'This plan could not be found.', onRetry: _refresh),
      ),
    );
  }

  void _refresh() {
    ref.invalidate(plansProvider);
    ref.invalidate(planProvider(widget.planId));
  }

  Future<void> _setActivePlan(String planId) async {
    setState(() => _settingActivePlan = true);
    try {
      await ref.read(preferencesRepositoryProvider).setActivePlan(planId);
      ref.invalidate(preferencesProvider);
      ref.invalidate(dailyOverviewProvider);
      ref.invalidate(dailyRecommendationProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Active workout plan saved.')),
        );
      }
    } on AppFailure catch (error) {
      if (mounted) _notice(context, error.message);
    } finally {
      if (mounted) setState(() => _settingActivePlan = false);
    }
  }

  Future<void> _addDay(WorkoutPlan plan) async {
    final day = await showRoutineNameDialog<WorkoutPlanDay>(
      context: context,
      title: 'Add routine',
      label: 'Routine name',
      onSave: (name) => ref.read(planRepositoryProvider).addDay(plan.id, name),
    );
    if (day == null) return;
    _refresh();
    await ref.read(planProvider(plan.id).future);
    if (mounted) setState(() => _dayId = day.id);
  }

  Future<void> _renamePlan(WorkoutPlan plan) async {
    final saved = await showRoutineNameDialog<WorkoutPlan>(
      context: context,
      title: 'Rename routine folder',
      label: 'Folder name',
      initial: plan.name,
      onSave: (name) =>
          ref.read(planRepositoryProvider).renamePlan(plan.id, name),
    );
    if (saved != null) _refresh();
  }

  Future<void> _deletePlan(WorkoutPlan plan) async {
    final yes = await _confirm(
      context,
      'Delete this workout plan?',
      'Folders used by workout history cannot be deleted. Rename this folder to keep that history intact.',
    );
    if (!yes) return;
    try {
      await ref.read(planRepositoryProvider).deletePlan(plan.id);
      ref.invalidate(plansProvider);
      if (mounted) context.go('/plans');
    } on AppFailure catch (error) {
      if (mounted) _notice(context, error.message);
    }
  }

  Future<void> _start(WorkoutPlan plan, WorkoutPlanDay day) async {
    try {
      await ref.read(activeSessionProvider.notifier).start(plan.id, day.id);
      if (mounted) context.go('/session');
    } on AppFailure catch (error) {
      if (mounted) _notice(context, error.message);
    }
  }
}

class _DayEditor extends ConsumerWidget {
  const _DayEditor({
    required this.plan,
    required this.day,
    required this.active,
    required this.refresh,
    required this.start,
  });
  final WorkoutPlan plan;
  final WorkoutPlanDay day;
  final WorkoutSession? active;
  final VoidCallback refresh;
  final Future<void> Function() start;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ListView(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              day.name,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          IconButton(
            tooltip: 'Rename training day',
            onPressed: () => _renameDay(context, ref),
            icon: const Icon(Icons.edit_outlined),
          ),
          PopupMenuButton<String>(
            tooltip: 'Training day options',
            onSelected: (action) async {
              if (action == 'share') {
                context.go('/plans/${plan.id}/share/${day.id}');
                return;
              }
              if (action == 'delete') await _deleteDay(context, ref);
              if (action == 'up')
                await _moveDay(context, ref, ReorderDirection.up);
              if (action == 'down')
                await _moveDay(context, ref, ReorderDirection.down);
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'share',
                child: ListTile(
                  leading: Icon(Icons.ios_share_outlined),
                  title: Text('Share routine'),
                ),
              ),
              if (plan.days.first.id != day.id)
                const PopupMenuItem(
                  value: 'up',
                  child: Text('Move routine up'),
                ),
              if (plan.days.last.id != day.id)
                const PopupMenuItem(
                  value: 'down',
                  child: Text('Move routine down'),
                ),
              PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  leading: Icon(Icons.delete_outline),
                  title: Text('Delete training day'),
                ),
              ),
            ],
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (day.exercises.isEmpty)
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'No exercises yet. Add movements from the library to form this day.',
            ),
          ),
        ),
      ...day.exercises.map(
        (entry) => _PrescriptionCard(
          plan: plan,
          day: day,
          entry: entry,
          refresh: refresh,
          canMoveUp: day.exercises.first.id != entry.id,
          canMoveDown: day.exercises.last.id != entry.id,
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: OutlinedButton.icon(
          onPressed: () => _addExercise(context, ref),
          icon: const Icon(Icons.add),
          label: const Text('Add exercise from library'),
        ),
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerRight,
        child: ElevatedButton.icon(
          onPressed: active == null
              ? (day.exercises.isEmpty ? null : start)
              : () => context.go('/session'),
          icon: Icon(active == null ? Icons.play_arrow : Icons.fitness_center),
          label: Text(active == null ? 'Start ${day.name}' : 'Resume workout'),
        ),
      ),
    ],
  );
  Future<void> _renameDay(BuildContext context, WidgetRef ref) async {
    final saved = await showRoutineNameDialog<WorkoutPlanDay>(
      context: context,
      title: 'Rename routine',
      label: 'Routine name',
      initial: day.name,
      onSave: (name) =>
          ref.read(planRepositoryProvider).renameDay(plan.id, day.id, name),
    );
    if (saved != null) refresh();
  }

  Future<void> _moveDay(
    BuildContext context,
    WidgetRef ref,
    ReorderDirection direction,
  ) async {
    try {
      await ref
          .read(planRepositoryProvider)
          .reorderDay(plan.id, day.id, direction);
      refresh();
    } on AppFailure catch (error) {
      if (context.mounted) _notice(context, error.message);
    }
  }

  Future<void> _deleteDay(BuildContext context, WidgetRef ref) async {
    if (!await _confirm(
      context,
      'Delete ${day.name}?',
      'This removes its prescriptions from the plan.',
    ))
      return;
    try {
      await ref.read(planRepositoryProvider).deleteDay(plan.id, day.id);
      refresh();
    } on AppFailure catch (error) {
      if (context.mounted) _notice(context, error.message);
    }
  }

  Future<void> _addExercise(BuildContext context, WidgetRef ref) async {
    final selection = await showDialog<_ExerciseSelection>(
      context: context,
      builder: (_) => const _ExercisePicker(),
    );
    if (selection == null) return;
    try {
      if (selection.exercise != null) {
        await ref
            .read(planRepositoryProvider)
            .addExerciseToDay(plan.id, day.id, selection.exercise!.id);
      } else {
        await ref
            .read(planRepositoryProvider)
            .importCalistreeExerciseToDay(
              plan.id,
              day.id,
              selection.catalog!.slug,
            );
      }
      refresh();
    } on AppFailure catch (error) {
      if (context.mounted) _notice(context, error.message);
    }
  }
}

class _PrescriptionCard extends ConsumerWidget {
  const _PrescriptionCard({
    required this.plan,
    required this.day,
    required this.entry,
    required this.refresh,
    required this.canMoveUp,
    required this.canMoveDown,
  });
  final WorkoutPlan plan;
  final WorkoutPlanDay day;
  final PlanExercise entry;
  final VoidCallback refresh;
  final bool canMoveUp;
  final bool canMoveDown;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unit = ref.watch(preferredWeightUnitProvider);
    return TransmutePanel(
      padding: EdgeInsets.zero,
      child: ListTile(
        onTap: () =>
            _showExerciseDetail(context, ref, entry.exercise, onSaved: refresh),
        title: Text(entry.exercise.name),
        subtitle: Text(
          '${entry.exercise.muscleGroup ?? entry.exercise.category} · ${entry.targetSets} × ${entry.trackingMode == ExerciseTrackingMode.timed ? _formatPrescriptionDuration(entry.targetDurationSeconds) : '${entry.targetReps} reps'}${entry.trackingMode == ExerciseTrackingMode.reps && entry.targetWeightKg != null ? ' at ${displayWeight(entry.targetWeightKg!, unit)}' : ''}${entry.previousPerformance == null ? '' : '\nPrevious: ${displayWeight(entry.previousPerformance!.weightKg, unit)} × ${entry.previousPerformance!.reps}'}',
          style: TextStyle(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        trailing: PopupMenuButton<String>(
          tooltip: 'Options for ${entry.exercise.name}',
          onSelected: (action) async {
            if (action == 'edit') return _edit(context, ref, unit);
            if (action == 'up' || action == 'down') {
              try {
                await ref
                    .read(planRepositoryProvider)
                    .reorderExerciseInDay(
                      plan.id,
                      day.id,
                      entry.id,
                      action == 'up'
                          ? ReorderDirection.up
                          : ReorderDirection.down,
                    );
                refresh();
              } on AppFailure catch (error) {
                if (context.mounted) _notice(context, error.message);
              }
              return;
            }
            if (action == 'remove') {
              try {
                await ref
                    .read(planRepositoryProvider)
                    .removeExerciseFromDay(plan.id, day.id, entry.id);
                refresh();
              } on AppFailure catch (error) {
                if (context.mounted) _notice(context, error.message);
              }
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'edit', child: Text('Edit targets')),
            if (canMoveUp)
              const PopupMenuItem(value: 'up', child: Text('Move up')),
            if (canMoveDown)
              const PopupMenuItem(value: 'down', child: Text('Move down')),
            const PopupMenuItem(
              value: 'remove',
              child: Text('Remove exercise'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    WeightUnit unit,
  ) async {
    await _prescriptionDialog(
      context,
      entry,
      unit,
      onSave: (sets, reps, mode, durationSeconds, weight) async {
        await ref
            .read(planRepositoryProvider)
            .updatePrescription(
              plan.id,
              day.id,
              entry.id,
              targetSets: sets,
              targetReps: reps,
              trackingMode: mode,
              targetDurationSeconds: durationSeconds,
              targetWeightKg: weight == null ? null : toKg(weight, unit),
            );
        refresh();
      },
    );
  }
}

class _ExercisePicker extends ConsumerStatefulWidget {
  const _ExercisePicker();
  @override
  ConsumerState<_ExercisePicker> createState() => _ExercisePickerState();
}

class _ExerciseSelection {
  const _ExerciseSelection.exercise(this.exercise) : catalog = null;
  const _ExerciseSelection.catalog(this.catalog) : exercise = null;
  final Exercise? exercise;
  final CatalogExercise? catalog;
}

class _ExercisePickerState extends ConsumerState<_ExercisePicker> {
  final _query = TextEditingController();
  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = ref.watch(exerciseSearchProvider(_query.text));
    final catalog = _query.text.trim().length < 2
        ? const AsyncData<List<CatalogExercise>>([])
        : ref.watch(calistreeSearchProvider(_query.text));
    return AlertDialog(
      title: const Text('Exercise library'),
      content: SizedBox(
        width: 420,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _query,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Search exercises'),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: results.when(
                data: (items) => ListView(
                  children: [
                    if (items.isNotEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 8, bottom: 4),
                        child: Text(
                          'YOUR LIBRARY',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ),
                    ...items.map(
                      (item) => ListTile(
                        title: Text(item.name),
                        subtitle: Text(item.muscleGroup ?? item.category),
                        trailing: IconButton(
                          tooltip: 'Exercise details',
                          icon: const Icon(Icons.info_outline),
                          onPressed: () => _showExerciseDetail(
                            context,
                            ref,
                            item,
                            onSaved: () => ref.invalidate(
                              exerciseSearchProvider(_query.text),
                            ),
                          ),
                        ),
                        onTap: () => Navigator.pop(
                          context,
                          _ExerciseSelection.exercise(item),
                        ),
                      ),
                    ),
                    ...catalog.when(
                      data: (catalogItems) => [
                        if (catalogItems.isNotEmpty)
                          const Padding(
                            padding: EdgeInsets.only(top: 16, bottom: 4),
                            child: Text(
                              'EXERCISE CATALOG',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                        ...catalogItems.map(
                          (item) => ListTile(
                            leading: const Icon(Icons.travel_explore_outlined),
                            title: Text(item.name),
                            subtitle: const Text(
                              'Import from exercise catalog',
                            ),
                            trailing: const Icon(Icons.add_circle_outline),
                            onTap: () => Navigator.pop(
                              context,
                              _ExerciseSelection.catalog(item),
                            ),
                          ),
                        ),
                      ],
                      loading: () => const [
                        Padding(
                          padding: EdgeInsets.all(12),
                          child: LinearProgressIndicator(),
                        ),
                      ],
                      error: (_, __) => const [
                        Padding(
                          padding: EdgeInsets.all(8),
                          child: Text(
                            'Exercise catalog unavailable. You can still use your library.',
                          ),
                        ),
                      ],
                    ),
                    if (items.isEmpty && catalog.asData?.value.isEmpty == true)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No matching exercises yet.'),
                      ),
                  ],
                ),
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (_, _) =>
                    const Center(child: Text('Library unavailable.')),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

Future<void> _showExerciseDetail(
  BuildContext context,
  WidgetRef ref,
  Exercise exercise, {
  VoidCallback? onSaved,
}) async {
  final url = exercise.demoUrl;
  final action = await showDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(exercise.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(exercise.muscleGroup ?? 'Muscle group not specified'),
          const SizedBox(height: 6),
          Text('Category: ${exercise.category}'),
          const SizedBox(height: 16),
          Text(
            url == null
                ? 'No demonstration is available for this movement.'
                : 'Demonstration available${exercise.demoSourceName == null ? '' : ' from ${exercise.demoSourceName}'}.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, 'close'),
          child: const Text('Close'),
        ),
        TextButton.icon(
          onPressed: () => Navigator.pop(dialog, 'edit'),
          icon: const Icon(Icons.edit_outlined),
          label: Text(url == null ? 'Attach demo' : 'Replace demo'),
        ),
        if (url != null)
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(dialog, 'watch'),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Watch demonstration'),
          ),
      ],
    ),
  );
  if (action == 'edit') {
    final demo = await _demoDialog(context, exercise);
    if (demo == null || !context.mounted) return;
    try {
      await ref
          .read(planRepositoryProvider)
          .updateExerciseDemo(
            exercise.id,
            demoUrl: demo.url,
            sourceName: demo.sourceName,
          );
      onSaved?.call();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Exercise demonstration saved.')),
        );
      }
    } on AppFailure catch (error) {
      if (context.mounted) _notice(context, error.message);
    }
    return;
  }
  if (action != 'watch' || url == null || !context.mounted) return;
  final launched = await launchUrl(
    Uri.parse(url),
    mode: LaunchMode.externalApplication,
  );
  if (!launched && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('The exercise demonstration could not be opened.'),
      ),
    );
  }
}

Future<({String url, String? sourceName})?> _demoDialog(
  BuildContext context,
  Exercise exercise,
) async {
  final url = TextEditingController(text: exercise.demoUrl);
  final source = TextEditingController(text: exercise.demoSourceName);
  final form = GlobalKey<FormState>();
  final result = await showDialog<({String url, String? sourceName})>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(
        exercise.demoUrl == null
            ? 'Attach demonstration'
            : 'Replace demonstration',
      ),
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Public demo URL'),
              validator: (value) {
                final parsed = Uri.tryParse(value?.trim() ?? '');
                if (parsed == null ||
                    !(parsed.scheme == 'http' || parsed.scheme == 'https') ||
                    parsed.host.isEmpty) {
                  return 'Enter a public http(s) URL.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: source,
              maxLength: 160,
              decoration: const InputDecoration(
                labelText: 'Source name (optional)',
              ),
              validator: (value) =>
                  value != null &&
                      value.trim().isNotEmpty &&
                      value.trim().length < 2
                  ? 'Use at least 2 characters.'
                  : null,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            if (!(form.currentState?.validate() ?? false)) return;
            Navigator.pop(dialog, (
              url: url.text.trim(),
              sourceName: source.text.trim().isEmpty
                  ? null
                  : source.text.trim(),
            ));
          },
          child: const Text('Save demo'),
        ),
      ],
    ),
  );
  url.dispose();
  source.dispose();
  return result;
}

Future<bool> _confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    ) ??
    false;
void _notice(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(message)));
String _formatPrescriptionDuration(int? seconds) => seconds == null
    ? 'time'
    : seconds >= 3600 && seconds % 3600 == 0
    ? '${seconds ~/ 3600} hr'
    : seconds >= 60 && seconds % 60 == 0
    ? '${seconds ~/ 60} min'
    : '${seconds}s';

Future<void> _prescriptionDialog(
  BuildContext context,
  PlanExercise entry,
  WeightUnit unit, {
  required Future<void> Function(int, int, ExerciseTrackingMode, int?, double?)
  onSave,
}) async => showDialog(
  context: context,
  builder: (_) => _PrescriptionDialog(entry: entry, unit: unit, onSave: onSave),
);

class _PrescriptionDialog extends StatefulWidget {
  const _PrescriptionDialog({
    required this.entry,
    required this.unit,
    required this.onSave,
  });
  final PlanExercise entry;
  final WeightUnit unit;
  final Future<void> Function(int, int, ExerciseTrackingMode, int?, double?)
  onSave;

  @override
  State<_PrescriptionDialog> createState() => _PrescriptionDialogState();
}

class _PrescriptionDialogState extends State<_PrescriptionDialog> {
  late final _sets = TextEditingController(text: '${widget.entry.targetSets}');
  late final _reps = TextEditingController(text: '${widget.entry.targetReps}');
  late TimedDurationUnit _durationUnit = TimedDurationUnit.forSeconds(
    widget.entry.targetDurationSeconds,
  );
  late final _duration = TextEditingController(
    text: _durationValue(widget.entry.targetDurationSeconds ?? 30),
  );
  late final _weight = TextEditingController(
    text: widget.entry.targetWeightKg == null
        ? ''
        : (widget.unit == WeightUnit.lb
                  ? widget.entry.targetWeightKg! * 2.2046226218
                  : widget.entry.targetWeightKg!)
              .toStringAsFixed(1),
  );
  late ExerciseTrackingMode _mode = widget.entry.trackingMode;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _sets.dispose();
    _reps.dispose();
    _duration.dispose();
    _weight.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Edit ${widget.entry.exercise.name}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SegmentedButton<ExerciseTrackingMode>(
            segments: const [
              ButtonSegment(
                value: ExerciseTrackingMode.reps,
                label: Text('Sets × reps'),
              ),
              ButtonSegment(
                value: ExerciseTrackingMode.timed,
                label: Text('Timed'),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (selection) =>
                setState(() => _mode = selection.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _sets,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Sets'),
          ),
          if (_mode == ExerciseTrackingMode.reps) ...[
            TextField(
              controller: _reps,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Target reps'),
            ),
            TextField(
              controller: _weight,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Target weight (${widget.unit.name}, optional)',
              ),
            ),
          ] else
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _duration,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Target duration per set',
                      suffixText: _durationUnit.label,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButton<TimedDurationUnit>(
                  value: _durationUnit,
                  items: TimedDurationUnit.values
                      .map(
                        (unit) => DropdownMenuItem(
                          value: unit,
                          child: Text(unit.label),
                        ),
                      )
                      .toList(),
                  onChanged: (unit) {
                    if (unit == null || unit == _durationUnit) return;
                    final parsed = double.tryParse(_duration.text);
                    final seconds = parsed == null
                        ? null
                        : _durationUnit.toSeconds(parsed);
                    setState(() {
                      _durationUnit = unit;
                      if (seconds != null)
                        _duration.text = _durationValue(seconds);
                    });
                  },
                ),
              ],
            ),
          if (_error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ElevatedButton(
        onPressed: _saving ? null : _save,
        child: Text(_saving ? 'Saving…' : 'Save'),
      ),
    ],
  );

  Future<void> _save() async {
    final sets = int.tryParse(_sets.text);
    final reps = int.tryParse(_reps.text);
    final durationValue = double.tryParse(_duration.text);
    final duration = durationValue == null
        ? null
        : _durationUnit.toSeconds(durationValue);
    final weight = _weight.text.trim().isEmpty
        ? null
        : double.tryParse(_weight.text);
    if (_mode == ExerciseTrackingMode.reps &&
        _weight.text.trim().isNotEmpty &&
        weight == null) {
      setState(() => _error = 'Enter a valid target weight or leave it blank.');
      return;
    }
    if (sets == null || sets < 1 || sets > 20) {
      setState(() => _error = 'Sets must be between 1 and 20.');
      return;
    }
    if (_mode == ExerciseTrackingMode.reps &&
        (reps == null ||
            reps < 1 ||
            reps > 50 ||
            (weight != null && weight < 0))) {
      setState(() => _error = 'Enter 1–50 reps and a nonnegative weight.');
      return;
    }
    if (_mode == ExerciseTrackingMode.timed &&
        (duration == null || duration < 1 || duration > 86400)) {
      setState(
        () => _error = 'Duration must be between 1 second and 24 hours.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        sets,
        reps ?? widget.entry.targetReps,
        _mode,
        _mode == ExerciseTrackingMode.timed ? duration : null,
        weight,
      );
      if (mounted) Navigator.pop(context);
    } on AppFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted)
        setState(
          () => _error =
              'Could not save. Your targets are still here; try again.',
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _durationValue(int seconds) {
    final value = _durationUnit.fromSeconds(seconds);
    return _durationUnit.formatValue(value);
  }
}

class _Error extends StatelessWidget {
  const _Error({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Center(
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    ),
  );
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
