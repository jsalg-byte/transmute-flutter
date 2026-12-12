import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/domain/models.dart';
import '../../../core/domain/repositories.dart';
import '../../../core/providers.dart';
import '../../../shared/design_system/design_system.dart';
import '../../../shared/theme/transmute_palette.dart';
import '../../../shared/widgets/app_shell.dart';
import 'arcana_pixelator.dart';
import 'arcana_share_card.dart';

class ArcanaScreen extends ConsumerStatefulWidget {
  const ArcanaScreen({super.key});

  @override
  ConsumerState<ArcanaScreen> createState() => _ArcanaScreenState();
}

class _ArcanaScreenState extends ConsumerState<ArcanaScreen> {
  ArcanaStage? _filter;
  bool _reconciling = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(arcanaProvider);
    return AppShell(
      title: 'Arcana',
      child: state.when(
        loading: _ArcanaLoading.new,
        error: (error, _) => _ArcanaFailure(
          message: _messageFor(error),
          onRetry: () => ref.read(arcanaProvider.notifier).refresh(),
        ),
        data: _content,
      ),
    );
  }

  Widget _content(ArcanaData data) {
    final revealed = data.cards
        .where((card) => card.stage != ArcanaStage.unrevealed)
        .length;
    final mastered = data.cards
        .where((card) => card.stage == ArcanaStage.mastered)
        .length;
    final countsByStage = <ArcanaStage, int>{
      for (final stage in ArcanaStage.values)
        stage: data.cards.where((c) => c.stage == stage).length,
    };
    final cards = _filter == null
        ? data.cards
        : data.cards.where((card) => card.stage == _filter).toList();

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _Header(
          reconciling: _reconciling,
          onReconcile: _reconciling ? null : () => _reconcile(data),
        ),
        const SizedBox(height: 14),
        _CollectionSummary(
          revealed: revealed,
          mastered: mastered,
          total: data.cards.length,
          ruleVersion: data.ruleVersion,
        ),
        const SizedBox(height: 22),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const Expanded(
              child: _SectionHeading(
                title: 'Current thread',
                supporting:
                    'Pin up to three revealed cards to keep their evidence anchored.',
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: () {
                final user = ref.read(authControllerProvider).user;
                final ownerLabel = user == null
                    ? null
                    : (user.displayName?.isNotEmpty == true
                          ? '${user.displayName} · @${user.username}'
                          : '@${user.username}');
                showArcanaThreadShareDialog(
                  context,
                  data: data,
                  ownerLabel: ownerLabel,
                );
              },
              icon: const Icon(Icons.ios_share_outlined, size: 17),
              label: const Text('Share thread'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _PinnedThread(
          data: data,
          onOpenCard: (card) => _detail(data, card),
          onPickForSlot: (slot) => _pickCardForSlot(data, slot),
        ),
        const SizedBox(height: 24),
        const _SectionHeading(
          title: 'Collection',
          supporting:
              'Artwork sharpens with each earned stage and clears completely at Mastered.',
        ),
        const SizedBox(height: 10),
        Semantics(
          label: 'Filter Arcana collection',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _FilterChip(
                label: 'All cards',
                count: data.cards.length,
                selected: _filter == null,
                onSelected: () => setState(() => _filter = null),
              ),
              for (final stage in ArcanaStage.values)
                _FilterChip(
                  label: _stageLabel(stage),
                  count: countsByStage[stage] ?? 0,
                  selected: _filter == stage,
                  dotColor: _stageColor(context, stage),
                  onSelected: () => setState(() => _filter = stage),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (cards.isEmpty)
          const _EmptyFilter()
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 1120
                  ? 3
                  : constraints.maxWidth >= 680
                  ? 2
                  : 1;
              final width =
                  (constraints.maxWidth - ((columns - 1) * 12)) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final card in cards)
                    SizedBox(
                      width: width,
                      child: _ArcanaCard(
                        card: card,
                        pinnedSlots: _pinnedSlotsFor(data, card.id),
                        onTap: () => _detail(data, card),
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 22),
        Text(
          'Tarot artwork: Oswald Wirth (1889), Bibliothèque nationale de France via Wikimedia Commons (Public Domain).',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: TransmutePalette.of(context).muted,
          ),
        ),
      ],
    );
  }

  List<ArcanaSlot> _pinnedSlotsFor(ArcanaData data, String cardId) => [
    for (final slot in ArcanaSlot.values)
      if (data.pins[slot] == cardId) slot,
  ];

  Future<void> _reconcile(ArcanaData before) async {
    try {
      setState(() => _reconciling = true);
      final after = await ref.read(arcanaProvider.notifier).reconcile();
      if (!mounted) return;
      final changed = after.cards.where((next) {
        final old = before.cards.where((item) => item.id == next.id);
        return old.isNotEmpty && old.first.stage != next.stage;
      }).length;
      _notice(
        changed == 0
            ? 'Arcana reconciled. No new stages earned.'
            : 'Arcana reconciled. $changed card${changed == 1 ? '' : 's'} advanced.',
      );
    } on AppFailure catch (error) {
      _failure(context, error);
    } catch (error) {
      if (mounted) _notice(_messageFor(error));
    } finally {
      if (mounted) setState(() => _reconciling = false);
    }
  }

  Future<void> _pinCard(ArcanaSlot slot, ArcanaCard card) async {
    try {
      await ref.read(arcanaProvider.notifier).pin(slot, card.id);
      if (!mounted) return;
      _notice('Pinned ${card.name} to ${_slotLabel(slot)}.');
    } on AppFailure catch (error) {
      if (mounted) _failure(context, error);
      rethrow;
    } catch (error) {
      if (mounted) _notice(_messageFor(error));
      rethrow;
    }
  }

  Future<void> _pickCardForSlot(ArcanaData data, ArcanaSlot slot) async {
    final revealedCards = data.cards
        .where((c) => c.stage != ArcanaStage.unrevealed)
        .toList();
    if (revealedCards.isEmpty) {
      _notice('Reveal a card first to pin it to ${_slotLabel(slot)}.');
      return;
    }
    final selected = await showDialog<ArcanaCard>(
      context: context,
      builder: (_) => _PinPickerDialog(
        slot: slot,
        cards: revealedCards,
        currentCardId: data.pins[slot],
      ),
    );
    if (selected == null || !mounted) return;
    try {
      await _pinCard(slot, selected);
    } catch (_) {
      // Handled by _pinCard snackbar.
    }
  }

  Future<void> _detail(ArcanaData data, ArcanaCard card) => showDialog<void>(
    context: context,
    builder: (dialogContext) => _ArcanaDetail(
      card: card,
      pinnedSlots: _pinnedSlotsFor(data, card.id),
      onPin: (slot) async {
        await _pinCard(slot, card);
        if (dialogContext.mounted) {
          Navigator.pop(dialogContext);
        }
      },
    ),
  );

  void _notice(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));
}

