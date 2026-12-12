import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/domain/models.dart';
import '../../../core/providers.dart';
import '../../../shared/design_system/design_system.dart';
import '../../../shared/theme/transmute_palette.dart';
import '../../../shared/widgets/app_shell.dart';
import 'kudos_bar.dart';

class SocialHubScreen extends ConsumerStatefulWidget {
  const SocialHubScreen({super.key});

  @override
  ConsumerState<SocialHubScreen> createState() => _SocialHubScreenState();
}

class _SocialHubScreenState extends ConsumerState<SocialHubScreen> {
  final _searchController = TextEditingController();
  bool _saving = false;

  String get _rawQuery => _searchController.text.trim();

  /// Normalized handle with any leading `@` removed.
  String get _handleCandidate =>
      _rawQuery.replaceFirst(RegExp(r'^@+'), '').trim();

  bool get _isValidUsernameCandidate =>
      _handleCandidate.length >= 3 && !_handleCandidate.contains(RegExp(r'\s'));

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _sendUsernameRequest(String username) async {
    final clean = username.replaceFirst(RegExp(r'^@+'), '').trim();
    if (clean.length < 3 || clean.contains(RegExp(r'\s'))) return;
    await _run(
      () => ref.read(friendsRepositoryProvider).sendRequest(clean),
      'Friend request sent to @$clean',
    );
    if (mounted) {
      setState(_searchController.clear);
    }
  }

