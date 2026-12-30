import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import '../platform.dart';

/// Lets the person save a file where they like (browsers put it in Downloads).
/// Returns false when they cancelled.
Future<bool> saveBytes(String name, Uint8List bytes) async {
  // Characters that Windows and Android do not allow in file names.
  final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final uri = await FilePicker.saveFile(fileName: safe, bytes: bytes);
  return isWeb || uri != null;
}