class _Header extends StatelessWidget {
  const _Header({required this.reconciling, required this.onReconcile});

  final bool reconciling;
  final VoidCallback? onReconcile;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Personal Arcana',
                style: Theme.of(context).textTheme.displaySmall,
              ),
              const SizedBox(height: 4),
              Text(
                'A private record of enduring training evidence.',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: palette.muted),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            onPressed: onReconcile,
            icon: reconciling
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync, size: 18),
            label: Text(reconciling ? 'Reconciling…' : 'Reconcile'),
          ),
        ),
      ],
    );
  }
}

class _CollectionSummary extends StatelessWidget {
  const _CollectionSummary({
    required this.revealed,
    required this.mastered,
    required this.total,
    required this.ruleVersion,
  });

  final int revealed;
  final int mastered;
  final int total;
  final int ruleVersion;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    final revealedRatio = total == 0 ? 0.0 : (revealed / total).clamp(0.0, 1.0);
    return TransmutePanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$revealed of $total revealed',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      border: Border.all(color: palette.divider),
                    ),
                    child: Text(
                      '$mastered mastered',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: mastered > 0 ? palette.ready : palette.muted,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                'Rule set v$ruleVersion',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Semantics(
            label: '$revealed of $total cards revealed',
            value: '$revealed of $total',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: revealedRatio,
                minHeight: 6,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            revealed == total
                ? 'Every card has a durable record.'
                : '${total - revealed} unrevealed card${total - revealed == 1 ? '' : 's'} remain ahead.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: palette.muted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.supporting});
  final String title;
  final String supporting;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 2),
      Text(
        supporting,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: TransmutePalette.of(context).muted,
        ),
      ),
    ],
  );
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onSelected,
    this.dotColor,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onSelected;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    return ChoiceChip(
      selected: selected,
      onSelected: (_) => onSelected(),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(label),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: TextStyle(
              color: palette.muted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PinnedThread extends StatelessWidget {
  const _PinnedThread({
    required this.data,
    required this.onOpenCard,
    required this.onPickForSlot,
  });

  final ArcanaData data;
  final ValueChanged<ArcanaCard> onOpenCard;
  final ValueChanged<ArcanaSlot> onPickForSlot;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 760 ? 3 : 1;
        final width = (constraints.maxWidth - ((columns - 1) * 12)) / columns;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: ArcanaSlot.values.map((slot) {
            final id = data.pins[slot];
            final match = data.cards.where((item) => item.id == id);
            final card = match.isEmpty ? null : match.first;
            return SizedBox(
              width: width,
              child: TransmutePanel(
                padding: EdgeInsets.zero,
                child: InkWell(
                  onTap: card == null
                      ? () => onPickForSlot(slot)
                      : () => onOpenCard(card),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 88),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          if (card != null)
                            _ArcanaTarotFrame(
                              cardId: card.id,
                              stage: card.stage,
                              imageHeight: 56,
                              compact: true,
                            )
                          else
                            Container(
                              width: 38,
                              height: 62,
                              decoration: BoxDecoration(
                                color: palette.surface,
                                border: Border.all(color: palette.divider),
                              ),
                              child: Icon(
                                Icons.add,
                                size: 18,
                                color: palette.muted,
                              ),
                            ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  _slotLabel(slot).toUpperCase(),
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: palette.muted,
                                        letterSpacing: 1.0,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  card == null
                                      ? 'Pin a revealed card'
                                      : '${card.number} · ${card.name}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: card == null
                                            ? palette.muted
                                            : null,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                                const SizedBox(height: 4),
                                if (card != null)
                                  _StageBadge(stage: card.stage)
                                else
                                  Text(
                                    'Empty slot',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(color: palette.muted),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            card == null
                                ? Icons.add_circle_outline
                                : Icons.chevron_right,
                            size: 20,
                            color: palette.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _PinPickerDialog extends StatelessWidget {
  const _PinPickerDialog({
    required this.slot,
    required this.cards,
    required this.currentCardId,
  });

  final ArcanaSlot slot;
  final List<ArcanaCard> cards;
  final String? currentCardId;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Pin to ${_slotLabel(slot)}'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final card in cards)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  leading: _ArcanaTarotFrame(
                    cardId: card.id,
                    stage: card.stage,
                    imageHeight: 48,
                    compact: true,
                  ),
                  title: Text('${card.number} · ${card.name}'),
                  subtitle: Text(_stageLabel(card.stage)),
                  trailing: currentCardId == card.id
                      ? const Icon(Icons.check)
                      : const Icon(Icons.push_pin_outlined),
                  onTap: () => Navigator.pop(context, card),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _ArcanaCard extends StatelessWidget {
  const _ArcanaCard({
    required this.card,
    required this.pinnedSlots,
    required this.onTap,
  });

  final ArcanaCard card;
  final List<ArcanaSlot> pinnedSlots;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final revealed = card.stage != ArcanaStage.unrevealed;
    final palette = TransmutePalette.of(context);
    final milestone = card.nextMilestone;

    return Semantics(
      button: true,
      label:
          '${card.number} ${revealed ? card.name : 'unrevealed'}, ${_stageLabel(card.stage)}',
      child: TransmutePanel(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ArcanaTarotFrame(
                  cardId: card.id,
                  stage: card.stage,
                  imageHeight: 132,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 144),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Text(
                                  card.number,
                                  style: Theme.of(context).textTheme.labelLarge
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: palette.muted,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(child: _StageBadge(stage: card.stage)),
                                if (pinnedSlots.isNotEmpty) ...[
                                  const Spacer(),
                                  Icon(
                                    Icons.push_pin,
                                    size: 14,
                                    color: palette.gold,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              revealed ? card.name : 'Unrevealed',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              revealed
                                  ? card.focus
                                  : milestone?.description ??
                                        'Continue the work to discover this card.',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: palette.muted),
                            ),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(height: 10),
                            _StageTrack(stage: card.stage),
                            const SizedBox(height: 8),
                            if (milestone != null) ...[
                              ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: _milestoneProgress(milestone),
                                  minHeight: 4,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${milestone.current} of ${milestone.target} · next: ${_stageLabel(milestone.stage)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: palette.muted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
                            ] else if (revealed) ...[
                              Text(
                                '${card.stageEvidence.length} confirmed evidence record${card.stageEvidence.length == 1 ? '' : 's'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: palette.ready,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Four-step stage progress track (Revealed → Refined → Illuminated → Mastered).
class _StageTrack extends StatelessWidget {
  const _StageTrack({required this.stage});
  final ArcanaStage stage;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    final activeColor = _stageColor(context, stage);
    return Row(
      children: [
        for (var step = 1; step <= 4; step += 1) ...[
          if (step > 1) const SizedBox(width: 4),
          Expanded(
            child: Container(
              height: 3,
              color: stage.index >= step
                  ? activeColor
                  : palette.divider.withValues(alpha: 0.7),
            ),
          ),
        ],
      ],
    );
  }
}

class _StageBadge extends StatelessWidget {
  const _StageBadge({required this.stage});
  final ArcanaStage stage;

  @override
  Widget build(BuildContext context) {
    final color = _stageColor(context, stage);
    final palette = TransmutePalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: color.withValues(alpha: 0.75)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              _stageLabel(stage),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
                height: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Snug architectural tarot frame whose inner aperture matches each Oswald
/// Wirth (1889) card's exact native pixel aspect ratio — zero letterboxing.
/// Pixelation is performed deterministically via `package:image` until
/// [ArcanaStage.mastered], where the untouched original scan is revealed.
class _ArcanaTarotFrame extends StatelessWidget {
  const _ArcanaTarotFrame({
    required this.cardId,
    required this.stage,
    required this.imageHeight,
    this.compact = false,
  });

  final String cardId;
  final ArcanaStage stage;

  /// Exact pixel height of the tarot picture inside the frame.
  final double imageHeight;
  final bool compact;

  static const _assetByCardId = <String, String>{
    'fool': 'assets/transmute/arcana/fool.jpg',
    'magician': 'assets/transmute/arcana/magician.jpg',
    'emperor': 'assets/transmute/arcana/emperor.jpg',
    'chariot': 'assets/transmute/arcana/chariot.jpg',
    'strength': 'assets/transmute/arcana/strength.jpg',
    'hermit': 'assets/transmute/arcana/hermit.jpg',
    'justice': 'assets/transmute/arcana/justice.jpg',
    'hanged-man': 'assets/transmute/arcana/hanged-man.jpg',
    'death': 'assets/transmute/arcana/death.jpg',
    'temperance': 'assets/transmute/arcana/temperance.jpg',
    'tower': 'assets/transmute/arcana/tower.jpg',
    'star': 'assets/transmute/arcana/star.jpg',
    'sun': 'assets/transmute/arcana/sun.jpg',
    'judgement': 'assets/transmute/arcana/judgement.jpg',
    'world': 'assets/transmute/arcana/world.jpg',
  };

  /// Measured native aspect ratios (width / height) of the bundled BnF scans
  /// so the inner frame hugs every picture cleanly on all four sides.
  static const _aspectRatioByCardId = <String, double>{
    'chariot': 500 / 860,
    'death': 500 / 836,
    'emperor': 500 / 847,
    'fool': 500 / 845,
    'hanged-man': 500 / 831,
    'hermit': 500 / 839,
    'judgement': 500 / 848,
    'justice': 500 / 842,
    'magician': 500 / 844,
    'star': 500 / 838,
    'strength': 500 / 836,
    'sun': 500 / 847,
    'temperance': 500 / 842,
    'tower': 500 / 851,
    'world': 500 / 831,
  };

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    final stageColor = _stageColor(context, stage);
    final isMastered = stage == ArcanaStage.mastered;
    final assetPath = _assetByCardId[cardId];
    final aspectRatio = _aspectRatioByCardId[cardId] ?? (500 / 842);
    final blockSize = ArcanaPixelator.blockSizeForStage(stage);
    final matPadding = compact ? 2.0 : 4.0;
    final imageKey = ValueKey(
      'arcana_art_${compact ? 'pin_' : ''}${cardId}_${stage.name}',
    );

    return Container(
      padding: EdgeInsets.all(matPadding),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(
          color: isMastered ? stageColor : palette.divider,
          width: isMastered ? 1.5 : 1,
        ),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: palette.raised,
          border: Border.all(
            color: isMastered
                ? stageColor.withValues(alpha: 0.65)
                : palette.divider.withValues(alpha: 0.85),
            width: 1,
          ),
        ),
        child: SizedBox(
          height: imageHeight,
          width: imageHeight * aspectRatio,
          child: ClipRect(
            child: assetPath == null
                ? Center(
                    child: Icon(
                      Icons.auto_awesome_outlined,
                      size: compact ? 16 : 28,
                      color: palette.muted,
                    ),
                  )
                : blockSize == null
                ? Image(
                    key: imageKey,
                    image: AssetImage(assetPath),
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.high,
                    errorBuilder: (_, _, _) => Center(
                      child: Icon(
                        Icons.auto_awesome_outlined,
                        size: compact ? 16 : 28,
                        color: palette.muted,
                      ),
                    ),
                  )
                : _PixelatedTarotImage(
                    imageKey: imageKey,
                    assetPath: assetPath,
                    blockSize: blockSize,
                    compact: compact,
                  ),
          ),
        ),
      ),
    );
  }
}

class _PixelatedTarotImage extends StatefulWidget {
  const _PixelatedTarotImage({
    required this.imageKey,
    required this.assetPath,
    required this.blockSize,
    required this.compact,
  });

  final Key imageKey;
  final String assetPath;
  final int blockSize;
  final bool compact;

  @override
  State<_PixelatedTarotImage> createState() => _PixelatedTarotImageState();
}

class _PixelatedTarotImageState extends State<_PixelatedTarotImage> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _bytes = ArcanaPixelator.peekCached(widget.assetPath, widget.blockSize);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_bytes == null && !_failed) {
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant _PixelatedTarotImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetPath != widget.assetPath ||
        oldWidget.blockSize != widget.blockSize) {
      _bytes = ArcanaPixelator.peekCached(widget.assetPath, widget.blockSize);
      _failed = false;
      if (_bytes == null) {
        _load();
      }
    }
  }

  Future<void> _load() async {
    final bundle = DefaultAssetBundle.of(context);
    final assetPath = widget.assetPath;
    final blockSize = widget.blockSize;
    final bytes = await ArcanaPixelator.loadPixelated(
      bundle,
      assetPath,
      blockSize: blockSize,
    );
    if (!mounted ||
        widget.assetPath != assetPath ||
        widget.blockSize != blockSize) {
      return;
    }
    setState(() {
      _bytes = bytes;
      _failed = bytes == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    final bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        key: widget.imageKey,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.none,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Center(
          child: Icon(
            Icons.auto_awesome_outlined,
            size: widget.compact ? 16 : 28,
            color: palette.muted,
          ),
        ),
      );
    }
    if (_failed) {
      return Center(
        child: Icon(
          Icons.auto_awesome_outlined,
          size: widget.compact ? 16 : 28,
          color: palette.muted,
        ),
      );
    }
    return ColoredBox(color: palette.raised);
  }
}

class _ArcanaDetail extends StatefulWidget {
  const _ArcanaDetail({
    required this.card,
    required this.pinnedSlots,
    required this.onPin,
  });

  final ArcanaCard card;
  final List<ArcanaSlot> pinnedSlots;
  final Future<void> Function(ArcanaSlot slot) onPin;

  @override
  State<_ArcanaDetail> createState() => _ArcanaDetailState();
}

class _ArcanaDetailState extends State<_ArcanaDetail> {
  ArcanaSlot? _pinningSlot;

  Future<void> _handlePin(ArcanaSlot slot) async {
    setState(() => _pinningSlot = slot);
    try {
      await widget.onPin(slot);
    } finally {
      if (mounted) setState(() => _pinningSlot = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final palette = TransmutePalette.of(context);
    final revealed = card.stage != ArcanaStage.unrevealed;
    final milestone = card.nextMilestone;
    final earnedStages = [
      for (final stage in ArcanaStage.values.reversed)
        if (card.stageEvidence.containsKey(stage)) stage,
    ];

    Widget artworkColumn({required double imageHeight}) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ArcanaTarotFrame(
          cardId: card.id,
          stage: card.stage,
          imageHeight: imageHeight,
        ),
        const SizedBox(height: 8),
        Text(
          card.stage == ArcanaStage.mastered
              ? 'Oswald Wirth (1889) · Mastered'
              : 'Stage ${card.stage.index} of 4 · Clears on Mastered',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: palette.muted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );

    Widget detailsColumn() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _StageBadge(stage: card.stage),
            if (revealed)
              Text(
                card.focus,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: palette.muted),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _StageTrack(stage: card.stage),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final stage in const [
              ArcanaStage.revealed,
              ArcanaStage.refined,
              ArcanaStage.illuminated,
              ArcanaStage.mastered,
            ])
              Text(
                _stageLabel(stage),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontSize: 10,
                  fontWeight: card.stage.index >= stage.index
                      ? FontWeight.w700
                      : FontWeight.w400,
                  color: card.stage.index >= stage.index
                      ? _stageColor(context, card.stage)
                      : palette.muted,
                ),
              ),
          ],
        ),
        if (milestone != null) ...[
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border.all(color: palette.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Next milestone',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${milestone.current} / ${milestone.target}',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  milestone.description,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: _milestoneProgress(milestone),
                    minHeight: 5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Toward ${_stageLabel(milestone.stage)}',
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: palette.muted),
                ),
              ],
            ),
          ),
        ] else if (revealed) ...[
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border.all(color: palette.ready.withValues(alpha: 0.7)),
            ),
            child: Text(
              'All stages earned. Full Oswald Wirth print unlocked.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: palette.ready),
            ),
          ),
        ],
        if (revealed) ...[
          const SizedBox(height: 16),
          Text(
            'Evidence',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (earnedStages.isEmpty)
            Text(
              'No evidence summary was returned.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: palette.muted),
            )
          else
            for (final stage in earnedStages) ...[
              _EvidenceRecordTile(
                stage: stage,
                evidence: card.stageEvidence[stage]!,
              ),
              const SizedBox(height: 8),
            ],
          const SizedBox(height: 12),
          Text(
            'Pin to thread',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final slot in ArcanaSlot.values)
                SizedBox(
                  height: 44,
                  child: widget.pinnedSlots.contains(slot)
                      ? FilledButton.icon(
                          style: FilledButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                DesignTokens.of(context).radius,
                              ),
                            ),
                          ),
                          onPressed: _pinningSlot != null
                              ? null
                              : () => _handlePin(slot),
                          icon: _pinningSlot == slot
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.push_pin, size: 16),
                          label: Text(_slotLabel(slot)),
                        )
                      : OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                DesignTokens.of(context).radius,
                              ),
                            ),
                          ),
                          onPressed: _pinningSlot != null
                              ? null
                              : () => _handlePin(slot),
                          icon: _pinningSlot == slot
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.push_pin_outlined, size: 16),
                          label: Text(_slotLabel(slot)),
                        ),
                ),
            ],
          ),
        ] else ...[
          const SizedBox(height: 14),
          Text(
            'This card remains hidden until its first milestone is confirmed in your training record.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: palette.muted),
          ),
        ],
      ],
    );

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      revealed
                          ? '${card.number} · ${card.name}'
                          : '${card.number} · Unrevealed Arcana',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _pinningSlot != null
                        ? null
                        : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const Divider(height: 20),
              Flexible(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 520;
                    return SingleChildScrollView(
                      child: wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 184,
                                  child: Center(
                                    child: artworkColumn(imageHeight: 256),
                                  ),
                                ),
                                const SizedBox(width: 20),
                                Expanded(child: detailsColumn()),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Center(child: artworkColumn(imageHeight: 224)),
                                const SizedBox(height: 16),
                                detailsColumn(),
                              ],
                            ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _pinningSlot != null
                      ? null
                      : () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EvidenceRecordTile extends StatelessWidget {
  const _EvidenceRecordTile({required this.stage, required this.evidence});

  final ArcanaStage stage;
  final ArcanaEvidence evidence;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _StageBadge(stage: stage),
              if (evidence.earnedAt != null) ...[
                const Spacer(),
                Text(
                  _dateLabel(evidence.earnedAt!),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            evidence.summary ?? 'Stage confirmed.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (evidence.stats.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final entry in evidence.stats.entries)
                  Text(
                    '${_humanize(entry.key)}: ${entry.value}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: palette.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ArcanaLoading extends StatelessWidget {
  const _ArcanaLoading();

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      Text('Personal Arcana', style: Theme.of(context).textTheme.displaySmall),
      const SizedBox(height: 16),
      const _Skeleton(height: 92),
      const SizedBox(height: 24),
      const _Skeleton(height: 20, width: 150),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (_, constraints) {
          final columns = constraints.maxWidth >= 680 ? 2 : 1;
          final width =
              (constraints.maxWidth - ((columns - 1) * 12)) / columns;
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: List.generate(
              4,
              (_) => SizedBox(width: width, child: const _Skeleton(height: 160)),
            ),
          );
        },
      ),
    ],
  );
}

