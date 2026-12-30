import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api.dart';
import '../services/i18n.dart';
import '../services/school.dart';
import '../theme.dart';
import '../widgets/image_viewer.dart';

const _fileTypes = ['pdf', 'ppt', 'pptx', 'doc', 'docx', 'xls', 'xlsx', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'txt', 'mp3', 'm4a'];

/// 7 instead of 7.0, but 7.5 stays.
String _mark(num? n) => n == null ? '' : (n == n.roundToDouble() ? '${n.toInt()}' : '$n');

/// Marks typed on a phone may use a comma or Urdu digits.
num? _parseMark(String s) {
  const urduDigits = '۰۱۲۳۴۵۶۷۸۹', arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  final t = s.trim().split('').map((c) {
    final i = urduDigits.contains(c) ? urduDigits.indexOf(c) : arabicDigits.indexOf(c);
    return i >= 0 ? '$i' : (c == ',' ? '.' : c);
  }).join();
  return num.tryParse(t);
}

/// Homework of one class: the list, and the way into each piece.
class HomeworkScreen extends StatefulWidget {
  const HomeworkScreen({super.key, required this.access});
  final ClassAccess access;
  @override
  State<HomeworkScreen> createState() => _HomeworkScreenState();
}

class _HomeworkScreenState extends State<HomeworkScreen> {
  List<Homework>? _items;
  String? _error;

  bool get _teacher => widget.access.isTeacher;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await KinoraApi.homework(widget.access);
      if (!mounted) return;
      setState(() {
        _items = l;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _open(String id) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _HomeworkPage(access: widget.access, id: id, items: _items!)));
    await _load();
  }

  Future<void> _new() async {
    final id = await showDialog<String>(context: context, builder: (_) => _NewHomework(access: widget.access));
    if (id == null) return;
    await _load();
    if (mounted && (_items?.any((h) => h.id == id) ?? false)) await _open(id);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Homework'))),
        floatingActionButton:
            _teacher ? FloatingActionButton.extended(onPressed: _new, icon: const Icon(Icons.add), label: Text(tr('New homework'))) : null,
        body: _error != null
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
            : _items == null
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 640),
                        child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
                          if (_items!.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                  _teacher
                                      ? tr('Give homework with a last date. Students hand in text, photos or files, and you mark them here.')
                                      : tr('No homework yet.'),
                                  textAlign: TextAlign.center),
                            ),
                          for (final h in _items!)
                            Card(
                              child: ListTile(
                                title: Text(h.title),
                                subtitle: Text(h.due == null ? tr('No last date') : tr('Hand in by {0}', [formatDayTime(h.due!)])),
                                trailing: _teacher
                                    ? Text(tr('{0} of {1} handed in', [h.work.where((w) => w.at != null).length, h.work.length]))
                                    : _Status(h, h.mine),
                                onTap: () => _open(h.id),
                              ),
                            ),
                        ]),
                      ),
                    ),
                  ),
      );
}

/// Not handed in, handed in, late or the mark.
class _Status extends StatelessWidget {
  const _Status(this.h, this.w);
  final Homework h;
  final Work? w;
  @override
  Widget build(BuildContext context) {
    final w = this.w;
    final (text, color) = w?.at == null
        ? (h.due != null && h.due!.isBefore(DateTime.now()) ? (tr('Missing'), KinoraColors.coral) : (tr('To do'), KinoraColors.coral))
        : w!.marked
            ? (w.mark == null ? tr('Checked') : '${_mark(w.mark)}${h.maxMark == null ? '' : ' / ${_mark(h.maxMark)}'}', KinoraColors.tealLight)
            : (w.late ? tr('Handed in late') : tr('Handed in'), KinoraColors.tealLight);
    // Left to right, so "8 / 10" is not turned around in Urdu.
    return Text(text,
        textDirection: w != null && w.marked && w.mark != null ? TextDirection.ltr : null,
        style: TextStyle(color: color, fontWeight: FontWeight.w700));
  }
}

class _HomeworkPage extends StatefulWidget {
  const _HomeworkPage({required this.access, required this.id, required this.items});
  final ClassAccess access;
  final String id;
  final List<Homework> items;
  @override
  State<_HomeworkPage> createState() => _HomeworkPageState();
}

class _HomeworkPageState extends State<_HomeworkPage> {
  late Homework h = widget.items.firstWhere((x) => x.id == widget.id);
  late final _answer = TextEditingController(text: h.mine?.text ?? '');
  bool _busy = false;

