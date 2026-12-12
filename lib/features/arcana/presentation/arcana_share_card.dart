import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../core/domain/models.dart';
import '../../../shared/theme/transmute_palette.dart';
import 'arcana_share_export_stub.dart'
    if (dart.library.js_interop) 'arcana_share_export_web.dart' as export_io;
import 'arcana_tarot_frame.dart';

/// Opens a preview & export dialog for the user's 3-card Arcana Thread
/// (`Past` / `Present` / `Becoming`) with PNG download and text copy.
Future<void> showArcanaThreadShareDialog(
  BuildContext context, {
  required ArcanaData data,
  required String? ownerLabel,
}) => showDialog<void>(
  context: context,
  builder: (_) => _ArcanaThreadShareDialog(data: data, ownerLabel: ownerLabel),
);

class _ArcanaThreadShareDialog extends StatefulWidget {
  const _ArcanaThreadShareDialog({
    required this.data,
    required this.ownerLabel,
  });

  final ArcanaData data;
  final String? ownerLabel;

  @override
  State<_ArcanaThreadShareDialog> createState() =>
      _ArcanaThreadShareDialogState();
}

class _ArcanaThreadShareDialogState extends State<_ArcanaThreadShareDialog> {
  final _captureKey = GlobalKey();
  bool _exporting = false;

  String _textSummary() {
    final revealed = widget.data.cards
        .where((c) => c.stage != ArcanaStage.unrevealed)
        .length;
    final mastered = widget.data.cards
        .where((c) => c.stage == ArcanaStage.mastered)
        .length;
    final lines = <String>[
      'TRANSMUTE · PERSONAL ARCANA',
      if (widget.ownerLabel != null) widget.ownerLabel!,
      '$revealed/${widget.data.cards.length} revealed · $mastered mastered',
      '',
    ];
    for (final slot in ArcanaSlot.values) {
      final id = widget.data.pins[slot];
      final card = widget.data.cards.where((c) => c.id == id).firstOrNull;
      final label = arcanaSlotLabel(slot).toUpperCase();
      lines.add(
        card == null
            ? '$label: —'
            : '$label: ${card.number} · ${card.name} (${arcanaStageLabel(card.stage)})',
      );
    }
    return lines.join('\n');
  }

  Future<void> _downloadPng() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final boundary =
          _captureKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 2.5);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;
      final bytes = byteData.buffer.asUint8List();
      final saved = await export_io.savePngBytes(
        bytes,
        'transmute-arcana-thread.png',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved
                ? 'Saved transmute-arcana-thread.png'
                : 'PNG export is available in the web browser; summary copied instead.',
          ),
        ),
      );
      if (!saved) {
        await Clipboard.setData(ClipboardData(text: _textSummary()));
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _copyText() async {
    await Clipboard.setData(ClipboardData(text: _textSummary()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Arcana thread copied to clipboard.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    final revealed = widget.data.cards
        .where((c) => c.stage != ArcanaStage.unrevealed)
        .length;
    final mastered = widget.data.cards
        .where((c) => c.stage == ArcanaStage.mastered)
        .length;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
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
                      'Share Arcana Thread',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: RepaintBoundary(
                    key: _captureKey,
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        border: Border.all(color: palette.divider, width: 1.5),
                      ),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: palette.raised,
                          border: Border.all(color: palette.divider),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'TRANSMUTE · PERSONAL ARCANA',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(
                                              color: palette.oxide,
                                              letterSpacing: 1.2,
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                      if (widget.ownerLabel != null) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          widget.ownerLabel!,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Text(
                                  '$revealed/${widget.data.cards.length} revealed · $mastered mastered',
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
                            const Divider(height: 22),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final compact = constraints.maxWidth < 420;
                                final cardHeight = compact ? 116.0 : 160.0;
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (final slot in ArcanaSlot.values) ...[
                                      if (slot != ArcanaSlot.past)
                                        const SizedBox(width: 10),
                                      Expanded(
                                        child: _ShareSpreadColumn(
                                          slot: slot,
                                          card: widget.data.cards
                                              .where(
                                                (c) =>
                                                    c.id ==
                                                    widget.data.pins[slot],
                                              )
                                              .firstOrNull,
                                          imageHeight: cardHeight,
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 14),
                            Text(
                              'Oswald Wirth Tarot (1889) · Public Domain · transmute.mzootfb.xyz',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: palette.muted,
                                    fontSize: 10,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton.icon(
                    onPressed: _copyText,
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy text'),
                  ),
                  ElevatedButton.icon(
                    onPressed: _exporting ? null : _downloadPng,
                    icon: _exporting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_outlined, size: 18),
                    label: Text(
                      _exporting
                          ? 'Exporting…'
                          : (kIsWeb ? 'Download PNG' : 'Export card'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShareSpreadColumn extends StatelessWidget {
  const _ShareSpreadColumn({
    required this.slot,
    required this.card,
    required this.imageHeight,
  });

  final ArcanaSlot slot;
  final ArcanaCard? card;
  final double imageHeight;

  @override
  Widget build(BuildContext context) {
    final palette = TransmutePalette.of(context);
    return Column(
      children: [
        Text(
          arcanaSlotLabel(slot).toUpperCase(),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: palette.muted,
            letterSpacing: 1.0,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        if (card != null)
          ArcanaTarotFrame(
            cardId: card!.id,
            stage: card!.stage,
            imageHeight: imageHeight,
            keyPrefix: 'share_arcana_${slot.name}_',
          )
        else
          Container(
            height: imageHeight + 10,
            width: imageHeight * (500 / 842) + 10,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.surface,
              border: Border.all(color: palette.divider),
            ),
            child: Text(
              '—',
              style: TextStyle(color: palette.muted),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          card == null ? 'Unpinned' : '${card!.number} · ${card!.name}',
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: card == null ? palette.muted : null,
          ),
        ),
        if (card != null) ...[
          const SizedBox(height: 2),
          Text(
            arcanaStageLabel(card!.stage),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: arcanaStageColor(context, card!.stage),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    );
  }
}
