import 'dart:typed_data';

/// Fallback stub when neither dart:io nor js_interop is available.
Future<String> saveExportBytes(Uint8List bytes, String filename) {
  throw UnsupportedError('Penyimpanan file tidak didukung di platform ini.');
}
