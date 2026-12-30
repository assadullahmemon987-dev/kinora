import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'i18n.dart';
import 'school.dart';

/// Talks to the Kinora class server (class codes and join passes).
class KinoraApi {
  static const defaultServer = 'https://mehranphysics.duckdns.org';

  static Future<String> serverUrl() async {
    final prefs = await SharedPreferences.getInstance();
    // The web version is served by the Kinora server itself, so it uses its own address.
    return prefs.getString('server') ?? (kIsWeb ? Uri.base.origin : defaultServer);
  }

  static Future<void> setServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('server', url.trim().replaceAll(RegExp(r'/+$'), ''));
  }

  static Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body, {Map<String, String> headers = const {}}) async {
    final base = await serverUrl();
    final http.Response res;
    try {
      res = await http
          .post(Uri.parse('$base$path'), headers: {'Content-Type': 'application/json', ...headers}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw KinoraException('Could not reach the class server at $base. Check your internet and the server address in Settings.');
    }
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } on FormatException {
      // An older server answers unknown addresses with a web page.
      throw KinoraException('This feature needs the newest Kinora server. Please update the server.');
    }
    if (data['waiting'] == true) throw WaitingRoomException('${data['title']}', '${data['ticket']}');
    if (res.statusCode >= 400) {
      throw KinoraException(data['error']?.toString() ?? 'Something went wrong.');
    }
    return data;
  }

  /// Creates a class. The teacher key is stored on this device only.
  static Future<SavedClass> createClass(String title) async {
    final data = await _post('/classes', {'title': title}, headers: await TeacherAccount.headers());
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
              if (info.studentId != null) 'X-Student-Id': info.studentId!,
              if (info.password != null) 'X-Password': info.password!,
              'X-File-Name': Uri.encodeComponent(name),
            },
            body: bytes)
        .timeout(const Duration(minutes: 3));
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) throw KinoraException(data['error']?.toString() ?? 'Upload failed.');
    return SharedFile(data['name'], '$base${data['url']}', data['size'] as int);
  }

  // ----- Timetable and homework (teacher, or a student with their login) -----

  static Future<Map<String, dynamic>> _as(ClassAccess a, String method, String path, [Object? body]) =>
      _live(method, a.code, path, teacherKey: a.teacherKey, studentId: a.student?.id, password: a.student?.password, body: body);

  static List<ClassTime> _times(Map m) => [for (final i in m['items'] as List) ClassTime.fromJson(i as Map)];

  static Future<({String title, List<ClassTime> items})> schedule(ClassAccess a) async {
    final m = await _as(a, 'GET', '/schedule');
    return (title: '${m['title']}', items: _times(m));
  }

  /// Returns true when another class is on the timetable at the same time.
  static Future<bool> addClassTime(ClassAccess a, Map<String, dynamic> entry) async => (await _as(a, 'POST', '/schedule', entry))['overlap'] == true;

  static Future<void> deleteClassTime(ClassAccess a, String id) => _as(a, 'DELETE', '/schedule/$id');

  static Future<List<Homework>> _homework(Map m) async {
    final base = await serverUrl();
    return [for (final h in m['items'] as List) Homework.fromJson(h as Map, base)];
  }

  static Future<List<Homework>> homework(ClassAccess a) async => _homework(await _as(a, 'GET', '/homework'));

  static Future<String> addHomework(ClassAccess a, {required String title, required String text, DateTime? due, num? maxMark}) async => '${(await _as(
        a, 'POST', '/homework', {'title': title, 'text': text, 'due': due?.toUtc().toIso8601String(), 'maxMark': maxMark}))['id']}';

  static Future<List<Homework>> deleteHomework(ClassAccess a, String id) async => _homework(await _as(a, 'DELETE', '/homework/$id'));

  static Future<List<Homework>> submitHomework(ClassAccess a, String id, String text) async =>
      _homework(await _as(a, 'POST', '/homework/$id/submit', {'text': text}));

  static Future<List<Homework>> markHomework(ClassAccess a, String id, String studentId, {num? mark, String feedback = '', bool again = false}) async =>
      _homework(await _as(a, 'POST', '/homework/$id/mark', {'studentId': studentId, 'mark': mark, 'feedback': feedback, if (again) 'again': true}));

  static Future<List<Homework>> deleteHomeworkFile(ClassAccess a, String id, String fileId) async =>
      _homework(await _as(a, 'DELETE', '/homework/$id/files/$fileId'));

  static Future<List<Homework>> addHomeworkFile(ClassAccess a, String id, String name, List<int> bytes) async {
    final base = await serverUrl();
    final http.Response res;
    try {
      res = await http
          .post(Uri.parse('$base/classes/${a.code}/homework/$id/files'),
              headers: {
                'Content-Type': 'application/octet-stream',
                if (a.teacherKey != null) 'X-Teacher-Key': a.teacherKey!,
                if (a.student != null) 'X-Student-Id': a.student!.id,
                if (a.student != null) 'X-Password': a.student!.password,
                'X-File-Name': Uri.encodeComponent(name),
              },
              body: bytes)
          .timeout(const Duration(minutes: 3));
    } catch (_) {
      throw KinoraException('The file could not be sent. Check your internet and try again.');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) throw KinoraException(data['error']?.toString() ?? 'Upload failed.');
    return _homework(data);
  }

  // ----- Teacher account and backups -----

  static Future<TeacherAccount> _account(String path, Map<String, dynamic> body) async {
    final own = [for (final c in await SavedClass.load()) {'code': c.code, 'teacherKey': c.teacherKey}];
    return TeacherAccount._keep(await _post(path, {...body, 'classes': own}));
  }

  static Future<TeacherAccount> teacherSignUp(String username, String password, String name) =>
      _account('/teachers/signup', {'username': username, 'password': password, 'name': name});

  static Future<TeacherAccount> teacherLogIn(String username, String password) =>
      _account('/teachers/login', {'username': username, 'password': password});

  static Future<void> teacherPassword(String password) async =>
      _post('/teachers/password', {'password': password}, headers: await TeacherAccount.headers());

  static Future<void> teacherLogOut() async => _post('/teachers/logout', {}, headers: await TeacherAccount.headers());

  /// Codes of the classes in the account, asked fresh from the server.
  static Future<Set<String>> accountClasses() async {
    final http.Response res;
    try {
      res = await http.get(Uri.parse('${await serverUrl()}/teachers/me'), headers: await TeacherAccount.headers()).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw KinoraException('Could not reach the class server. Check your internet.');
    }
    if (res.statusCode != 200) return {};
    return {for (final c in (jsonDecode(res.body) as Map)['classes'] as List) '${c['code']}'};
  }

  /// Brings classes made on the teacher's other devices to this one. Null when not logged in.
  static Future<TeacherAccount?> refreshAccount() async {
    final saved = await TeacherAccount.load();
    if (saved == null) return null;
    final http.Response res;
    try {
      res = await http.get(Uri.parse('${await serverUrl()}/teachers/me'), headers: {'X-Teacher-Token': saved.token}).timeout(const Duration(seconds: 15));
    } catch (_) {
      return saved; // Offline: go on with what is on this device.
    }
    if (res.statusCode == 401) {
      await TeacherAccount.forget();
      return null;
    }
    if (res.statusCode != 200) return saved;
    return TeacherAccount._keep({...jsonDecode(res.body) as Map<String, dynamic>, 'token': saved.token});
  }

  static Future<Map<String, dynamic>> backup(SavedClass c) => _live('GET', c.code, '/backup', teacherKey: c.teacherKey);

  static Future<SavedClass> restore(Map<String, dynamic> backup) async {
    final m = await _post('/classes/restore', backup, headers: await TeacherAccount.headers());
    final c = SavedClass('${m['code']}', '${m['title']}', '${m['teacherKey']}');
    await SavedClass.save(c);
    return c;
  }

  /// Excel file with everyone's attendance between two days.
  static Future<Uint8List> attendanceExcel(SavedClass c, DateTime from, DateTime to) async {
    String d(DateTime x) => x.toIso8601String().substring(0, 10);
    final tz = DateTime.now().timeZoneOffset.inMinutes;
    return (await _teacher('GET', c, '/attendance.xlsx?from=${d(from)}&to=${d(to)}&tz=$tz')).bodyBytes;
  }

  // ----- Class library (permanent materials) -----

  static Future<ClassLibrary> library(String code, {String? teacherKey, StudentLogin? student}) async {
    final base = await serverUrl();
    final res = await http.get(Uri.parse('$base/classes/${code.replaceAll(RegExp(r'\D'), '')}/library'), headers: {
      if (teacherKey != null) 'X-Teacher-Key': teacherKey,
      if (student != null) 'X-Student-Id': student.id,
      if (student != null) 'X-Password': student.password,
    }).timeout(const Duration(seconds: 15));
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 400) throw KinoraException(data['error']?.toString() ?? 'Could not load materials.');
    return ClassLibrary(
      '${data['title']}',
      [for (final m in data['items'] as List) LibraryItem.fromJson(m as Map<String, dynamic>, base)],
    );
  }

  static Future<void> addLibraryLink(String code, String teacherKey, String title, String url) async {
    final base = await serverUrl();
    final res = await http.post(Uri.parse('$base/classes/$code/library/links'),
        headers: {'Content-Type': 'application/json', 'X-Teacher-Key': teacherKey},
        body: jsonEncode({'title': title, 'url': url}));
    if (res.statusCode >= 400) throw KinoraException(jsonDecode(res.body)['error']?.toString() ?? 'Could not add link.');
  }

  static Future<void> addLibraryFile(String code, String teacherKey, String fileName, List<int> bytes, {String? title}) async {
    final base = await serverUrl();
    final res = await http
        .post(Uri.parse('$base/classes/$code/library/files'),
            headers: {
              'Content-Type': 'application/octet-stream',
              'X-Teacher-Key': teacherKey,
              'X-File-Name': Uri.encodeComponent(fileName),
              'X-Title': Uri.encodeComponent(title ?? ''),
            },
            body: bytes)
        .timeout(const Duration(minutes: 3));
    if (res.statusCode >= 400) throw KinoraException(jsonDecode(res.body)['error']?.toString() ?? 'Upload failed.');
  }

  static Future<void> deleteLibraryItem(String code, String teacherKey, String id) async {
    final base = await serverUrl();
    await http.delete(Uri.parse('$base/classes/$code/library/$id'), headers: {'X-Teacher-Key': teacherKey});
  }

  // ----- Student accounts (teacher) -----

  static Future<http.Response> _teacher(String method, SavedClass c, String path, [Object? body]) async {
    final base = await serverUrl();
    final req = http.Request(method, Uri.parse('$base/classes/${c.code}$path'))
      ..headers.addAll({'Content-Type': 'application/json', 'X-Teacher-Key': c.teacherKey});
    if (body != null) req.body = jsonEncode(body);
    final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 20)));
    if (res.statusCode >= 400) {
      throw KinoraException(jsonDecode(res.body)['error']?.toString() ?? 'Something went wrong.');
    }
    return res;
  }

  static Future<List<Student>> students(SavedClass c) async {
    final data = jsonDecode((await _teacher('GET', c, '/students')).body);
    return [for (final m in data['students'] as List) Student.fromJson(m)];
  }

  /// Returns the new students with their passwords (shown only once).
  static Future<List<Student>> addStudents(SavedClass c, List<String> names) async {
    final data = jsonDecode((await _teacher('POST', c, '/students', {'names': names})).body);
    return [for (final m in data['students'] as List) Student.fromJson(m)];
  }

  static Future<Student> resetPassword(SavedClass c, String id) async =>
      Student.fromJson(jsonDecode((await _teacher('POST', c, '/students/$id/reset')).body));

  static Future<void> setBlocked(SavedClass c, String id, bool blocked) =>
      _teacher('POST', c, '/students/$id/block', {'blocked': blocked});

  static Future<void> removeStudent(SavedClass c, String id) => _teacher('DELETE', c, '/students/$id');

  static Future<List<AttendanceRow>> attendance(SavedClass c, DateTime day) async {
    final d = '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    final tz = DateTime.now().timeZoneOffset.inMinutes;
    final data = jsonDecode((await _teacher('GET', c, '/attendance?day=$d&tz=$tz')).body);
    return [for (final m in data['students'] as List) AttendanceRow(m['id'], m['name'], m['present'] == true, DateTime.tryParse('${m['firstJoin']}')?.toLocal(),
        DateTime.tryParse('${m['lastLeft']}')?.toLocal(), (m['minutes'] as num?)?.toInt(), m['inClass'] == true)];
  }

  /// Makes a student a co-teacher, or a normal student again. Works during a class too.
  static Future<void> setCoTeacher(String code, String teacherKey, String id, bool on) =>
      _live('POST', code, '/students/$id/coteacher', teacherKey: teacherKey, body: {'on': on});

  // ----- Live class: waiting room, lock, breakout rooms -----

  static Future<Map<String, dynamic>> _live(String method, String code, String path,
      {String? teacherKey, String? studentId, String? password, String? name, Object? body}) async {
    final base = await serverUrl();
    final req = http.Request(method, Uri.parse('$base/classes/$code$path'))
      ..headers.addAll({
        'Content-Type': 'application/json',
        if (teacherKey != null) 'X-Teacher-Key': teacherKey,
        if (studentId != null) 'X-Student-Id': studentId,
        if (password != null) 'X-Password': password,
        if (name != null) 'X-Name': Uri.encodeComponent(name),
      });
    if (body != null) req.body = jsonEncode(body);
    final http.Response res;
    try {
      res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 15)));
    } catch (_) {
      throw KinoraException('Could not reach the class server. Check your internet.');
    }
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } on FormatException {
      // An older server answers unknown addresses with a web page.
      throw KinoraException('This feature needs the newest Kinora server. Please update the server.');
    }
    if (res.statusCode >= 400) throw KinoraException(data['error']?.toString() ?? 'Something went wrong.');
    return data;
  }

  static Future<Map<String, dynamic>> _liveAs(JoinInfo i, String method, String path, [Object? body]) =>
      _live(method, i.code, path, teacherKey: i.teacherKey, studentId: i.studentId, password: i.password, name: i.name, body: body);

  static Future<LiveInfo> live(JoinInfo i) async => LiveInfo.fromJson(await _liveAs(i, 'GET', '/live'));

  static Future<LiveInfo> setLive(JoinInfo i, {bool? waitingRoom, bool? locked}) async => LiveInfo.fromJson(await _liveAs(
      i, 'POST', '/live', {if (waitingRoom != null) 'waitingRoom': waitingRoom, if (locked != null) 'locked': locked}));

  /// Lets waiting students in; no [ids] means everyone.
  static Future<LiveInfo> admit(JoinInfo i, [List<String>? ids]) async =>
      LiveInfo.fromJson(await _liveAs(i, 'POST', '/admit', ids == null ? {'all': true} : {'ids': ids}));

  static Future<LiveInfo> removeFromClass(JoinInfo i, String studentId) async =>
      LiveInfo.fromJson(await _liveAs(i, 'POST', '/remove/$studentId'));

  static Future<void> endClass(JoinInfo i) => _liveAs(i, 'POST', '/end');

  static Future<LiveInfo> setBreakout(JoinInfo i, int rooms, Map<String, int> assign) async =>
      LiveInfo.fromJson(await _liveAs(i, 'POST', '/breakout', {'rooms': rooms, 'assign': assign}));

  static Future<void> closeBreakout(JoinInfo i) => _liveAs(i, 'DELETE', '/breakout');

  static Future<JoinInfo> joinBreakout(JoinInfo i, int room) async {
    final data = await _liveAs(i, 'POST', '/breakout/$room/join');
    return JoinInfo(
      teacherKey: i.teacherKey,
      studentId: i.studentId,
      password: i.password,
      url: data['url'],
      token: data['token'],
      title: data['title'],
      code: i.code,
      isTeacher: data['role'] == 'teacher',
      name: i.name,
      breakout: room,
    );
  }

  /// 'waiting', 'admitted' or 'denied'.
  static Future<String> waitingState(String ticket) async {
    final base = await serverUrl();
    final res = await http.get(Uri.parse('$base/waiting/$ticket')).timeout(const Duration(seconds: 15));
    return '${(jsonDecode(res.body) as Map)['state']}';
  }

  static Future<JoinInfo> join({required String code, String name = '', String? teacherKey, String? studentId, String? password}) async {
    final data = await _post('/join', {
      'code': code.replaceAll(RegExp(r'\D'), ''),
      'name': name,
      'teacherKey': teacherKey,
      'studentId': studentId?.trim(),
      'password': password?.trim(),
    });
    return JoinInfo(
      teacherKey: teacherKey,
      studentId: studentId?.trim(),
      password: password?.trim(),
      url: data['url'],
      token: data['token'],
      title: data['title'],
      code: data['room'],
      isTeacher: data['role'] == 'teacher',
      name: '${data['name'] ?? name}',
    );
  }
}