class _Skeleton extends StatelessWidget {
  const _Skeleton({required this.height, this.width});
  final double height;
  final double? width;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading Arcana',
    child: Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: TransmutePalette.of(context).divider.withValues(alpha: .45),
        border: Border.all(color: TransmutePalette.of(context).divider),
      ),
    ),
  );
}

class _ArcanaFailure extends StatelessWidget {
  const _ArcanaFailure({required this.message, required this.onRetry});
  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Arcana is unavailable',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(message),
              const SizedBox(height: 16),
              ElevatedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ),
    ),
  );
}

class _EmptyFilter extends StatelessWidget {
  const _EmptyFilter();

  @override
  Widget build(BuildContext context) => const Card(
    child: Padding(
      padding: EdgeInsets.all(20),
      child: Text(
        'No cards have reached this stage yet. Reconcile when new record evidence is available.',
      ),
    ),
  );
}

String _stageLabel(ArcanaStage stage) => switch (stage) {
  ArcanaStage.unrevealed => 'Unrevealed',
  ArcanaStage.revealed => 'Revealed',
  ArcanaStage.refined => 'Refined',
  ArcanaStage.illuminated => 'Illuminated',
  ArcanaStage.mastered => 'Mastered',
};

String _slotLabel(ArcanaSlot slot) => switch (slot) {
  ArcanaSlot.past => 'Past',
  ArcanaSlot.present => 'Present',
  ArcanaSlot.becoming => 'Becoming',
};

