import 'dart:convert';
import 'dart:io' show Directory;
import 'dart:typed_data';
import 'package:cross_file/cross_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../platform.dart';
import 'api.dart';

/// One file with all the given classes: students, attendance, timetable, homework texts and marks.
Future<Uint8List> backupFile(List<SavedClass> classes) async => utf8.encode(jsonEncode({
      'kinoraBackups': 1,
      'classes': [for (final c in classes) await KinoraApi.backup(c)],
    }));

/// Puts the classes in a backup file back on the server. Returns how many.
Future<int> restoreFile(List<int> bytes) async {
  final List list;
  try {
    list = (jsonDecode(utf8.decode(bytes)) as Map)['classes'] as List;
  } catch (_) {
    throw KinoraException('This is not a Kinora backup file.');
  }
  for (final c in list) {
    await KinoraApi.restore((c as Map).cast<String, dynamic>());
  }
  return list.length;
}

/// Where the Windows app keeps its daily copy.
Future<String> _folder() async => '${(await getApplicationDocumentsDirectory()).path}\\Kinora backups';

/// On Windows, keeps a fresh copy of the classes in Documents once a day, so they survive
/// even if the server is lost. Phones and browsers use the "Save backup" button.
Future<void> autoBackup(List<SavedClass> classes) async {
  if (!isWindowsApp || classes.isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  final now = DateTime.now();
  final today = '${now.year}-${now.month}-${now.day}';
  if (prefs.getString('lastBackup') == today) return;
  try {
    // One file for each weekday: a mistake made today does not replace last week's good copies.
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    final bytes = await backupFile(classes);
    final folder = await _folder();
    await Directory(folder).create(recursive: true);
    await XFile.fromData(bytes).saveTo('$folder\\Kinora backup ${days[now.weekday - 1]}.json');
    await prefs.setString('lastBackup', today);
  } catch (_) {
    // Offline or no access to the folder: try again next time the app opens.
  }
}
