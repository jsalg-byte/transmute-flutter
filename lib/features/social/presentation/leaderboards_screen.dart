import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../shared/design_system/design_system.dart';
import '../../../shared/theme/transmute_palette.dart';
import '../../../shared/widgets/app_shell.dart';

enum _LeaderboardScope { friends, league }

class LeaderboardsScreen extends ConsumerStatefulWidget {
  const LeaderboardsScreen({super.key});

  @override
  ConsumerState<LeaderboardsScreen> createState() => _LeaderboardsScreenState();
}

class _LeaderboardsScreenState extends ConsumerState<LeaderboardsScreen> {
  late DateTime _selectedMonth;
  _LeaderboardScope _scope = _LeaderboardScope.friends;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    _selectedMonth = DateTime.utc(now.year, now.month, 1);
  }

  String get _periodKey =>
      '${_selectedMonth.year}-${_selectedMonth.month.toString().padLeft(2, '0')}';

  bool get _isCurrentMonth {
    final now = DateTime.now().toUtc();
    return _selectedMonth.year == now.year && _selectedMonth.month == now.month;
  }

  void _shiftMonth(int delta) {
    final next = DateTime.utc(
      _selectedMonth.year,
      _selectedMonth.month + delta,
      1,
    );
    final now = DateTime.now().toUtc();
    final currentMonth = DateTime.utc(now.year, now.month, 1);
    if (next.isAfter(currentMonth)) return;
    setState(() => _selectedMonth = next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = TransmutePalette.of(context);
    final period = _isCurrentMonth ? null : _periodKey;

    return AppShell(
      title: 'Leaderboard',
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          Text('Monthly Leaderboard', style: theme.textTheme.displaySmall),
          const SizedBox(height: 6),
          Text(
            _scope == _LeaderboardScope.friends
                ? 'Verified XP earned from confirmed workouts among accepted friends during the selected month.'
                : 'Verified strength-tier league standings among opted-in lifters who completed placement.',
            style: theme.textTheme.bodySmall?.copyWith(color: palette.muted),
          ),
          const SizedBox(height: 14),

          // Scope toggle (Friends vs League) + Month switcher
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              SegmentedButton<_LeaderboardScope>(
                segments: const [
                  ButtonSegment(
                    value: _LeaderboardScope.friends,
                    label: Text('Friends'),
                    icon: Icon(Icons.people_outline, size: 18),
                  ),
                  ButtonSegment(
                    value: _LeaderboardScope.league,
                    label: Text('League'),
                    icon: Icon(Icons.shield_outlined, size: 18),
                  ),
                ],
                selected: {_scope},
                onSelectionChanged: (selection) =>
                    setState(() => _scope = selection.first),
              ),
              Container(
                decoration: BoxDecoration(
                  color: palette.raised,
                  border: Border.all(color: palette.divider),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Previous month',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: () => _shiftMonth(-1),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        _formatMonth(_selectedMonth),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Next month',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: _isCurrentMonth ? null : () => _shiftMonth(1),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          if (_scope == _LeaderboardScope.friends)
            _FriendsLeaderboardBody(period: period)
          else
            _LeagueStandingsBody(period: period),
        ],
      ),
    );
  }
}

class _FriendsLeaderboardBody extends ConsumerWidget {
  const _FriendsLeaderboardBody({required this.period});

  final String? period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final leaderboardAsync = ref.watch(friendsLeaderboardProvider(period));
    final theme = Theme.of(context);

    return leaderboardAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (err, _) => TransmuteStatePanel(
        kind: TransmuteStateKind.error,
        title: 'Leaderboard unavailable',
        message: 'Could not load monthly standings: $err',
        action: TransmuteButton(
          label: 'Retry',
          onPressed: () => ref.invalidate(friendsLeaderboardProvider(period)),
        ),
      ),
      data: (data) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MetaBanner(
            period: data.period,
            participantCount: data.entries.length,
            tieRule: data.tieRule,
          ),
          const SizedBox(height: 16),
          if (data.entries.isEmpty)
            const TransmuteStatePanel(
              kind: TransmuteStateKind.empty,
              title: 'No friend activity this month',
              message:
                  'Complete confirmed workouts with your friends to populate the monthly standings.',
            )
          else
            for (final entry in data.entries)
              _StandingRow(
                rank: entry.rank,
                name: entry.name ?? entry.username,
                username: entry.username,
                subtitle:
                    '@${entry.username} · ${entry.qualifiedSessions} ${entry.qualifiedSessions == 1 ? 'workout' : 'workouts'}',
                xp: entry.xp,
                isCurrentUser: entry.isCurrentUser,
                onTap: entry.isCurrentUser
                    ? null
                    : () => context.go('/friends/profile/${entry.userId}'),
                theme: theme,
              ),
        ],
      ),
    );
  }
}

