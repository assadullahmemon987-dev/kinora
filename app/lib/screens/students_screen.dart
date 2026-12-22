import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api.dart';
import '../theme.dart';
import '../widgets/invite.dart';

/// Teacher: manage the class's student accounts and see attendance.
class StudentsScreen extends StatefulWidget {
  const StudentsScreen({super.key, required this.cls});
  final SavedClass cls;
  @override
  State<StudentsScreen> createState() => _StudentsScreenState();
}

class _StudentsScreenState extends State<StudentsScreen> {
  List<Student>? _students;
  List<AttendanceRow>? _attendance;
  DateTime _day = DateTime.now();
  String? _error;
  bool _busy = false;

  SavedClass get c => widget.cls;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final st = await KinoraApi.students(c);
      final at = await KinoraApi.attendance(c, _day);
      setState(() {
        _students = st;
        _attendance = at;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _run(Future<void> Function() task) async {
    setState(() => _busy = true);
    try {
      await task();
      await _load();
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  String _loginText(Student s, String link) =>
      'Kinora login for ${s.name}\nClass: ${c.title}\nJoin link: $link\nClass code: ${c.code}\nStudent ID: ${s.id}\nPassword: ${s.password}';

  Future<void> _showLogins(List<Student> list) async {
    final link = await inviteLink(c.code);
    if (!mounted) return;
    final all = list.map((s) => _loginText(s, link)).join('\n\n');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(list.length == 1 ? 'Login for ${list.first.name}' : '${list.length} student logins'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Send each student their own login. Passwords are shown only now; '
                  'use Reset password if one is lost.'),
              const SizedBox(height: 12),
              SelectableText(all, style: const TextStyle(fontFamily: 'monospace')),
            ]),
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copy all'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: all));
              _snack('Copied. Paste into WhatsApp or SMS to send.');
            },
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
        ],
      ),
    );
  }

  Future<void> _addStudents() async {
    final names = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add students'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: names,
            maxLines: 8,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'One name per line\nAli Khan\nSara Ahmed'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
        ],
      ),
    );
    if (ok != true) return;
    final list = names.text.split('\n').map((n) => n.trim()).where((n) => n.isNotEmpty).toList();
    if (list.isEmpty) return;
    List<Student> created = [];
    await _run(() async => created = await KinoraApi.addStudents(c, list));
    if (created.isNotEmpty && mounted) await _showLogins(created);
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2026), lastDate: DateTime.now());
    if (d == null) return;
    setState(() => _day = d);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(c.title),
          bottom: const TabBar(tabs: [Tab(text: 'Students'), Tab(text: 'Attendance')]),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _busy ? null : _addStudents,
          icon: const Icon(Icons.person_add),
          label: const Text('Add students'),
        ),
        body: _error != null
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
            : _students == null
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(children: [_studentsTab(), _attendanceTab()]),
      ),
    );
  }

  Widget _studentsTab() {
    final list = _students!;
    return ListView(padding: const EdgeInsets.only(bottom: 90), children: [
      if (_busy) const LinearProgressIndicator(),
      ListTile(
        title: Text('${list.length} students'),
        subtitle: const Text('Only these students can join. Each login works on one device at a time.'),
      ),
      for (final s in list)
        ListTile(
          leading: CircleAvatar(
            backgroundColor: s.blocked ? Colors.grey : KinoraColors.teal,
            foregroundColor: Colors.white,
            child: Text(s.name.isEmpty ? '?' : s.name[0].toUpperCase()),
          ),
          title: Text(s.name, style: TextStyle(decoration: s.blocked ? TextDecoration.lineThrough : null)),
          subtitle: Text('ID ${s.id}${s.coTeacher ? ' · Co-teacher' : ''}${s.blocked ? ' · Blocked' : ''}'),
          trailing: PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'reset':
                  Student? r;
                  await _run(() async => r = await KinoraApi.resetPassword(c, s.id));
                  if (r != null && mounted) await _showLogins([r!]);
                case 'block':
                  await _run(() => KinoraApi.setBlocked(c, s.id, !s.blocked));
                case 'co':
                  await _run(() => KinoraApi.setCoTeacher(c.code, c.teacherKey, s.id, !s.coTeacher));
                case 'remove':
                  await _run(() => KinoraApi.removeStudent(c, s.id));
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'reset', child: Text('Reset password')),
              PopupMenuItem(value: 'co', child: Text(s.coTeacher ? 'Stop being co-teacher' : 'Make co-teacher')),
              PopupMenuItem(value: 'block', child: Text(s.blocked ? 'Unblock' : 'Block')),
              const PopupMenuItem(value: 'remove', child: Text('Remove from class')),
            ],
          ),
        ),
    ]);
  }

  Widget _attendanceTab() {
    final rows = _attendance ?? [];
    final present = rows.where((r) => r.present).length;
    return ListView(padding: const EdgeInsets.only(bottom: 90), children: [
      ListTile(
        leading: const Icon(Icons.calendar_today),
        title: Text('${_day.day}/${_day.month}/${_day.year}'),
        subtitle: Text('$present of ${rows.length} present'),
        trailing: TextButton(onPressed: _pickDay, child: const Text('Change date')),
      ),
      for (final r in rows)
        ListTile(
          leading: Icon(r.present ? Icons.check_circle : Icons.cancel, color: r.present ? Colors.green : KinoraColors.coral),
          title: Text(r.name),
          subtitle: Text(r.present && r.firstJoin != null
              ? 'Joined at ${r.firstJoin!.hour.toString().padLeft(2, '0')}:${r.firstJoin!.minute.toString().padLeft(2, '0')}'
              : 'Absent'),
        ),
    ]);
  }
}
