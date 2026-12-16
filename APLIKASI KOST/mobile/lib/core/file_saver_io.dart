import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

/// Saves exported report bytes to the temporary directory on native platforms.
Future<String> saveExportBytes(Uint8List bytes, String filename) async {
  final dir = await getTemporaryDirectory();
  final outFile = File('${dir.path}/$filename');
  await outFile.writeAsBytes(bytes);
  return 'disimpan ke ${outFile.path}';
}
