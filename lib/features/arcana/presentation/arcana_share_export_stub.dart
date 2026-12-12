import 'dart:typed_data';

/// Non-web fallback: reports that direct browser download is unavailable on
/// this platform (caller falls back to copying text summary or showing status).
Future<bool> savePngBytes(Uint8List bytes, String filename) async => false;
