import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/domain/models.dart';
import '../../../core/domain/repositories.dart';
import '../../../core/providers.dart';
import '../../../shared/design_system/design_system.dart';
import '../../../shared/widgets/app_shell.dart';

class PlanningScreen extends ConsumerWidget {
  const PlanningScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppShell(
    title: 'Planning',
    child: ListView(
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Planning',
                style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
              ),
            ),
            ElevatedButton(
              onPressed: () => _block(context, ref),
              child: const Text('New block'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Set a bounded block, schedule its work, and use the review to decide the next adjustment.',
        ),
        const SizedBox(height: 16),
        const Text('Training blocks'),
        const SizedBox(height: 6),
        const _Blocks(),
        const SizedBox(height: 20),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Weekly reviews',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            OutlinedButton(
              onPressed: () => _review(context, ref),
              child: const Text('Record review'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const _Reviews(),
      ],
    ),
  );
}

class _Blocks extends ConsumerWidget {
  const _Blocks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(trainingBlocksProvider);
    return state.when(
      data: (items) => items.isEmpty
          ? const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('No training blocks yet.'),
              ),
            )
          : Column(
              children: items
                  .map((block) => _BlockCard(block: block, allBlocks: items))
                  .toList(),
            ),
      loading: () => const LinearProgressIndicator(),
      error: (_, __) => _Retry(
        label: 'Unable to load blocks.',
        onRetry: () => ref.invalidate(trainingBlocksProvider),
      ),
    );
  }
}