class KinoraException implements Exception {
  KinoraException(this.message);
  final String message;
  @override
  String toString() => trMessage(message);
}

/// The class uses a waiting room and the teacher has not let this student in yet.
class WaitingRoomException extends KinoraException {
  WaitingRoomException(this.title, this.ticket) : super('You are in the waiting room. The teacher will let you in soon.');
  final String title, ticket;
}

/// Server-side state of a running class (teacher and co-teachers only).
class LiveInfo {
  LiveInfo(this.waitingRoom, this.locked, this.waiting, this.breakoutRooms, this.breakoutAssign);
  final bool waitingRoom, locked;

  /// Waiting students: ID and name.
  final List<MapEntry<String, String>> waiting;

  /// 0 when no breakout rooms are open.
  final int breakoutRooms;

  /// Student ID to room number.
  final Map<String, int> breakoutAssign;

  static LiveInfo fromJson(Map<String, dynamic> m) {
    final b = m['breakout'] as Map?;
    return LiveInfo(
      m['waitingRoom'] == true,
      m['locked'] == true,
      [for (final w in m['waiting'] as List) MapEntry('${w['id']}', '${w['name']}')],
      (b?['rooms'] as num?)?.toInt() ?? 0,
      {for (final e in ((b?['assign'] ?? {}) as Map).entries) '${e.key}': (e.value as num).toInt()},
    );
  }
}

