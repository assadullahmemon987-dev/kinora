import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api.dart';
import '../services/class_session.dart';
import '../theme.dart';
import '../platform.dart';

class ClassroomScreen extends StatefulWidget {
  const ClassroomScreen({super.key, required this.info});
  final JoinInfo info;
  @override
  State<ClassroomScreen> createState() => _ClassroomScreenState();
}

enum _Panel { chat, files, people }

class _ClassroomScreenState extends State<ClassroomScreen> {
  late final ClassSession s = ClassSession(widget.info);
  final _chatInput = TextEditingController();
  _Panel _panel = _Panel.chat;
  bool _connecting = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    s.addListener(_onChange);
    _start();
  }

  Future<void> _start() async {
    if (isAndroidApp) {
      await [Permission.camera, Permission.microphone, Permission.notification].request();
    }
    try {
      await s.connect();
    } catch (e) {
      _error = 'Could not connect to the class video server. Check your internet and try again.\n\n($e)';
    }
    if (mounted) setState(() => _connecting = false);
  }

  bool _askingCamera = false;

  bool _endedShown = false;

  void _onChange() {
    if (!mounted) return;
    final ended = s.endedReason;
    if (ended != null && !_endedShown) {
      _endedShown = true;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Class closed'),
          content: Text(ended),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      ).then((_) {
        if (mounted) Navigator.of(context).pop();
      });
      return;
    }
    if (s.cameraRequested && !_askingCamera) {
      _askingCamera = true;
      showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Turn on your camera?'),
          content: const Text('Your teacher asked you to turn on your camera.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Turn on')),
          ],
        ),
      ).then((yes) {
        _askingCamera = false;
        s.acceptCameraRequest(yes == true);
      });
    }
    final n = s.notice;
    if (n != null) {
      s.clearNotice();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(n)));
    }
    setState(() {});
  }

  @override
  void dispose() {
    s.removeListener(_onChange);
    s.leave();
    super.dispose();
  }

  // ---------- actions ----------

  Future<void> _toggleScreenShare() async {
    try {
      if (s.isSharingScreen) return await s.stopScreenShare();
      if (isWindowsApp) {
        final source = await showDialog<rtc.DesktopCapturerSource>(
          context: context,
          builder: (_) => ScreenSelectDialog(titleText: 'Choose what to share with the class'),
        );
        if (source == null) return;
        await s.startScreenShare(sourceId: source.id);
      } else {
        await s.startScreenShare();
      }
    } catch (e) {
      _snack('Screen sharing could not start: $e');
    }
  }

  Future<void> _shareFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'ppt', 'pptx', 'doc', 'docx', 'xls', 'xlsx', 'png', 'jpg', 'jpeg', 'gif', 'webp', 'txt'],
    );
    if (picked.isEmpty) return;
    final f = picked.first;
    if ((await f.length() ?? 0) > 25 * 1024 * 1024) {
      return _snack('Files over 25 MB: upload to Google Drive and use "Share link" instead.');
    }
    _snack('Sharing ${f.name}...');
    try {
      await s.shareFile(f.name, await f.readAsBytes());
      setState(() => _panel = _Panel.files);
    } catch (e) {
      _snack(e.toString());
    }
  }

  Future<void> _shareLink() async {
    final name = TextEditingController();
    final url = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Share a link'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Paste a Google Drive link (set to "Anyone with the link") or any web link.'),
          const SizedBox(height: 12),
          TextField(controller: url, decoration: const InputDecoration(labelText: 'Link')),
          const SizedBox(height: 12),
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Title, e.g. Lesson 3 slides')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Share')),
        ],
      ),
    );
    if (ok != true) return;
    final u = url.text.trim();
    if (!u.startsWith('https://')) return _snack('The link must start with https://');
    await s.shareLink(name.text.trim().isEmpty ? u : name.text.trim(), u);
    setState(() => _panel = _Panel.files);
  }

  Future<void> _toggleRecording() async {
    if (s.recording) return s.setRecording(false);
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Record this class'),
        content: Text(!isAndroidApp
            ? 'Students will see a "Recording" badge.\n\n'
                'To record on this PC, start your recorder now:\n'
                '- Free OBS Studio: click Start Recording, or\n'
                '- Windows Game Bar: press Win + Alt + R (set its maximum recording length above 2 hours in Settings > Gaming > Captures).\n\n'
                'Tip: set your recorder to save into your Google Drive folder (Google Drive for desktop) so recordings upload automatically. Then use "Share link" to send the link to students.'
            : 'Students will see a "Recording" badge.\n\n'
                'Swipe down and tap Screen recorder in quick settings to record. '
                'Choose to record media sound so the class audio is included.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Show badge')),
        ],
      ),
    );
    if (go == true) await s.setRecording(true);
  }

  Future<void> _leave() async {
    if (mounted) Navigator.of(context).pop();
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 900;
    return Scaffold(
      backgroundColor: KinoraColors.charcoal,
      appBar: AppBar(
        backgroundColor: KinoraColors.teal,
        foregroundColor: Colors.white,
        title: Text(widget.info.title),
        actions: [
          if (s.recording)
            Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: KinoraColors.coral, borderRadius: BorderRadius.circular(20)),
              child: const Row(children: [
                Icon(Icons.fiber_manual_record, size: 14, color: Colors.white),
                SizedBox(width: 4),
                Text('Recording', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ]),
            ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Text('Code ${widget.info.code}', style: const TextStyle(color: Colors.white70)),
            ),
          ),
        ],
      ),
      body: _connecting
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.white)))
              : Column(children: [
                  Expanded(
                    child: wide
                        ? Row(children: [
                            Expanded(child: _stage()),
                            SizedBox(width: 340, child: _sidePanel()),
                          ])
                        : _stage(),
                  ),
                  _controls(wide),
                ]),
    );
  }

  /// Main area: the shared screen if any, otherwise the teacher's camera.
  Widget _stage() {
    final t = s.teacher;
    VideoTrack? screen, camera;
    if (t != null) {
      for (final pub in t.videoTrackPublications) {
        final track = pub.track;
        if (track is! VideoTrack || pub.muted) continue;
        if (pub.source == TrackSource.screenShareVideo) screen = track;
        if (pub.source == TrackSource.camera) camera = track;
      }
    }
    final speakers = s.students.where((p) => p.isMicrophoneEnabled() || p.isCameraEnabled()).toList();
    final main = screen ?? camera;
    final studentCams = <MapEntry<String, VideoTrack>>[
      for (final p in s.students)
        for (final pub in p.videoTrackPublications)
          if (pub.source == TrackSource.camera && !pub.muted && pub.track is VideoTrack) MapEntry(p.name, pub.track as VideoTrack),
    ];
    return Stack(children: [
      Positioned.fill(
        child: main != null
            ? VideoTrackRenderer(main, fit: VideoViewFit.contain)
            : Center(
                child: Text(t == null ? 'Waiting for the teacher to join...' : 'The teacher\'s camera is off',
                    style: const TextStyle(color: Colors.white70, fontSize: 18)),
              ),
      ),
      if (screen != null && camera != null)
        Positioned(right: 12, bottom: 12, width: 220, height: 124, child: _tile(camera, t?.name ?? 'Teacher')),
      if (studentCams.isNotEmpty)
        Positioned(
          left: 12,
          bottom: 12,
          height: 110,
          right: 250,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final e in studentCams.take(6))
              Padding(padding: const EdgeInsets.only(right: 8), child: SizedBox(width: 180, child: _tile(e.value, e.key))),
          ]),
        ),
      if (speakers.isNotEmpty)
        Positioned(
          left: 12,
          top: 12,
          child: Wrap(spacing: 8, children: [
            for (final p in speakers.take(4)) Chip(avatar: const Icon(Icons.mic, size: 16), label: Text(p.name)),
          ]),
        ),
    ]);
  }

  Widget _tile(VideoTrack track, String label) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(children: [
          Positioned.fill(child: VideoTrackRenderer(track, fit: VideoViewFit.cover)),
          Positioned(
            left: 8,
            bottom: 6,
            child: Text(label, style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)])),
          ),
        ]),
      );

  Widget _controls(bool wide) {
    final me = s.me;
    final micOn = me?.isMicrophoneEnabled() ?? false;
    final camOn = me?.isCameraEnabled() ?? false;
    final buttons = <Widget>[
      _btn(micOn ? Icons.mic : Icons.mic_off, micOn ? 'Mute' : 'Unmute',
          s.canSpeak ? s.toggleMic : () => _snack('Raise your hand and the teacher can let you speak.'),
          active: micOn, disabled: !s.canSpeak),
      _btn(camOn ? Icons.videocam : Icons.videocam_off, camOn ? 'Stop video' : 'Start video',
          s.canSpeak ? s.toggleCamera : () => _snack('Raise your hand and the teacher can let you turn on your camera.'),
          active: camOn, disabled: !s.canSpeak),
      if (!s.isTeacher) _btn(Icons.back_hand, s.handUp ? 'Lower hand' : 'Raise hand', s.toggleHand, active: s.handUp),
      if (s.isTeacher) ...[
        if (canShareScreen)
          _btn(Icons.present_to_all, s.isSharingScreen ? 'Stop share' : 'Share screen', _toggleScreenShare,
            active: s.isSharingScreen),
        _btn(Icons.attach_file, 'Share file', _shareFile),
        _btn(Icons.add_link, 'Share link', _shareLink),
        _btn(Icons.volume_off, 'Mute all', s.muteAll),
        _btn(s.studentsMayUnmute ? Icons.record_voice_over : Icons.voice_over_off,
            s.studentsMayUnmute ? 'Unmute: on' : 'Unmute: off', () => s.setStudentsMayUnmute(!s.studentsMayUnmute),
            active: s.studentsMayUnmute),
        _btn(Icons.fiber_manual_record, s.recording ? 'Stop rec.' : 'Record', _toggleRecording, active: s.recording),
      ],
      if (!wide) _btn(Icons.forum_outlined, 'Chat & more', _openPanelSheet),
      _btn(Icons.call_end, 'Leave', _leave, danger: true),
    ];
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: buttons),
      ),
    );
  }

  Widget _btn(IconData icon, String label, VoidCallback onTap, {bool active = false, bool danger = false, bool disabled = false}) {
    final color = danger
        ? KinoraColors.coral
        : disabled
            ? Colors.white38
            : (active ? KinoraColors.tealLight : Colors.white);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: color),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(color: color, fontSize: 12)),
        ]),
      ),
    );
  }

  void _openPanelSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.75,
        child: ListenableBuilder(listenable: s, builder: (_, __) => _sidePanel()),
      ),
    );
  }

  Widget _sidePanel() {
    return StatefulBuilder(builder: (context, setLocal) {
      return Material(
        color: Theme.of(context).colorScheme.surface,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<_Panel>(
              segments: [
                const ButtonSegment(value: _Panel.chat, label: Text('Chat')),
                ButtonSegment(value: _Panel.files, label: Text('Files (${s.files.length})')),
                ButtonSegment(
                  value: _Panel.people,
                  label: Text(s.raisedHands.isEmpty ? 'People' : 'People ✋${s.raisedHands.length}'),
                ),
              ],
              selected: {_panel},
              onSelectionChanged: (v) {
                setState(() => _panel = v.first);
                setLocal(() {});
              },
            ),
          ),
          Expanded(
            child: switch (_panel) {
              _Panel.chat => _chatView(),
              _Panel.files => _filesView(),
              _Panel.people => _peopleView(),
            },
          ),
        ]),
      );
    });
  }

  Widget _chatView() => Column(children: [
        Expanded(
          child: ListView.builder(
            reverse: true,
            padding: const EdgeInsets.all(12),
            itemCount: s.chat.length,
            itemBuilder: (_, i) {
              final m = s.chat[s.chat.length - 1 - i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text.rich(TextSpan(children: [
                  TextSpan(
                    text: '${m.from}: ',
                    style: TextStyle(fontWeight: FontWeight.w700, color: m.mine ? KinoraColors.coral : KinoraColors.tealLight),
                  ),
                  TextSpan(text: m.text),
                ])),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: TextField(
            controller: _chatInput,
            decoration: InputDecoration(
              hintText: 'Message everyone',
              suffixIcon: IconButton(icon: const Icon(Icons.send), onPressed: _sendChat),
            ),
            onSubmitted: (_) => _sendChat(),
          ),
        ),
      ]);

  void _sendChat() {
    s.sendChat(_chatInput.text);
    _chatInput.clear();
  }

  Widget _filesView() {
    if (s.files.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(s.isTeacher ? 'Use "Share file" to send a PPT, PDF, Word file or image to the class.' : 'Files your teacher shares appear here.',
              textAlign: TextAlign.center),
        ),
      );
    }
    return ListView(children: [
      for (final f in s.files)
        ListTile(
          leading: Icon(_fileIcon(f.name), color: KinoraColors.teal),
          title: Text(f.name),
          subtitle: Text(f.size == 0 ? 'Link' : '${(f.size / 1024 / 1024).toStringAsFixed(1)} MB'),
          trailing: Icon(f.size == 0 ? Icons.open_in_new : Icons.download),
          onTap: () => launchUrl(Uri.parse(f.url), mode: LaunchMode.externalApplication),
        ),
    ]);
  }

  IconData _fileIcon(String name) {
    if (!name.contains('.')) return Icons.link;
    final ext = name.split('.').last.toLowerCase();
    if (ext == 'pdf') return Icons.picture_as_pdf;
    if (['png', 'jpg', 'jpeg', 'gif', 'webp'].contains(ext)) return Icons.image;
    if (['ppt', 'pptx'].contains(ext)) return Icons.slideshow;
    return Icons.description;
  }

  Widget _peopleView() {
    final students = s.students..sort((a, b) {
        final ah = s.raisedHands.contains(a.identity) ? 0 : 1;
        final bh = s.raisedHands.contains(b.identity) ? 0 : 1;
        return ah != bh ? ah - bh : a.name.compareTo(b.name);
      });
    return ListView(children: [
      ListTile(
        leading: const Icon(Icons.school),
        title: Text(s.teacher?.name ?? 'Teacher (not joined yet)'),
        subtitle: const Text('Teacher'),
      ),
      ListTile(title: Text('${students.length} students', style: const TextStyle(fontWeight: FontWeight.w700))),
      for (final p in students)
        ListTile(
          leading: Icon(s.raisedHands.contains(p.identity) ? Icons.back_hand : Icons.person_outline,
              color: s.raisedHands.contains(p.identity) ? KinoraColors.coral : null),
          title: Text(p.name),
          subtitle: Row(children: [
            Icon(p.isMicrophoneEnabled() ? Icons.mic : Icons.mic_off, size: 16),
            const SizedBox(width: 6),
            Icon(p.isCameraEnabled() ? Icons.videocam : Icons.videocam_off, size: 16),
          ]),
          trailing: !s.isTeacher
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: p.isMicrophoneEnabled() ? 'Mute mic' : 'Let speak (turns mic on)',
                    icon: Icon(p.isMicrophoneEnabled() ? Icons.mic_off : Icons.mic),
                    onPressed: () => p.isMicrophoneEnabled() ? s.muteMic(p.identity) : s.invite(p.identity),
                  ),
                  IconButton(
                    tooltip: p.isCameraEnabled() ? 'Turn camera off' : 'Ask to turn camera on',
                    icon: Icon(p.isCameraEnabled() ? Icons.videocam_off : Icons.videocam),
                    onPressed: () => p.isCameraEnabled() ? s.stopVideo(p.identity) : s.askCamera(p.identity),
                  ),
                ]),
        ),
    ]);
  }
}