class _BlockCard extends ConsumerWidget {
  const _BlockCard({required this.block, required this.allBlocks});
  final TrainingBlock block;
  final List<TrainingBlock> allBlocks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final linkedBlock = block.replacementBlockId == null
        ? null
        : allBlocks
              .where((item) => item.id == block.replacementBlockId)
              .firstOrNull;
    return TransmutePanel(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                block.name,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            PopupMenuButton<TrainingBlockStatus>(
              tooltip: 'Change block status',
              onSelected: (status) => _setBlockStatus(context, ref, status),
              itemBuilder: (_) => TrainingBlockStatus.values
                  .map(
                    (status) => PopupMenuItem(
                      value: status,
                      child: Text(status.name),
                    ),
                  )
                  .toList(),
              child: Chip(label: Text(block.status.name)),
            ),
          ],
        ),
        Text(
          '${_date(block.startDate)} – ${_date(block.endDate)} · ${block.targetSessionsPerWeek} sessions/week',
          style: const TextStyle(
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        if (block.note?.isNotEmpty == true) ...[
          const SizedBox(height: 4),
          Text(block.note!),
        ],
        if (block.endedReason?.isNotEmpty == true) ...[
          const SizedBox(height: 4),
          Text(
            'Closed reason: ${block.endedReason}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (linkedBlock != null) ...[
          const SizedBox(height: 4),
          Text(
            'Linked replacement: ${linkedBlock.name}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const Divider(height: 22),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Scheduled work',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              TextButton.icon(
                onPressed: () => _schedule(context, ref, block),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Schedule'),
              ),
            ],
          ),
          if (block.sessions.isEmpty)
            const Text('No sessions scheduled in this block yet.')
          else
            ...block.sessions.map(
              (session) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_date(session.scheduledFor)),
                subtitle: Text(
                  [
                    session.status.name,
                    if (session.isDeload) 'deload',
                    if (session.isRecoverySession) 'recovery',
                    if (session.note?.isNotEmpty == true) session.note!,
                  ].join(' · '),
                ),
                trailing: PopupMenuButton<ScheduledBlockSessionStatus>(
                  tooltip: 'Update scheduled session',
                  onSelected: (status) =>
                      _setSessionStatus(context, ref, session, status),
                  itemBuilder: (_) => ScheduledBlockSessionStatus.values
                      .map(
                        (status) => PopupMenuItem(
                          value: status,
                          child: Text(status.name),
                        ),
                      )
                      .toList(),
                  child: const Icon(Icons.more_horiz),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _setBlockStatus(
    BuildContext context,
    WidgetRef ref,
    TrainingBlockStatus status,
  ) async {
    String? endedReason = block.endedReason;
    String? replacementBlockId = block.replacementBlockId;
    if (status == TrainingBlockStatus.archived) {
      final otherBlocks = allBlocks
          .where((item) => item.id != block.id)
          .toList();
      final archiveDetails = await _archiveBlockDialog(
        context,
        block,
        otherBlocks,
      );
      if (archiveDetails == null) return;
      endedReason = archiveDetails.endedReason;
      replacementBlockId = archiveDetails.replacementBlockId;
    }
    try {
      await ref.read(planningRepositoryProvider).updateBlock(
        block.id,
        status: status,
        endedReason: endedReason,
        replacementBlockId: replacementBlockId,
      );
      ref.invalidate(trainingBlocksProvider);
      ref.invalidate(arcanaProvider);
    } on AppFailure catch (error) {
      _failure(context, error);
    }
  }

  Future<void> _setSessionStatus(
    BuildContext context,
    WidgetRef ref,
    ScheduledBlockSession session,
    ScheduledBlockSessionStatus status,
  ) async {
    try {
      await ref
          .read(planningRepositoryProvider)
          .updateScheduledSession(session.id, status: status);
      ref.invalidate(trainingBlocksProvider);
      ref.invalidate(arcanaProvider);
    } on AppFailure catch (error) {
      _failure(context, error);
    }
  }
}

Future<({String endedReason, String? replacementBlockId})?> _archiveBlockDialog(
  BuildContext context,
  TrainingBlock block,
  List<TrainingBlock> otherBlocks,
) => showDialog<({String endedReason, String? replacementBlockId})>(
  context: context,
  builder: (_) =>
      _ArchiveBlockDialog(block: block, otherBlocks: otherBlocks),
);

class _ArchiveBlockDialog extends StatefulWidget {
  const _ArchiveBlockDialog({required this.block, required this.otherBlocks});
  final TrainingBlock block;
  final List<TrainingBlock> otherBlocks;

  @override
  State<_ArchiveBlockDialog> createState() => _ArchiveBlockDialogState();
}

class _ArchiveBlockDialogState extends State<_ArchiveBlockDialog> {
  late final TextEditingController _reasonController;
  String? _replacementId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reasonController = TextEditingController(
      text: widget.block.endedReason ?? '',
    );
    _replacementId =
        widget.otherBlocks.any(
          (item) => item.id == widget.block.replacementBlockId,
        )
        ? widget.block.replacementBlockId
        : null;
  }

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Archive training block'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Record why you are closing this block. You can also link a replacement block.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reasonController,
            maxLength: 240,
            minLines: 2,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Reason for closing',
              hintText: 'e.g. Shifting to a new strength phase',
            ),
          ),
          if (widget.otherBlocks.isNotEmpty) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              initialValue: _replacementId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Replacement block (optional)',
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('None'),
                ),
                ...widget.otherBlocks.map(
                  (item) => DropdownMenuItem<String?>(
                    value: item.id,
                    child: Text(
                      item.name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (value) => setState(() => _replacementId = value),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ElevatedButton(
        onPressed: () {
          final reason = _reasonController.text.trim();
          if (reason.isEmpty) {
            setState(
              () => _error = 'Enter a short reason for archiving this block.',
            );
            return;
          }
          Navigator.pop(context, (
            endedReason: reason,
            replacementBlockId: _replacementId,
          ));
        },
        child: const Text('Archive block'),
      ),
    ],
  );
}