  bool get _teacher => widget.access.isTeacher;

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  /// Runs a change and shows the homework as the server now has it.
  Future<bool> _run(Future<List<Homework>> Function() task) async {
    setState(() => _busy = true);
    try {
      final now = (await task()).where((x) => x.id == widget.id).firstOrNull;
      if (!mounted) return false;
      if (now == null) {
        Navigator.of(context).pop();
        return true;
      }
      setState(() => h = now);
      return true;
    } catch (e) {
      if (mounted) _snack('$e');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addFiles() async {
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _fileTypes);
    if (picked.isEmpty) return;
    final f = picked.first;
    if ((await f.length() ?? 0) > 10 * 1024 * 1024) return _snack(tr('Homework files must be 10 MB or smaller.'));
    await _run(() async => KinoraApi.addHomeworkFile(widget.access, h.id, f.name, await f.readAsBytes()));
  }

  Future<void> _submit() async {
    if (await _run(() => KinoraApi.submitHomework(widget.access, h.id, _answer.text)) && mounted) _snack(tr('Handed in. You can change it until your teacher marks it.'));
  }

  Future<void> _delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Delete this homework?')),
        content: Text(tr('The work students handed in and their marks are deleted too.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Delete'))),
        ],
      ),
    );
    if (yes == true) await _run(() => KinoraApi.deleteHomework(widget.access, h.id));
  }

  Widget _file(WorkFile f, {bool canDelete = false}) => ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: Icon(isImageName(f.name) ? Icons.image : Icons.description, color: KinoraColors.tealLight),
        title: Text(f.name),
        subtitle: Text(tr('{0} MB', [(f.size / 1024 / 1024).toStringAsFixed(1)])),
        onTap: () => isImageName(f.name)
            ? Navigator.of(context).push(MaterialPageRoute(builder: (_) => ImageViewer(url: f.url, title: f.name)))
            : launchUrl(Uri.parse(f.url), mode: LaunchMode.externalApplication),
        trailing: canDelete
            ? IconButton(
                tooltip: tr('Delete'),
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : () => _run(() => KinoraApi.deleteHomeworkFile(widget.access, h.id, f.id)),
              )
            : null,
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(h.title),
        actions: [if (_teacher) IconButton(tooltip: tr('Delete'), icon: const Icon(Icons.delete_outline), onPressed: _busy ? null : _delete)],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            if (_busy) const LinearProgressIndicator(),
            Text(h.due == null ? tr('No last date') : tr('Hand in by {0}', [formatDayTime(h.due!)]), style: text.titleMedium),
            if (h.maxMark != null) Text(tr('Full marks: {0}', [_mark(h.maxMark)])),
            if (h.text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: SelectableText(h.text)),
            for (final f in h.files) _file(f, canDelete: _teacher),
            if (_teacher)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(onPressed: _busy ? null : _addFiles, icon: const Icon(Icons.attach_file), label: Text(tr('Add a file for students'))),
              ),
            const Divider(height: 32),
            if (_teacher) ..._everyone(text) else ..._mine(text),
          ]),
        ),
      ),
    );
  }

  List<Widget> _mine(TextTheme text) {
    final w = h.mine;
    final marked = w?.marked ?? false;
    return [
      Row(children: [Expanded(child: Text(tr('My work'), style: text.titleLarge)), _Status(h, w)]),
      if ((w?.feedback ?? '').isNotEmpty)
        Card(
          child: ListTile(leading: const Icon(Icons.comment_outlined), title: Text(tr('From your teacher')), subtitle: Text(w!.feedback)),
        ),
      const SizedBox(height: 12),
      TextField(
        controller: _answer,
        readOnly: marked,
        minLines: 4,
        maxLines: 12,
        maxLength: marked ? null : 8000,
        decoration: InputDecoration(labelText: tr('Your answer'), alignLabelWithHint: true),
      ),
      for (final f in w?.files ?? const <WorkFile>[]) _file(f, canDelete: !marked),
      if (!marked) ...[
        TextButton.icon(onPressed: _busy ? null : _addFiles, icon: const Icon(Icons.add_a_photo_outlined), label: Text(tr('Add a photo or file'))),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _submit,
          icon: const Icon(Icons.send),
          label: Text(w?.at == null ? tr('Hand in') : tr('Hand in again')),
        ),
      ],
    ];
  }

  List<Widget> _everyone(TextTheme text) {
    int rank(Work w) => w.at == null ? 2 : (w.marked ? 1 : 0); // to be marked first
    final work = [...h.work]..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.name.compareTo(b.name));
    return [
      Text(tr('{0} of {1} handed in', [h.work.where((w) => w.at != null).length, h.work.length]), style: text.titleLarge),
      for (final w in work)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(w.name),
          subtitle: w.at == null ? null : Text(formatDayTime(w.at!)),
          trailing: _Status(h, w),
          onTap: w.at == null
              ? null
              : () => showDialog(
                    context: context,
                    builder: (_) => _MarkDialog(
                      h: h,
                      w: w,
                      file: _file,
                      save: ({num? mark, required String feedback, bool again = false}) =>
                          _run(() => KinoraApi.markHomework(widget.access, h.id, w.studentId, mark: mark, feedback: feedback, again: again)),
                    ),
                  ),
        ),
    ];
  }
}

