import 'package:flutter/material.dart';
import '../services/api.dart';
import '../theme.dart';
import 'classroom_screen.dart';
import 'library_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _name = TextEditingController();
  final _code = TextEditingController();
  List<SavedClass> _myClasses = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    SavedClass.load().then((c) => setState(() => _myClasses = c));
  }

  Future<void> _join({required String code, String? teacherKey}) async {
    if (_name.text.trim().isEmpty) {
      _snack('Please enter your name first.');
      return;
    }
    setState(() => _busy = true);
    try {
      final info = await KinoraApi.join(code: code, name: _name.text, teacherKey: teacherKey);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ClassroomScreen(info: info)));
    } catch (e) {
      _snack(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newClass() async {
    final title = await _ask('New class', 'Class name, e.g. Grade 9 Maths');
    if (title == null || title.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      await KinoraApi.createClass(title.trim());
      final list = await SavedClass.load();
      setState(() => _myClasses = list);
    } catch (e) {
      _snack(e.toString());
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _settings() async {
    final current = await KinoraApi.serverUrl();
    final url = await _ask('Server address', 'https://api.your-school.duckdns.org', initial: current);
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
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Row(children: [_Logo(), SizedBox(width: 10), Text('Kinora')]),
        actions: [IconButton(onPressed: _settings, icon: const Icon(Icons.settings_outlined), tooltip: 'Settings')],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text('Live classes, simply.', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 24),
              TextField(controller: _name, decoration: const InputDecoration(labelText: 'Your name')),
              const SizedBox(height: 24),
              Card(
                color: KinoraColors.coral.withValues(alpha: 0.12),
                child: ListTile(
                  leading: const Icon(Icons.school, color: KinoraColors.coral),
                  title: const Text('I am a teacher'),
                  subtitle: const Text('Create a class to get a code for your students'),
                  trailing: FilledButton(
                    onPressed: _busy ? null : _newClass,
                    style: FilledButton.styleFrom(backgroundColor: KinoraColors.coral),
                    child: const Text('Create class'),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text('I am a student', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              const SizedBox(height: 16),
              TextField(
                controller: _code,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Class code (9 digits)'),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : () => _join(code: _code.text),
                icon: const Icon(Icons.login),
                label: const Text('Join class'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  final code = _code.text.replaceAll(RegExp(r'\D'), '');
                  if (code.length != 9) return _snack('Enter the 9-digit class code first.');
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => LibraryScreen(code: code)));
                },
                icon: const Icon(Icons.folder_open),
                label: const Text('Class materials'),
              ),
              const SizedBox(height: 36),
              Row(children: [
                Text('My classes', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                TextButton.icon(onPressed: _busy ? null : _newClass, icon: const Icon(Icons.add), label: const Text('New class')),
              ]),
              if (_myClasses.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text('Create a class to get a code you can share with students.',
                      style: TextStyle(color: scheme.onSurfaceVariant)),
                ),
              for (final c in _myClasses)
                Card(
                  child: ListTile(
                    title: Text(c.title),
                    subtitle: Text('Code ${c.code.substring(0, 3)} ${c.code.substring(3, 6)} ${c.code.substring(6)}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: 'Class materials',
                        icon: const Icon(Icons.folder_open),
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => LibraryScreen(code: c.code, teacherKey: c.teacherKey))),
                      ),
                      FilledButton(
                        onPressed: _busy ? null : () => _join(code: c.code, teacherKey: c.teacherKey),
                        style: FilledButton.styleFrom(backgroundColor: KinoraColors.coral),
                        child: const Text('Start'),
                      ),
                    ]),
                    onLongPress: () async {
                      await SavedClass.remove(c.code);
                      final list = await SavedClass.load();
                      setState(() => _myClasses = list);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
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
