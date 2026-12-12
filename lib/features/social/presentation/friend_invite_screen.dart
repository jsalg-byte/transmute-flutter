import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/domain/models.dart';
import '../../../core/domain/repositories.dart';
import '../../../core/providers.dart';
import '../../../shared/design_system/design_system.dart';
import '../../../shared/theme/transmute_palette.dart';
import '../../../shared/widgets/app_shell.dart';

/// Landing screen for `/friends/invite/:token` share links.
class FriendInviteScreen extends ConsumerStatefulWidget {
  const FriendInviteScreen({super.key, required this.token});

  final String token;

  @override
  ConsumerState<FriendInviteScreen> createState() => _FriendInviteScreenState();
}

class _FriendInviteScreenState extends ConsumerState<FriendInviteScreen> {
  late Future<ResolvedFriendInvitation> _invitation;
  bool _sending = false;
  bool _sent = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _invitation = ref
        .read(friendsRepositoryProvider)
        .resolveInvitation(widget.token);
  }

  Future<void> _connect(ResolvedFriendInvitation invite) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref.read(friendsRepositoryProvider).sendRequest(invite.username);
      ref.invalidate(friendsProvider);
      if (!mounted) return;
      setState(() => _sent = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Friend request sent to @${invite.username}.'),
        ),
      );
    } on AppFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    return AppShell(
      title: 'Friend invite',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: FutureBuilder<ResolvedFriendInvitation>(
            future: _invitation,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const CircularProgressIndicator();
              }
              if (snapshot.hasError || !snapshot.hasData) {
                return TransmuteStatePanel(
                  kind: TransmuteStateKind.error,
                  title: 'Invite link expired or invalid',
                  message:
                      'Ask your training partner to generate a fresh invite link in Friends & Social.',
                  action: TransmuteButton(
                    label: 'Open Friends',
                    onPressed: () => context.go('/friends'),
                  ),
                );
              }
              final invite = snapshot.data!;
              final displayName = invite.name?.isNotEmpty == true
                  ? invite.name!
                  : invite.username;
              return TransmutePanel(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TRAINING INVITATION',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: palette.oxide,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '$displayName invited you to train on Transmute',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '@${invite.username} · Accepted partners can view shared sessions, monthly standings, and opt-in Arcana threads.',
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: palette.muted),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (!_sent)
                          SizedBox(
                            height: 48,
                            child: ElevatedButton.icon(
                              onPressed:
                                  _sending ? null : () => _connect(invite),
                              icon: _sending
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.person_add_outlined),
                              label: Text(
                                _sending ? 'Sending…' : 'Send friend request',
                              ),
                            ),
                          ),
                        SizedBox(
                          height: 48,
                          child: OutlinedButton(
                            onPressed: () => context.go('/friends'),
                            child: Text(_sent ? 'Go to Friends' : 'Cancel'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
