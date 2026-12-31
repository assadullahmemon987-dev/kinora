import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api.dart';
import '../services/i18n.dart';
import '../services/class_session.dart';
import '../services/class_tools.dart';
import '../theme.dart';
import '../widgets/board_view.dart';
import '../widgets/breakout_dialog.dart';
import '../widgets/device_settings.dart';
import '../widgets/gallery.dart';
import '../widgets/image_viewer.dart';
import '../widgets/invite.dart';
import '../widgets/polls.dart';
import '../widgets/reactions.dart';
import 'breakout_screen.dart';
import '../platform.dart';

class ClassroomScreen extends StatefulWidget {
  const ClassroomScreen({super.key, required this.info});
  final JoinInfo info;
  @override
  State<ClassroomScreen> createState() => _ClassroomScreenState();
}

enum _Panel { chat, files, people, polls }

class _ClassroomScreenState extends State<ClassroomScreen> {
  late final ClassSession s = ClassSession(widget.info);
  final _chatInput = TextEditingController();
  _Panel _panel = _Panel.chat;
  final _zoom = TransformationController();

  void _zoomBy(double f) {
    final m = _zoom.value.clone();
    final scale = (m.getMaxScaleOnAxis() * f).clamp(1.0, 5.0);
    if (scale <= 1.0) {
      _zoom.value = Matrix4.identity();
      return;
    }
    final size = context.size ?? const Size(800, 450);
    final c = Offset(size.width / 2, size.height / 2);
    // Zoom around the centre of the view.
    final cur = m.getMaxScaleOnAxis();
    final k = scale / cur;
    m
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(k, k, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
    _zoom.value = m;
  }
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
      _error = tr('Could not connect to the class video server. Check your internet and try again.\n\n({0})', [e]);
    }
    if (mounted) setState(() => _connecting = false);
  }

  bool _askingCamera = false;
  bool _gallery = false;

  /// Participant this person chose to see large (only on this device).
  String? _pinned;

  /// Who the next chat message goes to: null for everyone, 'staff' for the teacher, or an identity.
  String? _chatTo;
  bool _sheetOpen = false;
  String? _seenPoll;

  // ---------- breakout rooms ----------

  int? _breakoutOpen; // room shown on top of this screen
  int? _breakoutLeft; // room this student chose to leave

  Future<void> _enterBreakout(int room) async {
    if (_breakoutOpen != null) return;
    _breakoutOpen = room;
    try {
      final info = await KinoraApi.joinBreakout(widget.info, room);
      if (!mounted) return;
      if (s.tools.breakoutRooms < room) return; // Closed while joining.
      final me = ModalRoute.of(context);
      final nav = Navigator.of(context)..popUntil((r) => r == me); // Close the chat sheet or a dialog.
      await nav.push(MaterialPageRoute(builder: (_) => BreakoutScreen(info: info, main: s)));
      if (!s.isStaff && s.tools.myRoom == room) _breakoutLeft = room;
    } catch (e) {
      _breakoutLeft = room;
      if (mounted) _snack('$e');
    } finally {
      _breakoutOpen = null;
      if (mounted) _onChange();
    }
  }

  void _checkBreakout() {
    if (s.isStaff) return;
    final room = s.tools.myRoom;
    if (room != _breakoutLeft) _breakoutLeft = null;
    if (room != null && _breakoutOpen == null && _breakoutLeft == null) {
      _snack(tr('Moving you to breakout room {0}...', [room]));
      _enterBreakout(room);
    }
  }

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
          title: Text(tr('Class closed')),
          content: Text(ended),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('OK')))],
        ),
      ).then((_) {
        if (mounted) Navigator.of(context).pop();
      });
      return;
    }
    _checkBreakout();
    // A new question opens by itself for students.
    final poll = s.tools.activePoll;
    if (poll != null && !poll.mine && poll.id != _seenPoll && _breakoutOpen == null) {
      _seenPoll = poll.id;
      _panel = _Panel.polls;
      if (MediaQuery.of(context).size.width < 900 && !_sheetOpen) _openPanelSheet();
    }
    if (_panel == _Panel.chat && (_sheetOpen || MediaQuery.of(context).size.width >= 900)) s.unread = 0;
    if (s.cameraRequested && !_askingCamera) {
      _askingCamera = true;
      showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Turn on your camera?')),
          content: Text(tr('Your teacher asked you to turn on your camera.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Not now'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Turn on'))),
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
      _snack(n);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _zoom.dispose();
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
          builder: (_) => ScreenSelectDialog(titleText: tr('Choose what to share with the class')),
        );
        if (source == null) return;
        await s.startScreenShare(sourceId: source.id);
      } else {
        await s.startScreenShare();
      }
    } catch (e) {
      _snack(tr('Screen sharing could not start: {0}', [e]));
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
      return _snack(tr('Files over 25 MB: upload to Google Drive and use "Share link" instead.'));
    }
    _snack(tr('Sharing {0}...', [f.name]));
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
        title: Text(tr('Share a link')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Paste a Google Drive link (set to "Anyone with the link") or any web link.')),
          const SizedBox(height: 12),
          TextField(controller: url, decoration: InputDecoration(labelText: tr('Link'))),
          const SizedBox(height: 12),
          TextField(controller: name, decoration: InputDecoration(labelText: tr('Title, e.g. Lesson 3 slides'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Share'))),
        ],
      ),
    );
    if (ok != true) return;
    final u = url.text.trim();
    if (!u.startsWith('https://')) return _snack(tr('The link must start with https://'));
    await s.shareLink(name.text.trim().isEmpty ? u : name.text.trim(), u);
    setState(() => _panel = _Panel.files);
  }

  Future<void> _toggleRecording() async {
    if (s.recording) return s.setRecording(false);
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Record this class')),
        content: Text(!isAndroidApp
            ? tr('Students will see a "Recording" badge.\n\n'
                'To record on this PC, start your recorder now:\n'
                '- Free OBS Studio: click Start Recording, or\n'
                '- Windows Game Bar: press Win + Alt + R (set its maximum recording length above 2 hours in Settings > Gaming > Captures).\n\n'
                'Tip: set your recorder to save into your Google Drive folder (Google Drive for desktop) so recordings upload automatically. Then use "Share link" to send the link to students.')
            : tr('Students will see a "Recording" badge.\n\n'
                'Swipe down and tap Screen recorder in quick settings to record. '
                'Choose to record media sound so the class audio is included.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Show badge'))),
        ],
      ),
    );
    if (go == true) await s.setRecording(true);
  }

  Future<void> _leave() async {
    if (s.isTeacher && _error == null) {
      final end = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Leave the class?')),
          content: Text(tr('If you only leave, students stay in the class and you can come back.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Only leave'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: KinoraColors.coral),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('End for everyone')),
            ),
          ],
        ),
      );
      if (end == null) return;
      if (end) {
        _endedShown = true; // No "class closed" message for the teacher who ended it.
        try {
          await s.endForEveryone();
        } catch (e) {
          _endedShown = false;
          return _snack('$e');
        }
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _try(Future<void> Function() task) async {
    try {
      await task();
    } catch (e) {
      if (mounted) _snack('$e');
    }
  }

  Future<void> _pickTimer() async {
    final minutes = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text(tr('Timer for the class')), children: [
        for (final m in const [1, 2, 3, 5, 10, 15, 20, 30, 45])
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, m), child: Text(m == 1 ? tr('1 minute') : tr('{0} minutes', [m]))),
      ]),
    );
    if (minutes != null) s.tools.startTimer(Duration(minutes: minutes));
  }

  void _openTools() {
    final t = s.tools;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
        child: ListenableBuilder(
          listenable: s,
          builder: (_, __) {
            void then(VoidCallback action) {
              Navigator.pop(ctx);
              action();
            }

            return ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 12), children: [
              ListTile(leading: const Icon(Icons.poll_outlined), title: Text(tr('Poll or quiz')), onTap: () => then(() => showNewPoll(context, t))),
              ListTile(
                leading: const Icon(Icons.groups_2_outlined),
                title: Text(tr('Breakout rooms')),
                subtitle: Text(t.breakoutRooms > 0 ? tr('{0} rooms open', [t.breakoutRooms]) : tr('Split the class into small groups')),
                onTap: () => then(() => showBreakoutDialog(context, s, onVisit: _enterBreakout)),
              ),
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text(t.timerEnd == null ? tr('Start a timer') : tr('Stop the timer')),
                onTap: () => then(t.timerEnd == null ? _pickTimer : t.stopTimer),
              ),
              ListTile(
                leading: const Icon(Icons.back_hand_outlined),
                title: Text(tr('Lower all hands and clear answers')),
                enabled: s.raisedHands.isNotEmpty || t.feedback.isNotEmpty,
                onTap: () {
                  s.lowerAllHands();
                  t.clearFeedback();
                },
              ),
              const Divider(),
              SwitchListTile(
                secondary: const Icon(Icons.door_front_door_outlined),
                title: Text(tr('Waiting room')),
                subtitle: Text(tr('Students wait until you let them in')),
                value: s.live?.waitingRoom ?? false,
                onChanged: (v) => _try(() => s.setWaitingRoom(v)),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.lock_outline),
                title: Text(tr('Lock the class')),
                subtitle: Text(tr('No more students can join')),
                value: s.live?.locked ?? false,
                onChanged: (v) => _try(() => s.setLocked(v)),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.center_focus_strong_outlined),
                title: Text(tr('Focus mode')),
                subtitle: Text(tr('Students see only you, not each other')),
                value: t.focus,
                onChanged: (v) => t.update(() => t.focus = v),
              ),
              ListTile(
                leading: const Icon(Icons.forum_outlined),
                title: Text(tr('Students can chat with')),
                trailing: DropdownButton<ChatMode>(
                  value: t.chatMode,
                  items: [
                    DropdownMenuItem(value: ChatMode.everyone, child: Text(tr('Everyone'))),
                    DropdownMenuItem(value: ChatMode.teacherOnly, child: Text(tr('Only the teacher'))),
                    DropdownMenuItem(value: ChatMode.off, child: Text(tr('Nobody'))),
                  ],
                  onChanged: (v) => t.update(() => t.chatMode = v!),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }

  /// Shown above the button bar, so a message never covers the button it talks about.
  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(m),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 84),
      ));

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 900;
    return Scaffold(
      backgroundColor: KinoraColors.charcoal,
      appBar: AppBar(
        backgroundColor: KinoraColors.teal,
        foregroundColor: Colors.white,
        title: Text(trMessage(widget.info.title)),
        actions: [
          if (s.tools.timerEnd != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ClassTimer(end: s.tools.timerEnd!, onStop: s.isStaff ? s.tools.stopTimer : null),
            ),
          if (s.live?.locked ?? false)
            Padding(padding: EdgeInsets.only(right: 8), child: Tooltip(message: tr('The class is locked'), child: Icon(Icons.lock))),
          if (s.recording)
            Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: KinoraColors.coral, borderRadius: BorderRadius.circular(20)),
              child: Row(children: [
                Icon(Icons.fiber_manual_record, size: 14, color: Colors.white),
                SizedBox(width: 4),
                Text(tr('Recording'), style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ]),
            ),
          if (widget.info.isTeacher)
            IconButton(
              tooltip: tr('Invite link'),
              icon: const Icon(Icons.share),
              onPressed: () => showInviteDialog(context, widget.info.title, widget.info.code),
            ),
          Center(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 16),
              child: Text(tr('Code {0}', [widget.info.code]), style: const TextStyle(color: Colors.white70)),
            ),
          ),
        ],
      ),
      body: _connecting
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.white)))
              : CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.keyA, alt: true): s.toggleMic,
                    const SingleActivator(LogicalKeyboardKey.keyV, alt: true): s.toggleCamera,
                    if (!s.isStaff) const SingleActivator(LogicalKeyboardKey.keyY, alt: true): s.toggleHand,
                  },
                  child: Focus(autofocus: true, child: _body(wide)),
                ),
    );
  }

  Widget _body(bool wide) => Column(children: [
                  if (s.announcement != null)
                    MaterialBanner(
                      leading: const Icon(Icons.campaign),
                      content: Text(s.announcement!),
                      actions: [TextButton(onPressed: () => setState(() => s.announcement = null), child: Text(tr('OK')))],
                    ),
                  Expanded(
                    child: wide
                        ? Row(children: [
                            Expanded(child: _stage()),
                            SizedBox(width: 340, child: _sidePanel()),
                          ])
                        : _stage(),
                  ),
                  _controls(wide),
                ]);

  /// Students in focus mode see only the teacher, co-teachers and themselves.
  bool _maySee(Participant p) => !s.tools.focus || s.isStaff || s.isStaffParticipant(p);

  Participant? _byIdentity(String? identity) =>
      identity == null ? null : (identity == s.me?.identity ? s.me : s.room.remoteParticipants[identity]);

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
    final speakers = s.students.where((p) => _maySee(p) && (p.isMicrophoneEnabled() || p.isCameraEnabled())).toList();
    // A student's shared screen shows when the teacher is not sharing.
    if (screen == null) {
      for (final p in s.students) {
        for (final pub in p.videoTrackPublications) {
          if (pub.source == TrackSource.screenShareVideo && !pub.muted && pub.track is VideoTrack) {
            screen = pub.track as VideoTrack;
          }
        }
      }
    }
    // A pinned person (this device) comes before the teacher's spotlight, then the teacher.
    final chosen = _byIdentity(_pinned) ?? _byIdentity(s.tools.spotlight);
    camera = (chosen != null && _maySee(chosen) ? cameraOf(chosen) : null) ??
        camera ??
        s.staff.map(cameraOf).nonNulls.firstOrNull;
    final main = screen ?? camera;
    if (_gallery && screen == null && !s.board.whiteboard) {
      final everyone = <Participant>[
        if (t != null && t != s.me) t,
        if (s.me != null) s.me!,
        // People with video or sound on come first.
        ...[...s.students.where(_maySee)]..sort((a, b) {
            int rank(Participant p) => p.isCameraEnabled() ? 0 : (p.isMicrophoneEnabled() ? 1 : 2);
            return rank(a) != rank(b) ? rank(a) - rank(b) : a.name.compareTo(b.name);
          }),
      ];
      return Stack(children: [
        Positioned.fill(
          child: Gallery(
            people: everyone,
            meIdentity: s.me?.identity,
            onTap: (p) => setState(() {
              _pinned = p.identity;
              _gallery = false;
            }),
          ),
        ),
        Positioned.fill(child: ReactionsOverlay(tools: s.tools)),
      ]);
    }
    final studentCams = <MapEntry<String, VideoTrack>>[
      if (!s.isTeacher && cameraOf(s.me) != null) MapEntry(tr('Me'), cameraOf(s.me)!),
      for (final p in s.students)
        if (_maySee(p) && cameraOf(p) != null) MapEntry(p.name, cameraOf(p)!),
    ];
    return Stack(children: [
      // Zoom: pinch, Ctrl + mouse wheel, or the + / - buttons. Zoom is only on this device.
      Positioned.fill(
        child: ListenableBuilder(
          listenable: s.board,
          builder: (context, _) => InteractiveViewer(
            transformationController: _zoom,
            minScale: 1,
            maxScale: 5,
            panEnabled: !s.board.drawing,
            child: BoardView(
              board: s.board,
              background: main != null
                  ? VideoTrackRenderer(main, fit: VideoViewFit.contain)
                  : Center(
                      child: Text(
                          t == null
                              ? tr('Waiting for the teacher to join...')
                              : s.lowData
                                  ? tr('Camera videos are hidden to save data')
                                  : tr('The teacher\'s camera is off'),
                          style: const TextStyle(color: Colors.white70, fontSize: 18)),
                    ),
            ),
          ),
        ),
      ),
      Positioned(
        right: 12,
        top: 12,
        child: Material(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: tr('Zoom in'), color: Colors.white, icon: const Icon(Icons.zoom_in), onPressed: () => _zoomBy(1.25)),
            IconButton(tooltip: tr('Zoom out'), color: Colors.white, icon: const Icon(Icons.zoom_out), onPressed: () => _zoomBy(0.8)),
            IconButton(
                tooltip: tr('Fit to screen'),
                color: Colors.white,
                icon: const Icon(Icons.fit_screen),
                onPressed: () => _zoom.value = Matrix4.identity()),
          ]),
        ),
      ),
      if (s.board.drawing)
        Positioned(top: 8, left: 0, right: 70, child: Center(child: BoardToolbar(board: s.board))),
      // Above the row of student videos when there is one.
      Positioned(bottom: studentCams.isEmpty ? 8 : 128, left: 0, right: 0, child: Center(child: BoardPages(board: s.board))),
      if (screen != null && camera != null)
        Positioned(right: 12, bottom: 12, width: 220, height: 124, child: _tile(camera, chosen != null && camera == cameraOf(chosen) ? chosen.name : t?.name ?? tr('Teacher'))),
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
          top: s.board.drawing ? 64 : 12,
          child: Wrap(spacing: 8, children: [
            for (final p in speakers.take(4)) Chip(avatar: const Icon(Icons.mic, size: 16), label: Text(p.name)),
          ]),
        ),
      if (_byIdentity(_pinned) != null)
        Positioned(
          right: 70,
          top: 12,
          child: ActionChip(
            avatar: const Icon(Icons.push_pin, size: 16),
            label: Text(tr('Unpin {0}', [_byIdentity(_pinned)!.name])),
            onPressed: () => setState(() => _pinned = null),
          ),
        ),
      Positioned.fill(child: ReactionsOverlay(tools: s.tools)),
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

  void _studentWhiteboard() {
    if (!s.board.canDraw) {
      return _snack(s.board.whiteboard
          ? tr('You can watch the whiteboard. Raise your hand and the teacher can let you draw.')
          : tr('The whiteboard shows here when the teacher opens it. Raise your hand to ask to draw.'));
    }
    if (!s.board.whiteboard) return _snack(tr('The teacher has closed the whiteboard. You can draw when it opens again.'));
    s.board.toggleAnnotating();
  }

  Widget _controls(bool wide) {
    final me = s.me;
    final micOn = me?.isMicrophoneEnabled() ?? false;
    final camOn = me?.isCameraEnabled() ?? false;
    final buttons = <Widget>[
      _btn(micOn ? Icons.mic : Icons.mic_off, micOn ? tr('Mute') : tr('Unmute'),
          s.canSpeak ? s.toggleMic : () => _snack(tr('Raise your hand and the teacher can let you speak.')),
          active: micOn, disabled: !s.canSpeak),
      _btn(camOn ? Icons.videocam : Icons.videocam_off, camOn ? tr('Stop video') : tr('Start video'),
          s.canSpeak ? s.toggleCamera : () => _snack(tr('Raise your hand and the teacher can let you turn on your camera.')),
          active: camOn, disabled: !s.canSpeak),
      if (!s.isStaff) _btn(Icons.back_hand, s.handUp ? tr('Lower hand') : tr('Raise hand'), s.toggleHand, active: s.handUp),
      if (!wide)
        _btn(Icons.forum_outlined, s.unread + (s.live?.waiting.length ?? 0) > 0 ? tr('Chat & more •') : tr('Chat & more'), _openPanelSheet),
      if (!s.isStaff && s.tools.myRoom != null)
        _btn(Icons.groups_2, tr('Join room {0}', [s.tools.myRoom]), () => _enterBreakout(s.tools.myRoom!), active: true),
      if (!s.isTeacher)
        _btn(Icons.developer_board, s.board.drawing ? tr('Hide pens') : tr('Whiteboard'), _studentWhiteboard,
            active: s.board.drawing, disabled: !s.board.canDraw),
      if (s.isStaff) _btn(Icons.construction, tr('Class tools'), _openTools, active: s.tools.breakoutRooms > 0),
      _btn(Icons.add_reaction_outlined, tr('React'), () => showReactionPicker(context, s.tools)),
      _btn(_gallery ? Icons.person : Icons.grid_view, _gallery ? tr('Speaker view') : tr('Gallery view'),
          () => setState(() => _gallery = !_gallery), active: _gallery),
      if (!s.isStaff && s.canShare) ...[
        if (canShareScreen)
          _btn(Icons.present_to_all, s.isSharingScreen ? tr('Stop share') : tr('Share screen'), _toggleScreenShare,
              active: s.isSharingScreen),
        _btn(Icons.attach_file, tr('Share file'), _shareFile),
      ],
      if (s.isTeacher) ...[
        _btn(Icons.draw, s.board.annotating ? tr('Hide pens') : tr('Draw'), s.board.toggleAnnotating, active: s.board.annotating),
        _btn(Icons.developer_board, s.board.whiteboard ? tr('Close board') : tr('Whiteboard'),
            () => s.board.setWhiteboard(!s.board.whiteboard), active: s.board.whiteboard),
        _btn(s.board.allMayDraw ? Icons.edit : Icons.edit_off,
            s.board.allMayDraw ? tr('Student draw: on') : tr('Student draw: off'), () => s.board.setAllMayDraw(!s.board.allMayDraw),
            active: s.board.allMayDraw),
        _btn(s.studentsMayShare ? Icons.screen_share : Icons.stop_screen_share,
            s.studentsMayShare ? tr('Student share: on') : tr('Student share: off'), () => s.setStudentsMayShare(!s.studentsMayShare),
            active: s.studentsMayShare),
      ],
      if (s.isStaff) ...[
        if (canShareScreen)
          _btn(Icons.present_to_all, s.isSharingScreen ? tr('Stop share') : tr('Share screen'), _toggleScreenShare,
            active: s.isSharingScreen),
        _btn(Icons.attach_file, tr('Share file'), _shareFile),
        _btn(Icons.add_link, tr('Share link'), _shareLink),
        _btn(Icons.volume_off, tr('Mute all'), s.muteAll),
        _btn(s.studentsMayUnmute ? Icons.record_voice_over : Icons.voice_over_off,
            s.studentsMayUnmute ? tr('Unmute: on') : tr('Unmute: off'), () => s.setStudentsMayUnmute(!s.studentsMayUnmute),
            active: s.studentsMayUnmute),
        _btn(Icons.fiber_manual_record, s.recording ? tr('Stop rec.') : tr('Record'), _toggleRecording, active: s.recording),
      ],
      _btn(Icons.tune, tr('Settings'), () => showDeviceSettings(context, s)),
    ];
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Flexible(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: buttons))),
        // Always in sight, however many buttons there are.
        _btn(Icons.call_end, tr('Leave'), _leave, danger: true),
      ]),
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
    _sheetOpen = true;
    if (_panel == _Panel.chat) s.unread = 0;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.75,
        child: ListenableBuilder(listenable: s, builder: (_, __) => _sidePanel()),
      ),
    ).whenComplete(() => _sheetOpen = false);
  }

  Widget _sidePanel() {
    return StatefulBuilder(builder: (context, setLocal) {
      return Material(
        color: Theme.of(context).colorScheme.surface,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<_Panel>(
              showSelectedIcon: false,
              expandedInsets: EdgeInsets.zero,
              style: SegmentedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), textStyle: const TextStyle(fontSize: 13)),
              segments: [
                ButtonSegment(value: _Panel.chat, label: Text(s.unread > 0 ? tr('Chat {0}', [s.unread]) : tr('Chat'))),
                ButtonSegment(value: _Panel.files, label: Text(s.files.isEmpty ? tr('Files') : tr('Files {0}', [s.files.length]))),
                ButtonSegment(
                  value: _Panel.people,
                  label: Text([
                    tr('People'),
                    if (s.raisedHands.isNotEmpty) '✋${s.raisedHands.length}',
                    if (s.live?.waiting.isNotEmpty ?? false) '⏳${s.live!.waiting.length}',
                  ].join(' ')),
                ),
                ButtonSegment(value: _Panel.polls, label: Text(tr('Polls'))),
              ],
              selected: {_panel},
              onSelectionChanged: (v) {
                setState(() => _panel = v.first);
                if (_panel == _Panel.chat) s.unread = 0;
                setLocal(() {});
              },
            ),
          ),
          Expanded(
            child: switch (_panel) {
              _Panel.chat => _chatView(),
              _Panel.files => _filesView(),
              _Panel.people => _peopleView(),
              _Panel.polls => _pollsView(),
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
                    text: m.to == null
                        ? '${m.from}: '
                        : m.mine
                            ? tr('Me to {0} (private): ', [m.to])
                            : tr('{0} to me (private): ', [m.from]),
                    style: TextStyle(fontWeight: FontWeight.w700, color: m.mine ? KinoraColors.coral : KinoraColors.tealLight),
                  ),
                  TextSpan(text: m.text),
                ])),
              );
            },
          ),
        ),
        if (!s.isStaff && s.tools.chatMode == ChatMode.off)
          Padding(padding: EdgeInsets.all(16), child: Text(tr('The teacher turned chat off.')))
        else ...[
          Row(children: [
            const SizedBox(width: 14),
            Text(tr('To: ')),
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                underline: const SizedBox.shrink(),
                value: _chatTarget ?? '',
                items: [
                  if (s.isStaff || s.tools.chatMode == ChatMode.everyone) DropdownMenuItem(value: '', child: Text(tr('Everyone'))),
                  if (!s.isTeacher) DropdownMenuItem(value: 'staff', child: Text(tr('Teacher (private)'))),
                  if (s.isStaff)
                    for (final p in s.students) DropdownMenuItem(value: p.identity, child: Text(tr('{0} (private)', [p.name]), overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _chatTo = v == '' ? null : v),
              ),
            ),
            IconButton(tooltip: tr('Copy the chat'), icon: const Icon(Icons.copy, size: 20), onPressed: s.chat.isEmpty ? null : _copyChat),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: TextField(
              controller: _chatInput,
              decoration: InputDecoration(
                hintText: _chatTarget == null ? tr('Message everyone') : tr('Private message'),
                suffixIcon: IconButton(icon: const Icon(Icons.send), onPressed: _sendChat),
              ),
              onSubmitted: (_) => _sendChat(),
            ),
          ),
        ],
      ]);

  /// The chosen receiver, or a valid one if that person left or the teacher changed the chat rules.
  String? get _chatTarget {
    if (s.isStaff) return _chatTo == 'staff' && !s.isTeacher || s.room.remoteParticipants.containsKey(_chatTo) ? _chatTo : null;
    return s.tools.chatMode == ChatMode.teacherOnly || _chatTo == 'staff' ? 'staff' : null;
  }

  void _sendChat() {
    final to = _chatTarget;
    switch (to) {
      case null:
        s.sendChat(_chatInput.text);
      case 'staff':
        s.sendChat(_chatInput.text, to: [for (final p in s.staff) p.identity], toName: tr('Teacher'));
      default:
        s.sendChat(_chatInput.text, to: [to], toName: s.room.remoteParticipants[to]?.name);
    }
    _chatInput.clear();
  }

  void _copyChat() {
    Clipboard.setData(ClipboardData(
        text: s.chat.map((m) => '${m.from}${m.to == null ? '' : ' (private)'}: ${m.text}').join('\n')));
    _snack(tr('Chat copied. Paste it into a note or message to keep it.'));
  }

  Widget _pollsView() {
    final polls = s.tools.polls;
    return ListView(children: [
      if (s.isStaff)
        Padding(
          padding: const EdgeInsets.all(8),
          child: FilledButton.icon(onPressed: () => showNewPoll(context, s.tools), icon: const Icon(Icons.add), label: Text(tr('New poll or quiz'))),
        ),
      if (polls.isEmpty)
        Padding(padding: EdgeInsets.all(24), child: Text(tr('Questions from the teacher appear here.'), textAlign: TextAlign.center)),
      for (final p in polls)
        PollCard(
          key: ValueKey(p.id),
          tools: s.tools,
          poll: p,
          voters: s.students.length,
          names: {for (final x in s.students) x.identity: x.name},
        ),
    ]);
  }

  Widget _filesView() {
    if (s.files.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(s.isTeacher ? tr('Use "Share file" to send a PPT, PDF, Word file or image to the class.') : tr('Files your teacher shares appear here.'),
              textAlign: TextAlign.center),
        ),
      );
    }
    return ListView(children: [
      for (final f in s.files)
        ListTile(
          leading: Icon(_fileIcon(f.name), color: KinoraColors.teal),
          title: Text(f.name),
          subtitle: Text(f.size == 0 ? tr('Link') : tr('{0} MB', [(f.size / 1024 / 1024).toStringAsFixed(1)])),
          trailing: Icon(f.size == 0 ? Icons.open_in_new : Icons.download),
          onTap: () => isImageName(f.name)
              ? Navigator.of(context).push(MaterialPageRoute(builder: (_) => ImageViewer(url: f.url, title: f.name)))
              : launchUrl(Uri.parse(f.url), mode: LaunchMode.externalApplication),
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
    // Raised hands first, in the order they went up.
    final hands = s.raisedHands.toList();
    int order(Participant p) => hands.contains(p.identity) ? hands.indexOf(p.identity) : hands.length;
    final students = s.students.where(_maySee).toList()
      ..sort((a, b) => order(a) != order(b) ? order(a) - order(b) : a.name.compareTo(b.name));
    final waiting = s.live?.waiting ?? const <MapEntry<String, String>>[];
    return ListView(children: [
      if (waiting.isNotEmpty) ...[
        ListTile(
          title: Text(tr('{0} in the waiting room', [waiting.length]), style: const TextStyle(fontWeight: FontWeight.w700)),
          trailing: TextButton(onPressed: () => _try(s.admit), child: Text(tr('Let all in'))),
        ),
        for (final w in waiting)
          ListTile(
            leading: const Icon(Icons.hourglass_top),
            title: Text(w.value),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: tr('Do not let in'), icon: const Icon(Icons.close), onPressed: () => _try(() => s.removeFromClass(w.key))),
              IconButton(tooltip: tr('Let in'), icon: const Icon(Icons.check), onPressed: () => _try(() => s.admit([w.key]))),
            ]),
          ),
        const Divider(),
      ],
      ListTile(
        leading: const Icon(Icons.school),
        title: Text(s.teacher?.name ?? tr('Teacher (not joined yet)')),
        subtitle: Text(tr('Teacher')),
      ),
      ListTile(title: Text(s.tools.focus && !s.isStaff ? tr('Focus mode is on') : students.length == 1 ? tr('1 student') : tr('{0} students', [students.length]), style: const TextStyle(fontWeight: FontWeight.w700))),
      for (final p in students)
        ListTile(
          leading: Icon(s.raisedHands.contains(p.identity) ? Icons.back_hand : Icons.person_outline,
              color: s.raisedHands.contains(p.identity) ? KinoraColors.coral : null),
          title: Text('${p.name}${s.tools.feedback[p.identity] == null ? '' : ' ${s.tools.feedback[p.identity]}'}'),
          subtitle: Row(children: [
            if (s.isCoTeacher(p)) Flexible(child: Text('${tr('Co-teacher')}  ', overflow: TextOverflow.ellipsis)),
            if (s.tools.roomOf(p.identity) != null) Text('${tr('Room {0}', [s.tools.roomOf(p.identity)])}  '),
            Icon(p.isMicrophoneEnabled() ? Icons.mic : Icons.mic_off, size: 16),
            const SizedBox(width: 6),
            Icon(p.isCameraEnabled() ? Icons.videocam : Icons.videocam_off, size: 16),
          ]),
          trailing: !s.isStaff
              ? IconButton(
                  tooltip: _pinned == p.identity ? tr('Unpin') : tr('Pin (show large for me)'),
                  icon: Icon(_pinned == p.identity ? Icons.push_pin : Icons.push_pin_outlined),
                  onPressed: () => setState(() => _pinned = _pinned == p.identity ? null : p.identity),
                )
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  if (s.board.whiteboard)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: s.board.mayDraw(p.identity) ? tr('Stop drawing on the whiteboard') : tr('Let draw on the whiteboard'),
                      icon: Icon(s.board.mayDraw(p.identity) ? Icons.edit : Icons.edit_off),
                      onPressed: () => s.board.setMayDraw(p.identity, !s.board.mayDraw(p.identity)),
                    ),
                  IconButton(
                    tooltip: p.isMicrophoneEnabled() ? tr('Mute mic') : tr('Let speak (turns mic on)'),
                    icon: Icon(p.isMicrophoneEnabled() ? Icons.mic_off : Icons.mic),
                    onPressed: () => p.isMicrophoneEnabled() ? s.muteMic(p.identity) : s.invite(p.identity),
                  ),
                  IconButton(
                    tooltip: p.isCameraEnabled() ? tr('Turn camera off') : tr('Ask to turn camera on'),
                    icon: Icon(p.isCameraEnabled() ? Icons.videocam_off : Icons.videocam),
                    onPressed: () => p.isCameraEnabled() ? s.stopVideo(p.identity) : s.askCamera(p.identity),
                  ),
                  _personMenu(p),
                ]),
        ),
    ]);
  }

  Widget _personMenu(RemoteParticipant p) {
    final co = s.isCoTeacher(p);
    final mayShare = s.studentsMayShare || s.allowedSharers.contains(p.identity);
    final spotlit = s.tools.spotlight == p.identity;
    return PopupMenuButton<String>(
      tooltip: tr('More for {0}', [p.name]),
      onSelected: (v) {
        switch (v) {
          case 'pin':
            setState(() => _pinned = _pinned == p.identity ? null : p.identity);
          case 'spot':
            s.tools.update(() => s.tools.spotlight = spotlit ? null : p.identity);
          case 'share':
            s.isScreenSharing(p) ? s.stopStudentShare(p.identity) : s.setStudentShare(p.identity, !mayShare);
          case 'chat':
            setState(() {
              _chatTo = p.identity;
              _panel = _Panel.chat;
            });
          case 'hand':
            s.lowerHand(p.identity);
          case 'co':
            _try(() => s.setCoTeacher(p.identity, !co));
          case 'remove':
            _confirmRemove(p);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: 'pin', child: Text(_pinned == p.identity ? tr('Unpin') : tr('Pin for me'))),
        PopupMenuItem(value: 'spot', child: Text(spotlit ? tr('Stop spotlight') : tr('Spotlight for everyone'))),
        if (!co)
          PopupMenuItem(
            value: 'share',
            child: Text(s.isScreenSharing(p)
                ? tr('Stop their screen share')
                : mayShare
                    ? tr('Stop allowing to share')
                    : tr('Allow to share screen and files')),
          ),
        PopupMenuItem(value: 'chat', child: Text(tr('Private message'))),
        if (s.raisedHands.contains(p.identity)) PopupMenuItem(value: 'hand', child: Text(tr('Lower hand'))),
        if (s.isTeacher) PopupMenuItem(value: 'co', child: Text(co ? tr('Stop being co-teacher') : tr('Make co-teacher'))),
        if (s.isTeacher || !co) PopupMenuItem(value: 'remove', child: Text(tr('Remove from class'))),
      ],
    );
  }

  Future<void> _confirmRemove(RemoteParticipant p) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Remove {0}?', [p.name])),
        content: Text(tr('They can join again unless you lock the class or block them in Students & attendance.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Remove'))),
        ],
      ),
    );
    if (yes == true) await _try(() => s.removeFromClass(p.identity));
  }
}
