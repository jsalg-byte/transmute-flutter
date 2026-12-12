import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/domain/models.dart';
import '../../../core/providers.dart';
import '../../../shared/design_system/design_system.dart';
import '../../../shared/theme/transmute_palette.dart';
import '../../../shared/widgets/app_shell.dart';
import '../../arcana/presentation/arcana_tarot_frame.dart';
import 'kudos_bar.dart';

/// Partner Profile displaying a friend's rank tier, monthly consistency,
/// opt-in Pinned Arcana Thread (`Past` / `Present` / `Becoming`), and recent
/// shared workouts with one-tap Kudos.
class FriendProfileScreen extends ConsumerWidget {
  const FriendProfileScreen({super.key, required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(friendProfileProvider(userId));
    return AppShell(
      title: 'Partner profile',
      child: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => TransmuteStatePanel(
          kind: TransmuteStateKind.error,
          title: 'Partner profile unavailable',
          message:
              'This training partner profile could not be loaded right now.',
          action: TransmuteButton(
            label: 'Retry',
            onPressed: () => ref.invalidate(friendProfileProvider(userId)),
          ),
        ),
        data: (profile) => _ProfileBody(profile: profile),
      ),
    );
  }
}

class _ProfileBody extends StatelessWidget {
  const _ProfileBody({required this.profile});

  final FriendProfile profile;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    final displayName =
        profile.name?.isNotEmpty == true ? profile.name! : profile.username;
    final cardBySlot = <ArcanaSlot, FriendArcanaThreadCard>{
      for (final card in profile.arcanaThread) card.slot: card,
    };

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        // Identity & monthly record header
        TransmutePanel(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.surface,
                      border: Border.all(color: palette.divider),
                    ),
                    child: Text(
                      displayName[0].toUpperCase(),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayName,
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '@${profile.username}',
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: palette.muted),
                        ),
                      ],
                    ),
                  ),
                  if (profile.rankTier != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        border: Border.all(color: palette.gold),
                      ),
                      child: Text(
                        profile.rankTier!.toUpperCase(),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: palette.gold,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.9,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _StatBox(
                    label: 'MONTHLY XP',
                    value: '${profile.monthlyXp} XP',
                  ),
                  _StatBox(
                    label: 'QUALIFIED WORKOUTS',
                    value: '${profile.monthlyQualifiedSessions}',
                  ),
                  if (profile.arcanaSummary != null)
                    _StatBox(
                      label: 'ARCANA',
                      value:
                          '${profile.arcanaSummary!.revealedCount}/${profile.arcanaSummary!.totalCount} · ${profile.arcanaSummary!.masteredCount} mastered',
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // Pinned Arcana Thread showcase
        Text(
          'Arcana thread',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Text(
          'Past, Present, and Becoming cards pinned from this partner’s training record.',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: palette.muted),
        ),
        const SizedBox(height: 10),
        if (!profile.arcanaThreadOptIn)
          const TransmutePanel(
            padding: EdgeInsets.all(16),
            child: Text(
              'This partner keeps their Arcana thread private.',
            ),
          )
        else if (profile.arcanaThread.isEmpty)
          const TransmutePanel(
            padding: EdgeInsets.all(16),
            child: Text('No Arcana cards pinned yet.'),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 700 ? 3 : 1;
              final width =
                  (constraints.maxWidth - ((columns - 1) * 12)) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final slot in ArcanaSlot.values)
                    SizedBox(
                      width: width,
                      child: _PartnerThreadSlotCard(
                        slot: slot,
                        card: cardBySlot[slot],
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 24),

        // Recent shared workouts + Kudos
        Text(
          'Recent shared workouts',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 10),
        if (profile.recentActivity.isEmpty)
          const TransmutePanel(
            padding: EdgeInsets.all(16),
            child: Text('No recent shared workouts yet.'),
          )
        else
          for (final session in profile.recentActivity) ...[
            TransmutePanel(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    onTap: () => context.go('/friends/sessions/${session.id}'),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${session.routineName ?? 'Workout'} · ${session.dayName ?? 'Session'}',
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${session.setCount} sets · ${session.status} · ${_dateLabel(session.startedAt)}',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: palette.muted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right, color: palette.muted),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  SessionKudosBar(
                    sessionId: session.id,
                    initialKudos: session.kudos,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
      ],
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: palette.muted,
              letterSpacing: 0.9,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PartnerThreadSlotCard extends StatelessWidget {
  const _PartnerThreadSlotCard({required this.slot, required this.card});

  final ArcanaSlot slot;
  final FriendArcanaThreadCard? card;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    final stageColor = card == null
        ? palette.muted
        : arcanaStageColor(context, card!.stage);
    return TransmutePanel(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          if (card != null)
            ArcanaTarotFrame(
              cardId: card!.cardId,
              stage: card!.stage,
              imageHeight: 96,
              keyPrefix: 'partner_arcana_${slot.name}_',
            )
          else
            Container(
              width: 56,
              height: 96,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border.all(color: palette.divider),
              ),
              child: Icon(
                Icons.remove,
                size: 18,
                color: palette.muted,
              ),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  arcanaSlotLabel(slot).toUpperCase(),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: palette.muted,
                    letterSpacing: 1.0,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  card == null ? 'Unpinned' : '${card!.number} · ${card!.name}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: card == null ? palette.muted : null,
                  ),
                ),
                if (card != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      border: Border.all(
                        color: stageColor.withValues(alpha: 0.75),
                      ),
                    ),
                    child: Text(
                      arcanaStageLabel(card!.stage),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: stageColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _dateLabel(DateTime value) => '${value.month}/${value.day}/${value.year}';
