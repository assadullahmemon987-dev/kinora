import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Talks to the Kinora class server (class codes and join passes).
class KinoraApi {
  static const defaultServer = 'https://api.example.duckdns.org';

  static Future<String> serverUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('server') ?? defaultServer;
  }

  static Future<void> setServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('server', url.trim().replaceAll(RegExp(r'/+$'), ''));
  }

  static Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final base = await serverUrl();
    final res = await http
        .post(Uri.parse('$base$path'),
            headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 15));
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) {
      throw KinoraException(data['error']?.toString() ?? 'Something went wrong.');
    }
    return data;
  }

  /// Creates a class. The teacher key is stored on this device only.
  static Future<SavedClass> createClass(String title) async {
    final data = await _post('/classes', {'title': title});
    final cls = SavedClass(data['code'], data['title'], data['teacherKey']);
    await SavedClass.save(cls);
    return cls;
  }

  /// Teacher uploads a class file (max 25 MB). Returns its full download link.
  static Future<SharedFile> uploadFile(JoinInfo info, String name, List<int> bytes) async {
    final base = await serverUrl();
    final res = await http
        .post(Uri.parse('$base/classes/${info.code}/files'),
            headers: {
              'Content-Type': 'application/octet-stream',
              'X-Teacher-Key': info.teacherKey ?? '',
              'X-File-Name': Uri.encodeComponent(name),
            },
            body: bytes)
        .timeout(const Duration(minutes: 3));
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) throw KinoraException(data['error']?.toString() ?? 'Upload failed.');
    return SharedFile(data['name'], '$base${data['url']}', data['size'] as int);
  }

  static Future<JoinInfo> join({required String code, required String name, String? teacherKey}) async {
    final data = await _post('/join', {'code': code, 'name': name, 'teacherKey': teacherKey});
    return JoinInfo(
      teacherKey: teacherKey,
      url: data['url'],
      token: data['token'],
      title: data['title'],
      code: data['room'],
      isTeacher: data['role'] == 'teacher',
    );
  }
}

class KinoraException implements Exception {
  KinoraException(this.message);
  final String message;
  @override
  String toString() => message;
}

class JoinInfo {
  JoinInfo({this.teacherKey, required this.url, required this.token, required this.title, required this.code, required this.isTeacher});
  final String url, token, title, code;
  final bool isTeacher;
  final String? teacherKey;
}

/// A class this device's teacher created, kept so the same code is reused every session.
class SavedClass {
  SavedClass(this.code, this.title, this.teacherKey);
  final String code, title, teacherKey;

  Map<String, String> toJson() => {'code': code, 'title': title, 'teacherKey': teacherKey};

  static Future<List<SavedClass>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('classes') ?? [];
    return raw.map((s) {
      final m = jsonDecode(s) as Map<String, dynamic>;
      return SavedClass(m['code'], m['title'], m['teacherKey']);
    }).toList();
  }

  static Future<void> save(SavedClass cls) async {
    final prefs = await SharedPreferences.getInstance();
    final list = await load();
    list.removeWhere((c) => c.code == cls.code);
    list.insert(0, cls);
    await prefs.setStringList('classes', list.map((c) => jsonEncode(c.toJson())).toList());
  }

  static Future<void> remove(String code) async {
    final prefs = await SharedPreferences.getInstance();
    final list = await load()..removeWhere((c) => c.code == code);
    await prefs.setStringList('classes', list.map((c) => jsonEncode(c.toJson())).toList());
  }
}

class SharedFile {
  SharedFile(this.name, this.url, this.size);
  final String name, url;
  final int size;
  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'size': size};
  static SharedFile fromJson(Map m) => SharedFile('${m['name']}', '${m['url']}', (m['size'] as num?)?.toInt() ?? 0);
}
