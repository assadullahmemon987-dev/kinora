import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import '../platform.dart';
import '../services/api.dart';
import '../services/i18n.dart';
import '../services/class_session.dart';
import '../theme.dart';
import '../widgets/gallery.dart';
import '../widgets/reactions.dart';

/// A small group room. The main class stays connected in the background ([main]),
/// so messages from the teacher and "close all rooms" still arrive.
class BreakoutScreen extends StatefulWidget {
  const BreakoutScreen({super.key, required this.info, required this.main});
  final JoinInfo info;
  final ClassSession main;
  @override
  State<BreakoutScreen> createState() => _BreakoutScreenState();
}

class _BreakoutScreenState extends State<BreakoutScreen> {
  late final ClassSession s = ClassSession(widget.info);
  final _chatInput = TextEditingController();
  bool _connecting = true, _showChat = false, _closing = false;
  String? _error;

  int get _room => widget.info.breakout!;

  @override
  void initState() {
    super.initState();
    s.addListener(_onChange);
    widget.main.addListener(_onChange);
    _start();
  }

  Future<void> _start() async {
    await widget.main.pauseMedia(true);
    try {
      await s.connect();
    } catch (_) {
      _error = tr('Could not connect to the breakout room. Go back and try again.');
    }
    if (mounted) setState(() => _connecting = false);
  }

  void _onChange() {
    if (!mounted || _closing) return;
    // The teacher closed the rooms, moved this student, or the main class ended.
    final moved = !widget.main.isStaff && widget.main.tools.myRoom != _room;
    if (widget.main.tools.breakoutRooms < _room || moved || s.endedReason != null || widget.main.endedReason != null) {
      return _back();
    }
    final n = s.notice;
    if (n != null) {
      s.clearNotice();
      _snack(n);
    }
    if (_showChat) s.unread = 0;
    setState(() {});
  }

  void _back() {
    if (_closing || !mounted) return;
    _closing = true;
    // Also closes a dialog that is open on top of this room.
    final me = ModalRoute.of(context);
    Navigator.of(context)
      ..popUntil((r) => r == me)
      ..pop();
  }

  @override
  void dispose() {
    s.removeListener(_onChange);
    widget.main.removeListener(_onChange);
    s.leave();
    widget.main.pauseMedia(false);
    _chatInput.dispose();
    super.dispose();
  }

  // Floating above the buttons, so they stay usable.
  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), behavior: SnackBarBehavior.floating, margin: const EdgeInsets.fromLTRB(16, 0, 16, 84)));

  Future<void> _share() async {
    try {
      if (s.isSharingScreen) return await s.stopScreenShare();
      String? source;
      if (isWindowsApp) {
        final picked = await showDialog<rtc.DesktopCapturerSource>(
            context: context, builder: (_) => ScreenSelectDialog(titleText: tr('Choose what to share with your group')));
        if (picked == null) return;
        source = picked.id;
      }
      await s.startScreenShare(sourceId: source);
    } catch (e) {
      _snack(tr('Screen sharing could not start: {0}', [e]));
    }
  }

  void _sendChat() {
    s.sendChat(_chatInput.text);
    _chatInput.clear();
  }

  @override
  Widget build(BuildContext context) {
    final timerEnd = widget.main.tools.timerEnd;
    return Scaffold(
      backgroundColor: KinoraColors.charcoal,
      appBar: AppBar(
        backgroundColor: KinoraColors.teal,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
        title: Text(trMessage(widget.info.title)),
        actions: [
          if (timerEnd != null) Padding(padding: const EdgeInsets.only(right: 12), child: ClassTimer(end: timerEnd)),
        ],
      ),
      body: _connecting
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              if (widget.main.announcement != null)
                MaterialBanner(
                  content: Text(widget.main.announcement!),
                  leading: const Icon(Icons.campaign),
                  actions: [TextButton(onPressed: () => setState(() => widget.main.announcement = null), child: Text(tr('OK')))],
                ),
              Expanded(child: _error != null ? Center(child: Text(_error!, style: const TextStyle(color: Colors.white))) : _stage()),
              if (_showChat) SizedBox(height: 240, child: _chat()),
              _controls(),
            ]),
    );
  }

  Widget _stage() {
    final people = <Participant>[if (s.me != null) s.me!, ...s.room.remoteParticipants.values];
    VideoTrack? screen;
    for (final p in s.room.remoteParticipants.values) {
      for (final pub in p.videoTrackPublications) {
        if (pub.source == TrackSource.screenShareVideo && !pub.muted && pub.track is VideoTrack) screen = pub.track as VideoTrack;
      }
    }
    return Stack(fit: StackFit.expand, children: [
      if (screen == null)
        Gallery(people: people, meIdentity: s.me?.identity)
      else
        Column(children: [
          Expanded(child: InteractiveViewer(maxScale: 5, child: VideoTrackRenderer(screen, fit: VideoViewFit.contain))),
          SizedBox(height: 120, child: Gallery(people: people, meIdentity: s.me?.identity)),
        ]),
      ReactionsOverlay(tools: s.tools),
    ]);
  }

  Widget _chat() => Material(
        color: Theme.of(context).colorScheme.surface,
        child: Column(children: [
          Expanded(
            child: ListView(reverse: true, padding: const EdgeInsets.all(12), children: [
              for (final m in s.chat.reversed)
                Text.rich(TextSpan(children: [
                  TextSpan(text: '${m.from}: ', style: TextStyle(fontWeight: FontWeight.w700, color: m.mine ? KinoraColors.coral : KinoraColors.tealLight)),
                  TextSpan(text: m.text),
                ])),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              controller: _chatInput,
              decoration: InputDecoration(hintText: tr('Message your group'), suffixIcon: IconButton(icon: const Icon(Icons.send), onPressed: _sendChat)),
              onSubmitted: (_) => _sendChat(),
            ),
          ),
        ]),
      );

  Widget _controls() {
    final mic = s.me?.isMicrophoneEnabled() ?? false;
    final cam = s.me?.isCameraEnabled() ?? false;
    final wide = MediaQuery.of(context).size.width >= 600;
    Widget btn(IconData icon, String label, VoidCallback onTap, {Color color = Colors.white}) => InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: wide ? 12 : 7, vertical: 4),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: color),
              const SizedBox(height: 4),
              Text(label, style: TextStyle(color: color, fontSize: 12)),
            ]),
          ),
        );
    return Container(
      color: Colors.black,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            btn(mic ? Icons.mic : Icons.mic_off, mic ? tr('Mute') : tr('Unmute'), s.toggleMic),
            btn(cam ? Icons.videocam : Icons.videocam_off, wide ? (cam ? tr('Stop video') : tr('Start video')) : tr('Video'), s.toggleCamera),
            if (canShareScreen) btn(Icons.present_to_all, s.isSharingScreen ? tr('Stop share') : (wide ? tr('Share screen') : tr('Share')), _share),
            btn(Icons.add_reaction_outlined, tr('React'), () => showReactionPicker(context, s.tools)),
            btn(Icons.forum_outlined, s.unread > 0 ? tr('Chat ({0})', [s.unread]) : tr('Chat'), () {
              s.unread = 0;
              setState(() => _showChat = !_showChat);
            }),
            if (!widget.main.isStaff)
              btn(Icons.help_outline, wide ? tr('Ask for help') : tr('Help'), () {
                widget.main.askForHelp(_room);
                _snack(tr('Your teacher was asked to come to your room.'));
              }),
            btn(Icons.logout, tr('Main class'), _back, color: KinoraColors.coral),
          ]),
        ),
      ),
    );
  }
}