class JoinInfo {
  JoinInfo({this.teacherKey, this.studentId, this.password, required this.url, required this.token, required this.title, required this.code, required this.isTeacher, this.name = '', this.breakout});
  final String url, token, title, code;
  final bool isTeacher;
  final String? teacherKey;
  final String? studentId, password;
  final String name;

  /// Breakout room number, or null in the main class.
  final int? breakout;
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

/// Who is asking: the teacher (with the class key) or a student (with their login).
class ClassAccess {
  ClassAccess.teacher(SavedClass c)
      : code = c.code,
        teacherKey = c.teacherKey,
        student = null;
  ClassAccess.student(StudentLogin l)
      : code = l.code,
        teacherKey = null,
        student = l;
  final String code;
  final String? teacherKey;
  final StudentLogin? student;
  bool get isTeacher => teacherKey != null;
}

/// The teacher account logged in on this device.
class TeacherAccount {
  TeacherAccount(this.token, this.username, this.name);
  final String token, username, name;

  static Future<TeacherAccount?> load() async {
    final raw = (await SharedPreferences.getInstance()).getString('teacherAccount');
    if (raw == null) return null;
    final m = jsonDecode(raw) as Map;
    return TeacherAccount('${m['token']}', '${m['username']}', '${m['name'] ?? ''}');
  }

