import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:cross_file/cross_file.dart';
import 'package:record/record.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api.dart';
import '../services/i18n.dart';
import '../theme.dart';
import '../widgets/image_viewer.dart';
import '../platform.dart';

/// Permanent class materials: files, Google Drive links and voice notes.
/// Students open it any time with the class code; the teacher (with the
/// teacher key saved on their device) can add and delete items.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.code, this.teacherKey, this.student});
  final String code;
  final String? teacherKey;
  final StudentLogin? student;
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  ClassLibrary? _lib;
  String? _error;
  bool _busy = false;
  final _recorder = AudioRecorder();
  bool _recording = false;
  DateTime? _recStart;

  bool get _isTeacher => widget.teacherKey != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final lib = await KinoraApi.library(widget.code, teacherKey: widget.teacherKey, student: widget.student);
      setState(() {
        _lib = lib;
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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'ppt', 'pptx', 'doc', 'docx', 'xls', 'xlsx', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'txt', 'mp3', 'm4a', 'wav', 'ogg', 'aac'],
    );
    if (picked.isEmpty) return;
    final f = picked.first;
    if ((await f.length() ?? 0) > 25 * 1024 * 1024) {
      _toast(tr('Files over 25 MB: upload to Google Drive and use "Add link" instead.'));
      return;
    }
    await _run(() async => KinoraApi.addLibraryFile(widget.code, widget.teacherKey!, f.name, await f.readAsBytes()));
  }

  Future<void> _addLink() async {
    final title = TextEditingController();
    final url = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Add a link')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Paste a Google Drive link (share it as "Anyone with the link") for big files, videos and recordings.')),
          const SizedBox(height: 12),
          TextField(controller: url, decoration: InputDecoration(labelText: tr('Link'))),
          const SizedBox(height: 12),
          TextField(controller: title, decoration: InputDecoration(labelText: tr('Title, e.g. Lesson 3 recording'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Add'))),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() => KinoraApi.addLibraryLink(widget.code, widget.teacherKey!, title.text.trim(), url.text.trim()));
  }

  Future<void> _toggleVoiceNote() async {
    if (_recording) {
      final path = await _recorder.stop();
      setState(() => _recording = false);
      if (path == null) return;
      final title = await _askTitle();
      // Web returns a blob link; apps return a file path.
      final bytes = isWeb ? (await http.get(Uri.parse(path))).bodyBytes : await XFile(path).readAsBytes();
      await _run(() => KinoraApi.addLibraryFile(widget.code, widget.teacherKey!, isWeb ? 'voice-note.webm' : 'voice-note.m4a', bytes,
          title: (title == null || title.isEmpty) ? tr('Voice note') : title));
      return;
    }
    if (!await _recorder.hasPermission()) {
      _toast(tr('Kinora needs microphone permission to record a voice note.'));
      return;
    }
    final path = isWeb
        ? ''
        : '${(await getTemporaryDirectory()).path}/kinora-${DateTime.now().millisecondsSinceEpoch}.m4a';
    // 48 kbps: about 3.5 MB for 10 minutes. Browsers record Opus/WebM.
    await _recorder.start(
      RecordConfig(encoder: isWeb ? AudioEncoder.opus : AudioEncoder.aacLc, bitRate: 48000, numChannels: 1),
      path: path,
    );
    setState(() {
      _recording = true;
      _recStart = DateTime.now();
    });
  }

  Future<String?> _askTitle() {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Name this voice note')),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: tr('e.g. Chapter 2 explanation'))),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('Save')))],
      ),
    );
  }

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  IconData _icon(String kind) => switch (kind) {
        'audio' => Icons.graphic_eq,
        'image' => Icons.image,
        'pdf' => Icons.picture_as_pdf,
        'slides' => Icons.slideshow,
        'link' => Icons.link,
        _ => Icons.description,
      };

  @override
  Widget build(BuildContext context) {
    final items = _lib?.items ?? [];
    return Scaffold(
      appBar: AppBar(title: Text(_lib == null ? tr('Class materials') : tr('{0} materials', [_lib!.title]))),
      floatingActionButton: !_isTeacher
          ? null
          : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
              FloatingActionButton.extended(
                heroTag: 'voice',
                onPressed: _busy ? null : _toggleVoiceNote,
                backgroundColor: _recording ? KinoraColors.coral : null,
                icon: Icon(_recording ? Icons.stop : Icons.mic),
                label: Text(_recording ? tr('Stop and save') : tr('Voice note')),
              ),
              const SizedBox(height: 10),
              FloatingActionButton.extended(
                heroTag: 'link', onPressed: _busy ? null : _addLink, icon: const Icon(Icons.add_link), label: Text(tr('Add link'))),
              const SizedBox(height: 10),
              FloatingActionButton.extended(
                heroTag: 'file', onPressed: _busy ? null : _addFile, icon: const Icon(Icons.upload_file), label: Text(tr('Add file'))),
            ]),
      body: _error != null
          ? Center(child: Text(_error!))
          : _lib == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.only(bottom: 220), children: [
                    if (_recording)
                      ListTile(
                        leading: const Icon(Icons.fiber_manual_record, color: KinoraColors.coral),
                        title: StreamBuilder(
                          stream: Stream.periodic(const Duration(seconds: 1)),
                          builder: (_, __) {
                            final d = DateTime.now().difference(_recStart!);
                            return Text(tr('Recording voice note  {0}:{1}', [d.inMinutes, (d.inSeconds % 60).toString().padLeft(2, '0')]));
                          },
                        ),
                      ),
                    if (_busy) const LinearProgressIndicator(),
                    if (items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          _isTeacher
                              ? tr('Add PDFs, slides, images, voice notes or Google Drive links. Students can open them any time with the class code.')
                              : tr('Your teacher has not added any materials yet.'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    for (final i in items)
                      ListTile(
                        leading: CircleAvatar(
                          backgroundColor: KinoraColors.teal.withValues(alpha: 0.12),
                          child: Icon(_icon(i.kind), color: KinoraColors.teal),
                        ),
                        title: Text(i.title),
                        subtitle: Text([
                          '${i.addedAt.day}/${i.addedAt.month}/${i.addedAt.year}',
                          if (i.size > 0) tr('{0} MB', [(i.size / 1024 / 1024).toStringAsFixed(1)]),
                          if (i.kind == 'link') tr('Link'),
                        ].join(' · ')),
                        onTap: () => i.kind == 'image'
                            ? Navigator.of(context)
                                .push(MaterialPageRoute(builder: (_) => ImageViewer(url: i.url, title: i.title)))
                            : launchUrl(Uri.parse(i.url), mode: LaunchMode.externalApplication),
                        trailing: !_isTeacher
                            ? const Icon(Icons.open_in_new)
                            : IconButton(
                                tooltip: tr('Delete'),
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _run(() => KinoraApi.deleteLibraryItem(widget.code, widget.teacherKey!, i.id)),
                              ),
                      ),
                  ]),
                ),
    );
  }
}