class _Reviews extends ConsumerWidget {
  const _Reviews();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(weeklyReviewsProvider);
    return state.when(
      data: (items) => items.isEmpty
          ? const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('No weekly reviews recorded.'),
              ),
            )
          : Column(
              children: items
                  .map(
                    (review) => Card(
                      child: ListTile(
                        title: Text(
                          '${_date(review.weekStart)} – ${_date(review.weekEnd)}',
                        ),
                        subtitle: Text(
                          [
                            review.reflection,
                            if (review.adjustments?.isNotEmpty == true)
                              'Adjustment: ${review.adjustments}',
                          ].join('\n'),
                        ),
                        trailing: SizedBox(
                          width: 132,
                          child: Text(
                            review.decision,
                            textAlign: TextAlign.end,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
      loading: () => const LinearProgressIndicator(),
      error: (_, __) => _Retry(
        label: 'Unable to load reviews.',
        onRetry: () => ref.invalidate(weeklyReviewsProvider),
      ),
    );
  }
}

class _Retry extends StatelessWidget {
  const _Retry({required this.label, required this.onRetry});
  final String label;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    ),
  );
}

Future<void> _block(BuildContext context, WidgetRef ref) async {
  final existingBlocks =
      ref.read(trainingBlocksProvider).asData?.value ?? const <TrainingBlock>[];
  final result = await showDialog<TrainingBlock>(
    context: context,
    builder: (_) => _NewBlockDialog(existingBlocks: existingBlocks),
  );
  if (result == null) return;
  try {
    final created = await ref
        .read(planningRepositoryProvider)
        .createBlock(result);
    if (result.replacementBlockId != null) {
      await ref.read(planningRepositoryProvider).updateBlock(
        created.id,
        replacementBlockId: result.replacementBlockId,
      );
    }
    ref.invalidate(trainingBlocksProvider);
    ref.invalidate(arcanaProvider);
  } on AppFailure catch (error) {
    _failure(context, error);
  }
}

class _NewBlockDialog extends StatefulWidget {
  const _NewBlockDialog({required this.existingBlocks});
  final List<TrainingBlock> existingBlocks;

  @override
  State<_NewBlockDialog> createState() => _NewBlockDialogState();
}

class _NewBlockDialogState extends State<_NewBlockDialog> {
  final _name = TextEditingController();
  late final TextEditingController _start;
  late final TextEditingController _end;
  final _target = TextEditingController(text: '3');
  final _note = TextEditingController();
  String? _replacesBlockId;
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _start = TextEditingController(text: _apiDate(now));
    _end = TextEditingController(
      text: _apiDate(now.add(const Duration(days: 28))),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _start.dispose();
    _end.dispose();
    _target.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New training block'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Block name'),
          ),
          TextField(
            controller: _start,
            decoration: const InputDecoration(
              labelText: 'Start date (YYYY-MM-DD)',
            ),
          ),
          TextField(
            controller: _end,
            decoration: const InputDecoration(
              labelText: 'End date (YYYY-MM-DD)',
            ),
          ),
          TextField(
            controller: _target,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Sessions per week (1–7)',
            ),
          ),
          TextField(
            controller: _note,
            maxLength: 600,
            minLines: 2,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Primary goal (optional)',
            ),
          ),
          if (widget.existingBlocks.isNotEmpty) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String?>(
              initialValue: _replacesBlockId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Replaces prior block (optional)',
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('None'),
                ),
                ...widget.existingBlocks.map(
                  (item) => DropdownMenuItem<String?>(
                    value: item.id,
                    child: Text(
                      '${item.name} (${item.status.name})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
              onChanged: (value) => setState(() => _replacesBlockId = value),
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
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
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ElevatedButton(
        onPressed: () {
          final startDate = DateTime.tryParse(_start.text);
          final endDate = DateTime.tryParse(_end.text);
          final sessions = int.tryParse(_target.text);
          if (_name.text.trim().length < 2 ||
              startDate == null ||
              endDate == null ||
              endDate.isBefore(startDate) ||
              sessions == null ||
              sessions < 1 ||
              sessions > 7) {
            setState(
              () => _error =
                  'Enter a name, valid inclusive dates, and 1–7 sessions per week.',
            );
            return;
          }
          Navigator.pop(
            context,
            TrainingBlock(
              id: 'draft',
              name: _name.text.trim(),
              startDate: startDate,
              endDate: endDate,
              targetSessionsPerWeek: sessions,
              status: TrainingBlockStatus.active,
              note: _note.text.trim().isEmpty ? null : _note.text.trim(),
              replacementBlockId: _replacesBlockId,
            ),
          );
        },
        child: const Text('Create'),
      ),
    ],
  );
}