Color _stageColor(BuildContext context, ArcanaStage stage) {
  final palette = TransmutePalette.of(context);
  return switch (stage) {
    ArcanaStage.unrevealed => palette.muted,
    ArcanaStage.revealed => palette.oxide,
    ArcanaStage.refined => palette.recovering,
    ArcanaStage.illuminated => palette.gold,
    ArcanaStage.mastered => palette.ready,
  };
}

String _humanize(String value) {
  final spaced = value
      .replaceAll('_', ' ')
      .replaceAllMapped(
        RegExp(r'([a-z])([A-Z])'),
        (match) => '${match.group(1)} ${match.group(2)!.toLowerCase()}',
      )
      .trim();
  if (spaced.isEmpty) return spaced;
  return '${spaced[0].toUpperCase()}${spaced.substring(1)}';
}

String _dateLabel(DateTime value) => '${value.month}/${value.day}/${value.year}';

double _milestoneProgress(ArcanaMilestone milestone) {
  if (milestone.target <= 0) return 0;
  return (milestone.current / milestone.target).clamp(0.0, 1.0).toDouble();
}

String _messageFor(Object error) {
  if (error is AppFailure) return error.message;
  if (kDebugMode) {
    return 'Debug detail: ${error.runtimeType}: $error';
  }
  return 'Your collection could not be loaded. Try again.';
}

void _failure(BuildContext context, AppFailure error) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(error.message)));
}
