import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/domain/models.dart';
import '../../../shared/theme/transmute_palette.dart';
import 'arcana_pixelator.dart';

String arcanaStageLabel(ArcanaStage stage) => switch (stage) {
  ArcanaStage.unrevealed => 'Unrevealed',
  ArcanaStage.revealed => 'Revealed',
  ArcanaStage.refined => 'Refined',
  ArcanaStage.illuminated => 'Illuminated',
  ArcanaStage.mastered => 'Mastered',
};

String arcanaSlotLabel(ArcanaSlot slot) => switch (slot) {
  ArcanaSlot.past => 'Past',
  ArcanaSlot.present => 'Present',
  ArcanaSlot.becoming => 'Becoming',
};

Color arcanaStageColor(BuildContext context, ArcanaStage stage) {
  final palette = TransmutePalette.of(context);
  return switch (stage) {
    ArcanaStage.unrevealed => palette.muted,
    ArcanaStage.revealed => palette.oxide,
    ArcanaStage.refined => palette.recovering,
    ArcanaStage.illuminated => palette.gold,
    ArcanaStage.mastered => palette.ready,
  };
}

/// Snug architectural tarot frame whose inner aperture matches each Oswald
/// Wirth (1889) card's exact native pixel aspect ratio — zero letterboxing.
/// Pixelation is performed deterministically via `package:image` until
/// [ArcanaStage.mastered], where the untouched original scan is revealed.
class ArcanaTarotFrame extends StatelessWidget {
  const ArcanaTarotFrame({
    super.key,
    required this.cardId,
    required this.stage,
    required this.imageHeight,
    this.compact = false,
    this.keyPrefix,
  });

  final String cardId;
  final ArcanaStage stage;

  /// Exact pixel height of the tarot picture inside the frame.
  final double imageHeight;
  final bool compact;
  final String? keyPrefix;

  static const assetByCardId = <String, String>{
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
  static const aspectRatioByCardId = <String, double>{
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
    final stageColor = arcanaStageColor(context, stage);
    final isMastered = stage == ArcanaStage.mastered;
    final assetPath = assetByCardId[cardId];
    final aspectRatio = aspectRatioByCardId[cardId] ?? (500 / 842);
    final blockSize = ArcanaPixelator.blockSizeForStage(stage);
    final matPadding = compact ? 2.0 : 4.0;
    final prefix = keyPrefix ?? (compact ? 'arcana_art_pin_' : 'arcana_art_');
    final imageKey = ValueKey('$prefix${cardId}_${stage.name}');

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
