import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/domain/models.dart';
import '../../../core/domain/repositories.dart';
import '../../../core/providers.dart';
import '../../../shared/theme/transmute_palette.dart';

/// Lightweight one-tap Kudos reaction bar (`Respect`, `PR`, `Consistent`) for
/// shared workout sessions.
class SessionKudosBar extends ConsumerStatefulWidget {
  const SessionKudosBar({
    super.key,
    required this.sessionId,
    this.initialKudos,
    this.onUpdated,
  });

  final String sessionId;
  final SessionKudosSummary? initialKudos;
  final ValueChanged<SessionKudosSummary>? onUpdated;

  @override
  ConsumerState<SessionKudosBar> createState() => _SessionKudosBarState();
}

class _SessionKudosBarState extends ConsumerState<SessionKudosBar> {
  late SessionKudosSummary _kudos;
  KudosKind? _pending;

  @override
  void initState() {
    super.initState();
    _kudos =
        widget.initialKudos ?? SessionKudosSummary.empty(widget.sessionId);
  }

  @override
  void didUpdateWidget(covariant SessionKudosBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialKudos != null &&
        widget.initialKudos != oldWidget.initialKudos &&
        _pending == null) {
      _kudos = widget.initialKudos!;
    }
  }

  Future<void> _toggle(KudosKind kind) async {
    if (_pending != null) return;
    setState(() => _pending = kind);
    try {
      final next = await ref
          .read(friendsRepositoryProvider)
          .toggleSessionKudos(widget.sessionId, kind);
      if (!mounted) return;
      setState(() => _kudos = next);
      widget.onUpdated?.call(next);
    } on AppFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final kind in KudosKind.values)
          _KudosChip(
            kind: kind,
            count: _kudos.countFor(kind),
            active: _kudos.hasViewer(kind),
            busy: _pending == kind,
            palette: palette,
            onTap: _pending != null ? null : () => _toggle(kind),
          ),
      ],
    );
  }
}

class _KudosChip extends StatelessWidget {
  const _KudosChip({
    required this.kind,
    required this.count,
    required this.active,
    required this.busy,
    required this.palette,
    required this.onTap,
  });

  final KudosKind kind;
  final int count;
  final bool active;
  final bool busy;
  final TransmutePalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, label, accent) = switch (kind) {
      KudosKind.respect => (Icons.thumb_up_alt_outlined, 'Respect', palette.oxide),
      KudosKind.pr => (Icons.emoji_events_outlined, 'PR', palette.gold),
      KudosKind.consistency => (
        Icons.local_fire_department_outlined,
        'Consistent',
        palette.ready,
      ),
    };
    return Material(
      color: active ? accent.withValues(alpha: 0.14) : palette.surface,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            border: Border.all(
              color: active ? accent : palette.divider,
              width: active ? 1.25 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: accent,
                  ),
                )
              else
                Icon(icon, size: 15, color: active ? accent : palette.muted),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: active ? accent : palette.body,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Text(
                  '$count',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: active ? accent : palette.muted,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
