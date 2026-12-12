import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import '../../../core/domain/models.dart';

/// Deterministic, non-AI mosaic pixelation powered by the MIT-licensed
/// `package:image` library (`img.pixelate`).
class ArcanaPixelator {
  ArcanaPixelator._();

  /// Working width used when building pixelated stage bitmaps.
  /// Large enough to stay crisp on retina displays while keeping decoding fast.
  static const int targetWidth = 240;

  static final Map<String, Uint8List> _bytesCache = {};
  static final Map<String, Future<Uint8List?>> _pending = {};

  /// Pixel block size (in pixels at [targetWidth]) for each [ArcanaStage].
  /// Returns `null` for [ArcanaStage.mastered] so the original scan renders
  /// untouched at full clarity.
  static int? blockSizeForStage(ArcanaStage stage) => switch (stage) {
    ArcanaStage.unrevealed => 24,
    ArcanaStage.revealed => 14,
    ArcanaStage.refined => 9,
    ArcanaStage.illuminated => 5,
    ArcanaStage.mastered => null,
  };

  /// Pure deterministic pixelation using `package:image`'s `img.pixelate`.
  static Uint8List? pixelateBytes(
    Uint8List sourceBytes, {
    required int blockSize,
    int width = targetWidth,
  }) {
    final decoded = img.decodeImage(sourceBytes);
    if (decoded == null) return null;
    final working = decoded.width > width
        ? img.copyResize(
            decoded,
            width: width,
            interpolation: img.Interpolation.average,
          )
        : decoded;
    final pixelated = img.pixelate(
      working,
      size: blockSize,
      mode: img.PixelateMode.average,
    );
    return Uint8List.fromList(img.encodePng(pixelated));
  }

  /// Synchronously returns cached pixelated PNG bytes if already generated.
  static Uint8List? peekCached(String assetPath, int blockSize) =>
      _bytesCache[_cacheKey(assetPath, blockSize)];

  /// Loads [assetPath] from [bundle], pixelates it with `package:image`, and
  /// caches the resulting PNG bytes in memory for instant reuse.
  static Future<Uint8List?> loadPixelated(
    AssetBundle bundle,
    String assetPath, {
    required int blockSize,
  }) {
    final key = _cacheKey(assetPath, blockSize);
    final cached = _bytesCache[key];
    if (cached != null) return Future<Uint8List?>.value(cached);
    return _pending.putIfAbsent(key, () async {
      try {
        final data = await bundle.load(assetPath);
        final sourceBytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final result = pixelateBytes(sourceBytes, blockSize: blockSize);
        if (result != null) {
          _bytesCache[key] = result;
        }
        return result;
      } catch (_) {
        return null;
      } finally {
        _pending.remove(key);
      }
    });
  }

  static void clearCache() {
    _bytesCache.clear();
    _pending.clear();
  }

  static String _cacheKey(String assetPath, int blockSize) =>
      '$assetPath@$blockSize';
}