class _LeagueStandingsBody extends ConsumerWidget {
  const _LeagueStandingsBody({required this.period});

  final String? period;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final leagueAsync = ref.watch(leagueStandingsProvider(period));
    final theme = Theme.of(context);

    return leagueAsync.when(
      loading: () => const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(),
        ),
      ),
      error: (err, _) => TransmuteStatePanel(
        kind: TransmuteStateKind.error,
        title: 'League standings unavailable',
        message: 'Could not load league standings: $err',
        action: TransmuteButton(
          label: 'Retry',
          onPressed: () => ref.invalidate(leagueStandingsProvider(period)),
        ),
      ),
      data: (data) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _MetaBanner(
            period: data.period,
            participantCount: data.entries.length,
            tieRule: data.tieRule,
          ),
          const SizedBox(height: 12),
          if (!data.isOptedIn)
            TransmuteStatePanel(
              kind: TransmuteStateKind.empty,
              title: data.isEligible
                  ? 'You are eligible for Leagues'
                  : 'Complete placement to join Leagues',
              message: data.isEligible
                  ? 'Enable Competitive Leagues in Friends privacy settings or Rank Leagues to appear in monthly tier standings.'
                  : '${data.eligibleExerciseCount} of 10 ranked exercises completed across 5 muscle groups.',
              action: TransmuteButton(
                label: 'Open Rank Leagues',
                onPressed: () => context.go('/ranks/leagues'),
              ),
            )
          else if (data.entries.isEmpty)
            const TransmuteStatePanel(
              kind: TransmuteStateKind.empty,
              title: 'No league entries for this month',
              message:
                  'Complete qualified workouts to record verified XP in this month’s cohort.',
            )
          else
            for (final entry in data.entries)
              _StandingRow(
                rank: entry.rank,
                name: entry.name ?? entry.username,
                username: entry.username,
                subtitle:
                    '@${entry.username} · ${entry.tier} · ${entry.qualifiedSessions} ${entry.qualifiedSessions == 1 ? 'workout' : 'workouts'}',
                xp: entry.xp,
                isCurrentUser: entry.isCurrentUser,
                onTap: null,
                theme: theme,
              ),
        ],
      ),
    );
  }
}

class _MetaBanner extends StatelessWidget {
  const _MetaBanner({
    required this.period,
    required this.participantCount,
    required this.tieRule,
  });

  final String period;
  final int participantCount;
  final String tieRule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return TransmutePanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                'Period: $period',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                '$participantCount ${participantCount == 1 ? 'participant' : 'participants'}',
                style: TextStyle(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontSize: 13,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Tie Rule: $tieRule',
            style: TextStyle(fontSize: 12, color: theme.colorScheme.outline),
          ),
        ],
      ),
    );
  }
}

class _StandingRow extends StatelessWidget {
  const _StandingRow({
    required this.rank,
    required this.name,
    required this.username,
    required this.subtitle,
    required this.xp,
    required this.isCurrentUser,
    required this.onTap,
    required this.theme,
  });

  final int rank;
  final String name;
  final String username;
  final String subtitle;
  final int xp;
  final bool isCurrentUser;
  final VoidCallback? onTap;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final isTop3 = rank <= 3;
    final rankColor = switch (rank) {
      1 => const Color(0xFFD1A742),
      2 => const Color(0xFF9EA6B2),
      3 => const Color(0xFFB87333),
      _ => null,
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TransmutePanel(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isTop3
                        ? rankColor?.withValues(alpha: 0.2)
                        : theme.colorScheme.surfaceContainerHighest,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$rank',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: isTop3 ? rankColor : null,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: isCurrentUser
                                    ? FontWeight.bold
                                    : FontWeight.w600,
                              ),
                            ),
                          ),
                          if (isCurrentUser) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'YOU',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '$xp XP',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (onTap != null) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const _monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _formatMonth(DateTime date) =>
    '${_monthNames[date.month - 1]} ${date.year}';