  @override
  Widget build(BuildContext context) {
    final friendsAsync = ref.watch(friendsProvider);

    return AppShell(
      title: 'Friends',
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          // Header Row with Title & Opt-in Privacy Settings button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text('Friends & Social', style: Theme.of(context).textTheme.displaySmall),
              ),
              IconButton(
                icon: const Icon(Icons.shield_outlined),
                tooltip: 'Privacy settings',
                onPressed: () => _showPrivacySettingsModal(context),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Share workouts, challenge your friends on the leaderboard, and compete in leagues.',
          ),
          const SizedBox(height: 16),

          // Reference [18]: Large prominent Leaderboards Action Card
          TransmutePanel(
            padding: const EdgeInsets.all(16),
            child: InkWell(
              onTap: () => context.go('/friends/leaderboards'),
              borderRadius: BorderRadius.circular(12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Icon(
                      Icons.emoji_events_outlined,
                      color: Theme.of(context).colorScheme.primary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Monthly Friends Leaderboard',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'View monthly verified XP rankings among your accepted training partners.',
                          style: TextStyle(fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Unified Search + Add by Username bar with Invite Friends action
          LayoutBuilder(
            builder: (context, constraints) {
              final searchField = TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) {
                  final record = friendsAsync.asData?.value;
                  if (_canSendCandidate(record)) {
                    _sendUsernameRequest(_handleCandidate);
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Search friends or add by @username',
                  hintText: 'Filter by name or type @username to add',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          tooltip: 'Clear',
                          onPressed: () => setState(_searchController.clear),
                        )
                      : null,
                ),
              );
              final inviteButton = SizedBox(
                height: constraints.maxWidth >= 520 ? 56 : 48,
                child: OutlinedButton.icon(
                  onPressed: () => _showInviteLinkDialog(context),
                  icon: const Icon(Icons.link_outlined, size: 18),
                  label: const Text('Invite Friends'),
                ),
              );
              if (constraints.maxWidth >= 520) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: searchField),
                    const SizedBox(width: 10),
                    inviteButton,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  searchField,
                  const SizedBox(height: 10),
                  inviteButton,
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // Friends Content (Incoming, Friends List, Sent Requests, Activity Feed)
          friendsAsync.when(
            loading: () => const Center(child: Padding(
              padding: EdgeInsets.all(32),
              child: CircularProgressIndicator(),
            )),
            error: (_, __) => Center(
              child: ElevatedButton(
                onPressed: () => ref.invalidate(friendsProvider),
                child: const Text('Retry loading friends'),
              ),
            ),
            data: (record) => _buildFriendsContent(record),
          ),
          const SizedBox(height: 24),
          _buildActivityFeedSection(),
          const SizedBox(height: 28),
        ],
      ),
    );
  }

  bool _canSendCandidate(FriendsRecord? record) {
    if (!_isValidUsernameCandidate) return false;
    if (record == null) return true;
    final needle = _handleCandidate.toLowerCase();
    final alreadyKnown = [...record.incoming, ...record.outgoing].any(
      (item) => item.username.toLowerCase() == needle,
    );
    return !alreadyKnown;
  }

  Widget _buildFriendsContent(FriendsRecord record) {
    final query = _handleCandidate.toLowerCase();
    final incoming = record.incoming.where((r) => r.status == 'pending').toList();
    final outgoingPending =
        record.outgoing.where((r) => r.status == 'pending').toList();
    final accepted = [
      ...record.incoming,
      ...record.outgoing,
    ].where((r) => r.status == 'accepted').where((f) {
      if (query.isEmpty) return true;
      return f.username.toLowerCase().contains(query) ||
          (f.name != null && f.name!.toLowerCase().contains(query));
    }).toList();
    final showAddCard = _canSendCandidate(record);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showAddCard) ...[
          TransmutePanel(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                const Icon(Icons.person_add_outlined, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Add @$_handleCandidate',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'Send a friend request by username.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: TransmutePalette.of(context).muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  height: 44,
                  child: FilledButton(
                    onPressed: _saving
                        ? null
                        : () => _sendUsernameRequest(_handleCandidate),
                    child: const Text('Send Request'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (incoming.isNotEmpty) ...[
          _sectionTitle('Incoming Requests (${incoming.length})'),
          const SizedBox(height: 8),
          ...incoming.map((req) => _RequestCard(
            request: req,
            busy: _saving,
            onAccept: () => _run(
              () => ref.read(friendsRepositoryProvider).accept(req.id),
              'Friend request accepted.',
            ),
            onReject: () => _run(
              () => ref.read(friendsRepositoryProvider).reject(req.id),
              'Friend request declined.',
            ),
          )),
          const SizedBox(height: 20),
        ],

        _sectionTitle('Accepted Friends (${accepted.length})'),
        const SizedBox(height: 8),
        if (accepted.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.people_outline,
                    size: 64,
                    color: Theme.of(context).colorScheme.outline,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    query.isNotEmpty ? 'No friends match "$query"' : 'No friends yet',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    query.isNotEmpty
                        ? 'Try searching by a different name or username.'
                        : 'Generate a shareable invite link or send requests by username to start training together.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          ...accepted.map((friend) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TransmutePanel(
              padding: EdgeInsets.zero,
              child: InkWell(
                onTap: () => context.go('/friends/profile/${friend.userId}'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        child: Text(
                          (friend.name?.isNotEmpty == true
                                  ? friend.name![0]
                                  : friend.username[0])
                              .toUpperCase(),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              friend.name ?? friend.username,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              '@${friend.username} · View Arcana & workouts',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right, size: 20),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert),
                        onSelected: (value) {
                          if (value == 'profile') {
                            context.go('/friends/profile/${friend.userId}');
                          } else if (value == 'remove') {
                            _confirmRemoveFriend(friend);
                          }
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'profile',
                            child: Text('View partner profile'),
                          ),
                          const PopupMenuItem(
                            value: 'remove',
                            child: Text(
                              'Remove friend',
                              style: TextStyle(color: Colors.redAccent),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )),
        if (outgoingPending.isNotEmpty) ...[
          const SizedBox(height: 16),
          _sectionTitle('Sent Requests (${outgoingPending.length})'),
          const SizedBox(height: 8),
          ...outgoingPending.map(
            (req) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TransmutePanel(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      child: Text(
                        (req.name?.isNotEmpty == true
                                ? req.name![0]
                                : req.username[0])
                            .toUpperCase(),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            req.name ?? req.username,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '@${req.username} · Pending',
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildActivityFeedSection() {
    final feedAsync = ref.watch(socialActivityFeedProvider);
    final palette = TransmutePalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Friends’ Activity Feed'),
        const SizedBox(height: 8),
        feedAsync.when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) => TransmutePanel(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Expanded(child: Text('Activity feed unavailable.')),
                TextButton(
                  onPressed: () => ref.invalidate(socialActivityFeedProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
          data: (feed) {
            if (feed.activity.isEmpty) {
              return TransmutePanel(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Completed workouts from accepted training partners appear here.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: palette.muted),
                ),
              );
            }
            return Column(
              children: [
                for (final item in feed.activity.take(12)) ...[
                  TransmutePanel(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => context.go(
                                  '/friends/profile/${item.userId}',
                                ),
                                child: Text(
                                  '${item.name ?? item.username} · @${item.username}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                            Text(
                              '${item.startedAt.month}/${item.startedAt.day}',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: palette.muted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        InkWell(
                          onTap: () =>
                              context.go('/friends/sessions/${item.id}'),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${item.routineName ?? 'Workout'} · ${item.dayName ?? 'Session'} · ${item.setCount} sets',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: palette.muted,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: palette.muted,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        SessionKudosBar(
                          sessionId: item.id,
                          initialKudos: item.kudos,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _sectionTitle(String title) => Text(
    title.toUpperCase(),
    style: const TextStyle(
      fontWeight: FontWeight.bold,
      fontSize: 12,
      letterSpacing: 1.1,
    ),
  );

  Future<void> _showInviteLinkDialog(BuildContext context) async {
    try {
      final invite = await ref.read(friendsRepositoryProvider).createInvitation();
      if (!context.mounted) return;
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Shareable Invite Link'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Send this invite link to your training partners. Anyone with the link can connect with you on Transmute.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'https://transmute.mzootfb.xyz${invite.url}',
                        style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy, size: 20),
                      tooltip: 'Copy link',
                      onPressed: () {
                        Clipboard.setData(ClipboardData(
                          text: 'https://transmute.mzootfb.xyz${invite.url}',
                        ));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Invite link copied to clipboard!')),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to generate invite link: $e')),
        );
      }
    }
  }

  void _showPrivacySettingsModal(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => const _SocialPrivacyModal(),
    );
  }

  Future<void> _confirmRemoveFriend(FriendRequest friend) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${friend.name ?? friend.username}?'),
        content: const Text(
          'They will no longer be able to see your shared training activity or leaderboard entries.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _run(
        () => ref.read(friendsRepositoryProvider).remove(friend.userId),
        'Friend removed.',
      );
    }
  }

  Future<void> _run(Future<void> Function() operation, String success) async {
    setState(() => _saving = true);
    try {
      await operation();
      ref.invalidate(friendsProvider);
      ref.invalidate(socialActivityFeedProvider);
      ref.invalidate(friendsLeaderboardProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(success)));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _SocialPrivacyModal extends ConsumerStatefulWidget {
  const _SocialPrivacyModal();

  @override
  ConsumerState<_SocialPrivacyModal> createState() => _SocialPrivacyModalState();
}

class _SocialPrivacyModalState extends ConsumerState<_SocialPrivacyModal> {
  bool? _socialActivityOptIn;
  bool? _leagueOptIn;
  bool? _arcanaThreadOptIn;
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final prefsAsync = ref.watch(socialPreferencesProvider);
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.only(
        top: 20,
        left: 20,
        right: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: prefsAsync.when(
        loading: () => const Center(heightFactor: 4, child: CircularProgressIndicator()),
        error: (_, __) => const Text('Could not load privacy settings.'),
        data: (prefs) {
          final currentSocial = _socialActivityOptIn ?? prefs.socialActivityOptIn;
          final currentLeague = _leagueOptIn ?? prefs.leagueOptIn;
          final currentArcana = _arcanaThreadOptIn ?? prefs.arcanaThreadOptIn;

          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Social & Privacy Controls',
                  style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Manage your visibility among accepted friends and competitive leagues.',
                  style: TextStyle(fontSize: 13),
                ),
                const Divider(height: 18),

                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Share Activity with Friends'),
                  subtitle: const Text(
                    'Show completed workouts and monthly friends leaderboard standings.',
                  ),
                  value: currentSocial,
                  onChanged: _saving ? null : (val) => setState(() => _socialActivityOptIn = val),
                ),
                const SizedBox(height: 6),

                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Share Arcana Thread with Friends'),
                  subtitle: const Text(
                    'Display your pinned Past, Present, and Becoming cards on your Partner Profile.',
                  ),
                  value: currentArcana,
                  onChanged: _saving ? null : (val) => setState(() => _arcanaThreadOptIn = val),
                ),
                const SizedBox(height: 6),

                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Opt into Competitive Leagues'),
                  subtitle: const Text(
                    'Join verified strength tier leagues once placement is complete.',
                  ),
                  value: currentLeague,
                  onChanged: _saving ? null : (val) => setState(() => _leagueOptIn = val),
                ),
                const SizedBox(height: 16),

                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _saving ? null : () => _save(prefs),
                    child: _saving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Text('Save Privacy Preferences'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _save(SocialPrivacyPreferences current) async {
    setState(() => _saving = true);
    try {
      await ref.read(friendsRepositoryProvider).updateSocialPreferences(
        socialActivityOptIn: _socialActivityOptIn,
        leagueOptIn: _leagueOptIn,
        arcanaThreadOptIn: _arcanaThreadOptIn,
      );
      ref.invalidate(socialPreferencesProvider);
      ref.invalidate(socialActivityFeedProvider);
      ref.invalidate(friendsLeaderboardProvider);
      ref.invalidate(leagueStandingsProvider);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save preferences: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.busy,
    required this.onAccept,
    required this.onReject,
  });

  final FriendRequest request;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          CircleAvatar(
            child: Text(
              (request.name?.isNotEmpty == true ? request.name![0] : request.username[0]).toUpperCase(),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  request.name ?? request.username,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '@${request.username}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.check_circle_outline, color: Colors.green),
            tooltip: 'Accept',
            onPressed: busy ? null : onAccept,
          ),
          IconButton(
            icon: const Icon(Icons.cancel_outlined, color: Colors.redAccent),
            tooltip: 'Decline',
            onPressed: busy ? null : onReject,
          ),
        ],
      ),
    ),
  );
}