  static Future<Map<String, String>> headers() async {
    final a = await load();
    return {if (a != null) 'X-Teacher-Token': a.token};
  }

  static Future<void> forget() async => (await SharedPreferences.getInstance()).remove('teacherAccount');

  /// Saves the account and its classes on this device.
  static Future<TeacherAccount> _keep(Map<String, dynamic> m) async {
    final a = TeacherAccount('${m['token']}', '${m['username']}', '${m['name'] ?? ''}');
    await (await SharedPreferences.getInstance())
        .setString('teacherAccount', jsonEncode({'token': a.token, 'username': a.username, 'name': a.name}));
    final known = {for (final c in await SavedClass.load()) c.code};
    for (final c in m['classes'] as List) {
      if (!known.contains('${c['code']}')) await SavedClass.save(SavedClass('${c['code']}', '${c['title']}', '${c['teacherKey']}'));
    }
    return a;
  }
}

class SharedFile {
  SharedFile(this.name, this.url, this.size);
  final String name, url;
  final int size;
  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'size': size};
  static SharedFile fromJson(Map m) => SharedFile('${m['name']}', '${m['url']}', (m['size'] as num?)?.toInt() ?? 0);
}

class ClassLibrary {
  ClassLibrary(this.title, this.items);
  final String title;
  final List<LibraryItem> items;
}

