import 'package:flutter/material.dart';
import '../services/api.dart';
import '../theme.dart';
import 'classroom_screen.dart';
import 'library_screen.dart';
import 'students_screen.dart';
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

  @override
  void initState() {
    super.initState();
    SavedClass.load().then((c) => setState(() => _myClasses = c));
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
        if (!admitted) return _snack('The teacher did not let you in. Please contact your teacher.');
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
      return _snack('Enter the class code, your student ID and password from your teacher.');
    }
    await _open(() async {
      final info = await KinoraApi.join(code: l.code, studentId: l.id, password: l.password);
      await l.save();
      return info;
    });
  }

  Future<void> _teacherStart(SavedClass c) async {
    if (_teacherName.text.trim().isEmpty) return _snack('Please enter your name first.');
    await _open(() => KinoraApi.join(code: c.code, name: _teacherName.text, teacherKey: c.teacherKey));
  }

  Future<void> _newClass() async {
    final title = await _ask('Create a class', 'Class name, e.g. Grade 9 Maths');
    if (title == null || title.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final c = await KinoraApi.createClass(title.trim());
      final list = await SavedClass.load();
      setState(() => _myClasses = list);
      if (!mounted) return;
      _snack('Class created. Next, add your students so they get an ID and password.');
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentsScreen(cls: c)));
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settings() async {
    final current = await KinoraApi.serverUrl();
    final url = await _ask('Server address', 'https://api.your-school.duckdns.org',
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
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('OK')),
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
          actions: [IconButton(onPressed: _settings, icon: const Icon(Icons.settings_outlined), tooltip: 'Settings')],
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.person), text: 'I am a student'),
            Tab(icon: Icon(Icons.school), text: 'I am a teacher'),
          ]),
        ),
        body: TabBarView(children: [
          // ---------- Student ----------
          _page([
            Text('Join your class', style: text.headlineSmall),
            const SizedBox(height: 4),
            const Text('Use the class code, student ID and password your teacher gave you.'),
            const SizedBox(height: 20),
            TextField(controller: _code, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Class code (9 digits)')),
            const SizedBox(height: 14),
            TextField(controller: _studentId, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Student ID')),
            const SizedBox(height: 14),
            TextField(
              controller: _password,
              obscureText: _hidePassword,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Password',
                suffixIcon: IconButton(
                  icon: Icon(_hidePassword ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _hidePassword = !_hidePassword),
                ),
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(onPressed: _busy ? null : _studentJoin, icon: const Icon(Icons.login), label: const Text('Join class')),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                final l = _login;
                if (l.code.length != 9 || l.id.isEmpty) return _snack('Enter your class code, student ID and password first.');
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => LibraryScreen(code: l.code, student: l)));
              },
              icon: const Icon(Icons.folder_open),
              label: const Text('Class materials'),
            ),
          ]),
          // ---------- Teacher ----------
          _page([
            TextField(controller: _teacherName, decoration: const InputDecoration(labelText: 'Your name (shown to students)')),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _newClass,
              style: FilledButton.styleFrom(backgroundColor: KinoraColors.coral),
              icon: const Icon(Icons.add),
              label: const Text('Create a new class'),
            ),
            const SizedBox(height: 24),
            Text('My classes', style: text.titleMedium),
            if (_myClasses.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('No classes yet. Create one to get started.')),
            for (final c in _myClasses)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.title, style: text.titleMedium),
                    Text('Class code ${c.code.substring(0, 3)} ${c.code.substring(3, 6)} ${c.code.substring(6)}'),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _teacherStart(c),
                        style: FilledButton.styleFrom(backgroundColor: KinoraColors.coral),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Start class'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => showInviteDialog(context, c.title, c.code),
                        icon: const Icon(Icons.share),
                        label: const Text('Invite link'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StudentsScreen(cls: c))),
                        icon: const Icon(Icons.groups),
                        label: const Text('Students & attendance'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.of(context)
                            .push(MaterialPageRoute(builder: (_) => LibraryScreen(code: c.code, teacherKey: c.teacherKey))),
                        icon: const Icon(Icons.folder_open),
                        label: const Text('Materials'),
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
