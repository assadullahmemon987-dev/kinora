import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../platform.dart';
import '../services/api.dart';
import '../services/backup.dart';
import '../services/i18n.dart';
import '../services/save_file.dart';
import '../theme.dart';

/// Teacher account (open your classes on any device) and backups.
class TeacherAccountScreen extends StatefulWidget {
  const TeacherAccountScreen({super.key});
  @override
  State<TeacherAccountScreen> createState() => _TeacherAccountScreenState();
}

class _TeacherAccountScreenState extends State<TeacherAccountScreen> {
  final _username = TextEditingController(), _password = TextEditingController(), _name = TextEditingController();
  TeacherAccount? _account;
  List<SavedClass> _classes = [];
  bool _new = true, _hide = true, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (a, c) = (await TeacherAccount.load(), await SavedClass.load());
    if (!mounted) return;
    setState(() {
      _account = a;
      _classes = c;
    });
  }

  @override
  void dispose() {
    for (final c in [_username, _password, _name]) {
      c.dispose();
    }
    super.dispose();
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _run(Future<String?> Function() task) async {
    setState(() => _busy = true);
    try {
      final done = await task();
      await _load();
      if (done != null && mounted) _snack(done);
    } catch (e) {
      if (mounted) _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enter() => _run(() async {
        _new
            ? await KinoraApi.teacherSignUp(_username.text, _password.text, _name.text)
            : await KinoraApi.teacherLogIn(_username.text, _password.text);
        _password.clear();
        return _new ? tr('Account made. Write down your username and password.') : tr('Your classes are now on this device.');
      });

  Future<void> _changePassword() async {
    final c = TextEditingController();
    final p = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('New password')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Your other devices are logged out and need the new password.')),
          const SizedBox(height: 12),
          TextField(controller: c, autofocus: true, decoration: InputDecoration(labelText: tr('At least 8 characters'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(tr('Save'))),
        ],
      ),
    );
    if (p == null) return;
    await _run(() async {
      await KinoraApi.teacherPassword(p);
      return tr('Password changed.');
    });
  }

  Future<void> _logOut() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Log out on this device?')),
        content: Text(tr('Your classes leave this device. They come back when you log in again.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Log out'))),
        ],
      ),
    );
    if (yes != true) return;
    await _run(() async {
      // Only classes that are surely in the account leave this device.
      final kept = await KinoraApi.accountClasses();
      await KinoraApi.teacherLogOut();
      await TeacherAccount.forget();
      for (final code in kept) {
        await SavedClass.remove(code);
      }
      return null;
    });
  }

  Future<void> _backup() => _run(() async {
        final d = DateTime.now().toIso8601String().substring(0, 10);
        return await saveBytes('Kinora backup $d.json', await backupFile(_classes)) ? tr('Backup saved. Keep it private: it can open your classes.') : null;
      });

  Future<void> _restore() async {
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['json']);
    if (picked.isEmpty || !mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Restore this backup?')),
        content: Text(tr('Its classes go back to how they were on the day of the backup. Anything added after that day is lost.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Restore'))),
        ],
      ),
    );
    if (yes != true) return;
    await _run(() async => tr('Classes restored: {0}', [await restoreFile(await picked.first.readAsBytes())]));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Teacher account'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(padding: const EdgeInsets.all(24), children: [
            if (_busy) const LinearProgressIndicator(),
            if (_account == null) ..._form(text) else ..._loggedIn(text),
            const Divider(height: 48),
            Text(tr('Backup'), style: text.titleLarge),
            const SizedBox(height: 8),
            Text(tr('A backup file holds your students, attendance, timetable, homework and marks. Uploaded files are not in it.')),
            if (isWindowsApp) Text(tr('This PC also saves one by itself every day, in Documents, "Kinora backups".')),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(onPressed: _busy || _classes.isEmpty ? null : _backup, icon: const Icon(Icons.download), label: Text(tr('Save backup'))),
              OutlinedButton.icon(
                  onPressed: _busy || _account == null ? null : _restore, icon: const Icon(Icons.restore), label: Text(tr('Restore a backup'))),
            ]),
            if (_account == null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr('Log in first to restore a backup.'))),
          ]),
        ),
      ),
    );
  }

  List<Widget> _form(TextTheme text) => [
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: true, label: Text(tr('New account'))),
            ButtonSegment(value: false, label: Text(tr('Log in'))),
          ],
          selected: {_new},
          onSelectionChanged: (v) => setState(() => _new = v.first),
        ),
        const SizedBox(height: 16),
        Text(_new
            ? tr('The classes on this device go into your account. Then log in on any phone or PC to teach from there.')
            : tr('Log in to bring your classes to this device.')),
        const SizedBox(height: 16),
        if (_new) ...[
          TextField(controller: _name, decoration: InputDecoration(labelText: tr('Your name (shown to students)'))),
          const SizedBox(height: 14),
        ],
        TextField(controller: _username, autocorrect: false, decoration: InputDecoration(labelText: tr('Username'))),
        const SizedBox(height: 14),
        TextField(
          controller: _password,
          obscureText: _hide,
          onSubmitted: (_) => _enter(),
          decoration: InputDecoration(
            labelText: _new ? tr('Password (at least 8 characters)') : tr('Password'),
            suffixIcon: IconButton(icon: Icon(_hide ? Icons.visibility : Icons.visibility_off), onPressed: () => setState(() => _hide = !_hide)),
          ),
        ),
        const SizedBox(height: 18),
        FilledButton(onPressed: _busy ? null : _enter, child: Text(_new ? tr('Make account') : tr('Log in'))),
      ];

  List<Widget> _loggedIn(TextTheme text) => [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const CircleAvatar(backgroundColor: KinoraColors.teal, foregroundColor: Colors.white, child: Icon(Icons.person)),
          title: Text(_account!.username, style: text.titleLarge),
          subtitle: Text(tr('Classes in your account: {0}', [_classes.length])),
        ),
        const SizedBox(height: 8),
        Text(tr('If you forget your password, set a new one here on a device that is still logged in.')),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(onPressed: _busy ? null : _changePassword, child: Text(tr('Change password'))),
          OutlinedButton(onPressed: _busy ? null : _logOut, child: Text(tr('Log out'))),
        ]),
      ];
}