Future<void> _schedule(
  BuildContext context,
  WidgetRef ref,
  TrainingBlock block,
) async {
  final scheduled = TextEditingController(text: _apiDate(block.startDate));
  final note = TextEditingController();
  var status = ScheduledBlockSessionStatus.planned;
  var isDeload = false;
  var isRecovery = false;
  final result = await showDialog<ScheduledBlockSession>(
    context: context,
    builder: (dialog) {
      String? error;
      return StatefulBuilder(
        builder: (_, setState) => AlertDialog(
          title: Text('Schedule ${block.name}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: scheduled,
                  decoration: const InputDecoration(
                    labelText: 'Scheduled date (YYYY-MM-DD)',
                  ),
                ),
                DropdownButtonFormField(
                  initialValue: status,
                  items: ScheduledBlockSessionStatus.values
                      .map(
                        (item) => DropdownMenuItem(
                          value: item,
                          child: Text(item.name),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => setState(() => status = value!),
                  decoration: const InputDecoration(labelText: 'Status'),
                ),
                CheckboxListTile(
                  value: isDeload,
                  onChanged: (value) =>
                      setState(() => isDeload = value ?? false),
                  title: const Text('Deload session'),
                  contentPadding: EdgeInsets.zero,
                ),
                CheckboxListTile(
                  value: isRecovery,
                  onChanged: (value) =>
                      setState(() => isRecovery = value ?? false),
                  title: const Text('Recovery session'),
                  contentPadding: EdgeInsets.zero,
                ),
                TextField(
                  controller: note,
                  maxLength: 500,
                  minLines: 2,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                  ),
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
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
                final date = DateTime.tryParse(scheduled.text);
                if (date == null ||
                    date.isBefore(block.startDate) ||
                    date.isAfter(block.endDate)) {
                  setState(() => error = 'Use a date within this block.');
                  return;
                }
                Navigator.pop(
                  dialog,
                  ScheduledBlockSession(
                    id: 'draft',
                    scheduledFor: date,
                    status: status,
                    isDeload: isDeload,
                    isRecoverySession: isRecovery,
                    note: note.text.trim().isEmpty ? null : note.text.trim(),
                  ),
                );
              },
              child: const Text('Schedule'),
            ),
          ],
        ),
      );
    },
  );
  scheduled.dispose();
  note.dispose();
  if (result == null) return;
  try {
    await ref
        .read(planningRepositoryProvider)
        .scheduleSession(block.id, result);
    ref.invalidate(trainingBlocksProvider);
    ref.invalidate(arcanaProvider);
  } on AppFailure catch (error) {
    _failure(context, error);
  }
}

Future<void> _review(BuildContext context, WidgetRef ref) async {
  final start = TextEditingController(
    text: _apiDate(DateTime.now().subtract(const Duration(days: 6))),
  );
  final end = TextEditingController(text: _apiDate(DateTime.now()));
  final reflection = TextEditingController();
  final adjustments = TextEditingController();
  final decision = TextEditingController(
    text: 'Continue with the next planned action.',
  );
  final result = await showDialog<WeeklyReview>(
    context: context,
    builder: (dialog) {
      String? error;
      return StatefulBuilder(
        builder: (_, setState) => AlertDialog(
          title: const Text('Weekly review'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: start,
                  decoration: const InputDecoration(
                    labelText: 'Week start (YYYY-MM-DD)',
                  ),
                ),
                TextField(
                  controller: end,
                  decoration: const InputDecoration(
                    labelText: 'Week end (YYYY-MM-DD)',
                  ),
                ),
                TextField(
                  controller: reflection,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 1500,
                  decoration: const InputDecoration(labelText: 'What worked?'),
                ),
                TextField(
                  controller: adjustments,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 1500,
                  decoration: const InputDecoration(
                    labelText: 'What needs adjustment? (optional)',
                  ),
                ),
                TextField(
                  controller: decision,
                  minLines: 2,
                  maxLines: 3,
                  maxLength: 500,
                  decoration: const InputDecoration(labelText: 'Decision'),
                ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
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
                final startDate = DateTime.tryParse(start.text);
                final endDate = DateTime.tryParse(end.text);
                if (startDate == null ||
                    endDate == null ||
                    endDate.isBefore(startDate) ||
                    reflection.text.trim().length < 2 ||
                    decision.text.trim().isEmpty) {
                  setState(
                    () => error =
                        'Enter inclusive dates, a reflection, and a decision.',
                  );
                  return;
                }
                Navigator.pop(
                  dialog,
                  WeeklyReview(
                    id: 'draft',
                    weekStart: startDate,
                    weekEnd: endDate,
                    reflection: reflection.text.trim(),
                    adjustments: adjustments.text.trim().isEmpty
                        ? null
                        : adjustments.text.trim(),
                    decision: decision.text.trim(),
                  ),
                );
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    },
  );
  start.dispose();
  end.dispose();
  reflection.dispose();
  adjustments.dispose();
  decision.dispose();
  if (result == null) return;
  try {
    await ref.read(planningRepositoryProvider).createReview(result);
    ref.invalidate(weeklyReviewsProvider);
    ref.invalidate(arcanaProvider);
  } on AppFailure catch (error) {
    _failure(context, error);
  }
}

void _failure(BuildContext context, AppFailure error) {
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error.message)));
  }
}

String _date(DateTime date) => '${date.month}/${date.day}/${date.year}';
String _apiDate(DateTime date) => date.toIso8601String().substring(0, 10);