class _MarkDialog extends StatefulWidget {
  const _MarkDialog({required this.h, required this.w, required this.file, required this.save});
  final Homework h;
  final Work w;
  final Widget Function(WorkFile) file;
  final Future<bool> Function({num? mark, required String feedback, bool again}) save;
  @override
  State<_MarkDialog> createState() => _MarkDialogState();
}

class _MarkDialogState extends State<_MarkDialog> {
  late final _points = TextEditingController(text: _mark(widget.w.mark));
  late final _feedback = TextEditingController(text: widget.w.feedback);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _points.dispose();
    _feedback.dispose();
    super.dispose();
  }

  Future<void> _save({bool again = false}) async {
    num? mark;
    if (!again && _points.text.trim().isNotEmpty) {
      mark = _parseMark(_points.text);
      final max = widget.h.maxMark ?? 1000;
      if (mark == null || mark < 0 || mark > max) {
        return setState(() => _error = tr('Enter a number from 0 to {0}.', [_mark(max)]));
      }
    }
    setState(() => _busy = true);
    final ok = await widget.save(mark: mark, feedback: _feedback.text, again: again);
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.w.name),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (widget.w.text.isNotEmpty) SelectableText(widget.w.text),
              for (final f in widget.w.files) widget.file(f),
              const SizedBox(height: 16),
              TextField(
                controller: _points,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                    labelText: widget.h.maxMark == null ? tr('Mark (optional)') : tr('Mark out of {0}', [_mark(widget.h.maxMark)]), errorText: _error),
              ),
              const SizedBox(height: 12),
              TextField(controller: _feedback, maxLines: null, maxLength: 2000, decoration: InputDecoration(labelText: tr('Message to the student'))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          TextButton(onPressed: _busy ? null : () => _save(again: true), child: Text(tr('Ask to do it again'))),
          FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Save mark'))),
        ],
      );
}

class _NewHomework extends StatefulWidget {
  const _NewHomework({required this.access});
  final ClassAccess access;
  @override
  State<_NewHomework> createState() => _NewHomeworkState();
}

class _NewHomeworkState extends State<_NewHomework> {
  final _title = TextEditingController(), _text = TextEditingController(), _max = TextEditingController();
  DateTime? _due;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_title, _text, _max]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDue() async {
    final today = DateTime.now();
    final d = await showDatePicker(
        context: context, initialDate: _due ?? today.add(const Duration(days: 1)), firstDate: today, lastDate: today.add(const Duration(days: 365)));
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 21, minute: 0));
    setState(() => _due = DateTime(d.year, d.month, d.day, t?.hour ?? 21, t?.minute ?? 0));
  }

  Future<void> _save() async {
    final max = _max.text.trim().isEmpty ? null : _parseMark(_max.text);
    if (_title.text.trim().isEmpty) return setState(() => _error = tr('Give the homework a title.'));
    if (_max.text.trim().isNotEmpty && max == null) return setState(() => _error = tr('Full marks must be a number.'));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await KinoraApi.addHomework(widget.access, title: _title.text, text: _text.text, due: _due, maxMark: max);
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('New homework')),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 8),
              TextField(controller: _title, autofocus: true, maxLength: 120, decoration: InputDecoration(labelText: tr('Title, e.g. Chapter 3 questions'))),
              TextField(controller: _text, minLines: 3, maxLines: 8, maxLength: 4000, decoration: InputDecoration(labelText: tr('What students should do'), alignLabelWithHint: true)),
              TextField(controller: _max, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Full marks (optional)'))),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event),
                title: Text(_due == null ? tr('Choose the last date (optional)') : tr('Hand in by {0}', [formatDayTime(_due!)])),
                trailing: _due == null ? null : IconButton(tooltip: tr('Remove'), icon: const Icon(Icons.close), onPressed: () => setState(() => _due = null)),
                onTap: _pickDue,
              ),
              Text(tr('You can add files in the next step.')),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: KinoraColors.coral))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Give homework'))),
        ],
      );
}