class LibraryItem {
  LibraryItem(this.id, this.kind, this.title, this.url, this.size, this.addedAt);
  final String id, kind, title, url;
  final int size;
  final DateTime addedAt;

  static LibraryItem fromJson(Map<String, dynamic> m, String base) {
    final url = '${m['url']}';
    return LibraryItem('${m['id']}', '${m['kind']}', '${m['title']}', url.startsWith('/') ? '$base$url' : url,
        (m['size'] as num?)?.toInt() ?? 0, DateTime.tryParse('${m['addedAt']}') ?? DateTime.now());
  }
}

class Student {
  Student(this.id, this.name, this.blocked, this.password, this.coTeacher);
  final String id, name;
  final bool blocked, coTeacher;
  final String? password;
  static Student fromJson(dynamic m) => Student('${m['id']}', '${m['name']}', m['blocked'] == true, m['password'] as String?, m['coTeacher'] == true);
}

class AttendanceRow {
  AttendanceRow(this.id, this.name, this.present, this.firstJoin, this.lastLeft, this.minutes, this.inClass);
  final String id, name;
  final bool present, inClass;
  final DateTime? firstJoin, lastLeft;

  /// Time in class; null when it was not measured.
  final int? minutes;
}

/// A student's saved login on this device.
class StudentLogin {
  StudentLogin(this.code, this.id, this.password);
  final String code, id, password;

  static Future<StudentLogin?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('studentLogin');
    if (raw == null) return null;
    final m = jsonDecode(raw);
    return StudentLogin(m['code'], m['id'], m['password']);
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('studentLogin', jsonEncode({'code': code, 'id': id, 'password': password}));
  }

  static Future<void> clear() async => (await SharedPreferences.getInstance()).remove('studentLogin');
}
