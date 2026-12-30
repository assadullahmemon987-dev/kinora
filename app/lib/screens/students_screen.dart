import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/api.dart';
import '../services/i18n.dart';
import '../services/save_file.dart';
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
      tr('Kinora login for {0}\nClass: {1}\nJoin link: {2}\nClass code: {3}\nStudent ID: {4}\nPassword: {5}', [s.name, c.title, link, c.code, s.id, s.password]);

  Future<void> _showLogins(List<Student> list) async {
    final link = await inviteLink(c.code);
    if (!mounted) return;
    final all = list.map((s) => _loginText(s, link)).join('\n\n');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(list.length == 1 ? tr('Login for {0}', [list.first.name]) : tr('{0} student logins', [list.length])),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('Send each student their own login. Passwords are shown only now; '
                  'use Reset password if one is lost.')),
              const SizedBox(height: 12),
              SelectableText(all, style: const TextStyle(fontFamily: 'monospace')),
            ]),
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy),
            label: Text(tr('Copy all')),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: all));
              _snack(tr('Copied. Paste into WhatsApp or SMS to send.'));
            },
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Done'))),
        ],
      ),
    );
  }

  Future<void> _addStudents() async {
    final names = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Add students')),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: names,
            maxLines: 8,
            autofocus: true,
            decoration: InputDecoration(hintText: tr('One name per line\nAli Khan\nSara Ahmed')),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Add'))),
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

  Future<void> _excel() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026),
      lastDate: now,
      initialDateRange: DateTimeRange(start: DateTime(now.year, now.month), end: DateTime(now.year, now.month, now.day)),
      helpText: tr('First and last day'),
    );
    if (range == null) return;
    setState(() => _busy = true);
    try {
      final bytes = await KinoraApi.attendanceExcel(c, range.start, range.end);
      String d(DateTime x) => x.toIso8601String().substring(0, 10);
      final saved = await saveBytes('Attendance ${c.title} ${d(range.start)} to ${d(range.end)}.xlsx', bytes);
      if (saved) _snack(tr('Attendance saved.'));
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(c.title),
          bottom: TabBar(tabs: [Tab(text: tr('Students')), Tab(text: tr('Attendance'))]),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _busy ? null : _addStudents,
          icon: const Icon(Icons.person_add),
          label: Text(tr('Add students')),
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
        title: Text(tr('{0} students', [list.length])),
        subtitle: Text(tr('Only these students can join. Each login works on one device at a time.')),
      ),
      for (final s in list)
        ListTile(
          leading: CircleAvatar(
            backgroundColor: s.blocked ? Colors.grey : KinoraColors.teal,
            foregroundColor: Colors.white,
            child: Text(s.name.isEmpty ? '?' : s.name[0].toUpperCase()),
          ),
          title: Text(s.name, style: TextStyle(decoration: s.blocked ? TextDecoration.lineThrough : null)),
          subtitle: Text(tr('ID {0}{1}{2}', [s.id, s.coTeacher ? ' · ${tr('Co-teacher')}' : '', s.blocked ? ' · ${tr('Blocked')}' : ''])),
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
              PopupMenuItem(value: 'reset', child: Text(tr('Reset password'))),
              PopupMenuItem(value: 'co', child: Text(s.coTeacher ? tr('Stop being co-teacher') : tr('Make co-teacher'))),
              PopupMenuItem(value: 'block', child: Text(s.blocked ? tr('Unblock') : tr('Block'))),
              PopupMenuItem(value: 'remove', child: Text(tr('Remove from class'))),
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
        subtitle: Text(tr('{0} of {1} present', [present, rows.length])),
        trailing: TextButton(onPressed: _pickDay, child: Text(tr('Change date'))),
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 16, bottom: 8),
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _excel,
            icon: const Icon(Icons.table_view),
            label: Text(tr('Save as Excel')),
          ),
        ),
      ),
      for (final r in rows)
        ListTile(
          leading: Icon(r.present ? Icons.check_circle : Icons.cancel, color: r.present ? Colors.green : KinoraColors.coral),
          title: Text(r.name),
          subtitle: Text(r.present && r.firstJoin != null
              ? [
                  tr('Joined at {0}', [formatTime(r.firstJoin!)]),
                  if (r.inClass) tr('In class now') else if (r.lastLeft != null) tr('Left at {0}', [formatTime(r.lastLeft!)]),
                ].join(' · ')
              : tr('Absent')),
          trailing: r.minutes == null ? null : Text(tr('{0} min', [r.minutes]), style: Theme.of(context).textTheme.titleMedium),
        ),
    ]);
  }
}
