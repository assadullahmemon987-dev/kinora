import 'package:flutter/material.dart';
import '../services/api.dart';
import '../services/backup.dart';
import '../services/i18n.dart';
import '../services/reminders.dart';
import '../services/school.dart';
import '../theme.dart';
import 'classroom_screen.dart';
import 'homework_screen.dart';
import 'library_screen.dart';
import 'schedule_screen.dart';
import 'students_screen.dart';
import 'teacher_account_screen.dart';
import 'waiting_screen.dart';
import '../widgets/invite.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _teacherName = TextEditingController();
  final _code = TextEditingController();
  final _studentId = TextEditingController();
  final _password = TextEditingController();
  List<SavedClass> _myClasses = [];
  bool _busy = false;
  bool _hidePassword = true;
  TeacherAccount? _account;

  /// Start of the next class, by class code.
  Map<String, DateTime> _next = {};

  @override
  void initState() {
    super.initState();
    _refresh();
    appLanguage.addListener(Reminders.sync); // Reminders are written in the chosen language.
    // Opened from an invite link (web): ?class=123456789 fills in the code.
    final linkCode = Uri.base.queryParameters['class']?.replaceAll(RegExp(r'\D'), '') ?? '';
    StudentLogin.load().then((l) {
      if (l != null && (linkCode.isEmpty || linkCode == l.code)) {
        _code.text = l.code;
        _studentId.text = l.id;
        _password.text = l.password;
      }
      if (linkCode.length == 9) _code.text = linkCode;
    });
  }

  @override
  void dispose() {
    appLanguage.removeListener(Reminders.sync);
    for (final c in [_teacherName, _code, _studentId, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Shows what is saved here at once, then brings classes from the teacher account and the timetables.
  Future<void> _refresh() async {
    Future<void> show() async {
      final (classes, account) = (await SavedClass.load(), await TeacherAccount.load());
      if (!mounted) return;
      setState(() {
        _myClasses = classes;
        _account = account;
        if (account != null && _teacherName.text.isEmpty) _teacherName.text = account.name;
      });
    }

    await show();
    try {
      if (await KinoraApi.refreshAccount() != null) await show();
    } catch (_) {
      // Offline, or a server from before teacher accounts.
    }
    await _loadNext();
    await Reminders.sync();
    await autoBackup(_myClasses);
  }

  Future<void> _loadNext() async {
    final student = await StudentLogin.load();
    final next = <String, DateTime>{};
    for (final a in [for (final c in _myClasses) ClassAccess.teacher(c), if (student != null) ClassAccess.student(student)]) {
      try {
        final n = nextClass((await KinoraApi.schedule(a)).items, DateTime.now());
        if (n != null) next[a.code] = n.start.toLocal();
      } catch (_) {
        // The buttons still work without it.
      }
    }
    if (mounted) setState(() => _next = next);
  }

  Widget _nextLine(String code) {
    final at = _next[code];
    if (at == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(children: [
        const Icon(Icons.event_available, size: 18, color: KinoraColors.tealLight),
        const SizedBox(width: 6),
        Flexible(
          child: Text(at.isAfter(DateTime.now()) ? tr('Next class: {0}', [formatDayTime(at)]) : tr('Class time is now'),
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    await _refresh();
  }

  /// Opens a student page after checking that the login is filled in.
  Future<void> _studentPage(Widget Function(StudentLogin) page) async {
    final l = _login;
    if (l.code.length != 9 || l.id.isEmpty || l.password.isEmpty) {
      return _snack(tr('Enter your class code, student ID and password first.'));
    }
    await _push(page(l));
  }

  StudentLogin get _login => StudentLogin(_code.text.replaceAll(RegExp(r'\D'), ''), _studentId.text.trim(), _password.text.trim());

  Future<void> _open(Future<JoinInfo> Function() join) async {
    setState(() => _busy = true);
    try {
      JoinInfo info;
      try {
        info = await join();
      } on WaitingRoomException catch (w) {
        if (!mounted) return;
        final admitted = await Navigator.of(context)
            .push<bool>(MaterialPageRoute(builder: (_) => WaitingScreen(title: w.title, ticket: w.ticket)));
        if (admitted == null) return; // The student stopped waiting.
        if (!admitted) return _snack(tr('The teacher did not let you in. Please contact your teacher.'));
        info = await join();
      }
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ClassroomScreen(info: info)));
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _studentJoin() async {
    final l = _login;
    if (l.code.length != 9 || l.id.isEmpty || l.password.isEmpty) {
      return _snack(tr('Enter the class code, your student ID and password from your teacher.'));
    }
    await _open(() async {
      final info = await KinoraApi.join(code: l.code, studentId: l.id, password: l.password);
      await l.save();
      return info;
    });
  }

  Future<void> _teacherStart(SavedClass c) async {
    if (_teacherName.text.trim().isEmpty) return _snack(tr('Please enter your name first.'));
    await _open(() => KinoraApi.join(code: c.code, name: _teacherName.text, teacherKey: c.teacherKey));
  }

  Future<void> _newClass() async {
    final title = await _ask(tr('Create a class'), tr('Class name, e.g. Grade 9 Maths'));
    if (title == null || title.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final c = await KinoraApi.createClass(title.trim());
      final list = await SavedClass.load();
      setState(() => _myClasses = list);
      if (!mounted) return;
      _snack(tr('Class created. Next, add your students so they get an ID and password.'));
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentsScreen(cls: c)));
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settings() async {
    final current = await KinoraApi.serverUrl();
    final url = await _ask(tr('Server address'), 'https://api.your-school.duckdns.org',
        initial: current);
    if (url != null && url.trim().isNotEmpty) await KinoraApi.setServerUrl(url);
  }

  Future<String?> _ask(String title, String hint, {String initial = ''}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('OK'))),
        ],
      ),
    );
  }

  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Row(children: [_Logo(), SizedBox(width: 10), Text('Kinora')]),
          actions: [const LanguageButton(), IconButton(onPressed: _settings, icon: const Icon(Icons.settings_outlined), tooltip: tr('Settings'))],
          bottom: TabBar(tabs: [
            Tab(icon: Icon(Icons.person), text: tr('I am a student')),
            Tab(icon: Icon(Icons.school), text: tr('I am a teacher')),
          ]),
        ),
        body: TabBarView(children: [
          // ---------- Student ----------
          _page([
            Text(tr('Join your class'), style: text.headlineSmall),
            const SizedBox(height: 4),
            Text(tr('Use the class code, student ID and password your teacher gave you.')),
            const SizedBox(height: 20),
            TextField(controller: _code, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Class code (9 digits)'))),
            const SizedBox(height: 14),
            TextField(controller: _studentId, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Student ID'))),
            const SizedBox(height: 14),
            TextField(
              controller: _password,
              obscureText: _hidePassword,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: tr('Password'),
                suffixIcon: IconButton(
                  icon: Icon(_hidePassword ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _hidePassword = !_hidePassword),
                ),
              ),
            ),
            const SizedBox(height: 18),
            _nextLine(_login.code),
            const SizedBox(height: 8),
            FilledButton.icon(onPressed: _busy ? null : _studentJoin, icon: const Icon(Icons.login), label: Text(tr('Join class'))),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
              OutlinedButton.icon(
                onPressed: () => _studentPage((l) => HomeworkScreen(access: ClassAccess.student(l))),
                icon: const Icon(Icons.assignment_outlined),
                label: Text(tr('Homework')),
              ),
              OutlinedButton.icon(
                onPressed: () => _studentPage((l) => ScheduleScreen(access: ClassAccess.student(l))),
                icon: const Icon(Icons.calendar_month),
                label: Text(tr('Timetable')),
              ),
              OutlinedButton.icon(
                onPressed: () => _studentPage((l) => LibraryScreen(code: l.code, student: l)),
                icon: const Icon(Icons.folder_open),
                label: Text(tr('Class materials')),
              ),
            ]),
          ]),
          // ---------- Teacher ----------
          _page([
            Card(
              color: _account == null ? KinoraColors.coral.withValues(alpha: 0.15) : null,
              child: ListTile(
                leading: Icon(_account == null ? Icons.shield_outlined : Icons.verified_user_outlined),
                title: Text(_account == null ? tr('Keep your classes safe') : tr('Logged in as {0}', [_account!.username])),
                subtitle: Text(_account == null
                    ? tr('Make a teacher account to open your classes on any phone or PC. Without it, they are only on this device.')
                    : tr('Teacher account and backups')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _push(const TeacherAccountScreen()),
              ),
            ),
            const SizedBox(height: 16),
            TextField(controller: _teacherName, decoration: InputDecoration(labelText: tr('Your name (shown to students)'))),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _newClass,
              style: FilledButton.styleFrom(backgroundColor: KinoraColors.coral),
              icon: const Icon(Icons.add),
              label: Text(tr('Create a new class')),
            ),
            const SizedBox(height: 24),
            Text(tr('My classes'), style: text.titleMedium),
            if (_myClasses.isEmpty)
              Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text(tr('No classes yet. Create one to get started.'))),
            for (final c in _myClasses)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.title, style: text.titleMedium),
                    Text(tr('Class code {0} {1} {2}', [c.code.substring(0, 3), c.code.substring(3, 6), c.code.substring(6)])),
                    _nextLine(c.code),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _teacherStart(c),
                        style: FilledButton.styleFrom(backgroundColor: KinoraColors.coral),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(tr('Start class')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _push(ScheduleScreen(access: ClassAccess.teacher(c))),
                        icon: const Icon(Icons.calendar_month),
                        label: Text(tr('Timetable')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _push(HomeworkScreen(access: ClassAccess.teacher(c))),
                        icon: const Icon(Icons.assignment_outlined),
                        label: Text(tr('Homework')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => showInviteDialog(context, c.title, c.code),
                        icon: const Icon(Icons.share),
                        label: Text(tr('Invite link')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentsScreen(cls: c))),
                        icon: const Icon(Icons.groups),
                        label: Text(tr('Students & attendance')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => LibraryScreen(code: c.code, teacherKey: c.teacherKey))),
                        icon: const Icon(Icons.folder_open),
                        label: Text(tr('Materials')),
                      ),
                    ]),
                  ]),
                ),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _page(List<Widget> children) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(padding: const EdgeInsets.all(24), children: children),
        ),
      );
}

class _Logo extends StatelessWidget {
  const _Logo();
  @override
  Widget build(BuildContext context) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(color: KinoraColors.coral, borderRadius: BorderRadius.circular(9)),
        alignment: Alignment.center,
        child: const Text('K', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      );
}
