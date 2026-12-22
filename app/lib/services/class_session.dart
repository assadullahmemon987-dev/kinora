import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:livekit_client/livekit_client.dart';
import 'api.dart';
import 'board.dart';
import '../platform.dart';

/// One chat line in the class.
class ChatLine {
  ChatLine(this.from, this.text, this.mine);
  final String from, text;
  final bool mine;
}

/// Wraps the LiveKit room with Kinora's class rules:
/// - teacher video capped at about 540p to keep data use inside the free 10 TB
/// - students join with camera and mic off and speak only when invited
/// - chat, raise hand, mute all and the recording badge travel as data messages
class ClassSession extends ChangeNotifier {
  ClassSession(this.info);
  final JoinInfo info;
  static const _topic = 'kinora';

  late final Room room = Room(
    roomOptions: const RoomOptions(
      adaptiveStream: true,
      dynacast: true,
      defaultCameraCaptureOptions: CameraCaptureOptions(params: VideoParametersPresets.h540_169),
      defaultVideoPublishOptions: VideoPublishOptions(simulcast: true),
      defaultScreenShareCaptureOptions: ScreenShareCaptureOptions(params: VideoParametersPresets.screenShareH720FPS15),
    ),
  );
  EventsListener<RoomEvent>? _listener;

  final List<ChatLine> chat = [];
  final Set<String> raisedHands = {};
  final List<SharedFile> files = [];
  bool handUp = false;
  bool canSpeak = false;
  bool recording = false;
  /// Teacher setting: when true, every student may turn their own mic and camera on.
  bool studentsMayUnmute = false;
  /// Set when the teacher asks this student to turn on their camera.
  bool cameraRequested = false;
  String? notice;
  /// Set when the class ended for this device (signed in elsewhere, removed, etc.).
  String? endedReason;

  bool get isTeacher => info.isTeacher;

  /// Whiteboard and annotations (everyone sees; the teacher decides which students draw).
  late final BoardModel board = BoardModel(
    isTeacher: info.isTeacher,
    myId: () => me?.identity,
    send: (msg, {reliable = true, to}) => _send(msg, to: to, reliable: reliable),
  );

  /// Redraws the buttons when the board opens or closes or permissions change,
  /// but not for every point drawn.
  Object? _boardMode;
  void _onBoard() {
    final mode = (board.whiteboard, board.annotating, board.canDraw, board.allMayDraw, board.drawExceptions.join(','));
    if (mode == _boardMode) return;
    _boardMode = mode;
    notifyListeners();
  }

  /// Student may share their screen and files (teacher decides).
  bool canShare = false;
  /// Teacher setting: every student may share.
  bool studentsMayShare = false;
  final Set<String> allowedSharers = {};
  LocalParticipant? get me => room.localParticipant;

  bool isTeacherParticipant(Participant p) {
    try {
      return (jsonDecode(p.metadata ?? '{}') as Map)['role'] == 'teacher';
    } catch (_) {
      return false;
    }
  }

  Participant? get teacher {
    if (isTeacher) return me;
    for (final p in room.remoteParticipants.values) {
      if (isTeacherParticipant(p)) return p;
    }
    return null;
  }

  List<RemoteParticipant> get students =>
      room.remoteParticipants.values.where((p) => !isTeacherParticipant(p)).toList();

  Future<void> connect() async {
    board.addListener(_onBoard);
    _listener = room.createListener();
    _listener!
      ..on<DataReceivedEvent>(_onData)
      ..on<ParticipantConnectedEvent>((e) {
        // Tell late joiners that the class is being recorded.
        if (!isTeacher) return;
        final to = [e.participant.identity];
        if (recording) _send({'t': 'rec', 'on': true}, to: to);
        if (studentsMayUnmute) _send({'t': 'cmd', 'a': 'allow-unmute', 'on': true}, to: to);
        if (studentsMayShare) _send({'t': 'cmd', 'a': 'allow-share', 'on': true}, to: to);
        board.syncTo(e.participant.identity);
        for (final f in files) {
          _send({'t': 'file', ...f.toJson()}, to: to);
        }
      })
      ..on<RoomDisconnectedEvent>((e) {
        endedReason = switch (e.reason) {
          DisconnectReason.duplicateIdentity => 'Your account was signed in on another device, so you were signed out here.',
          DisconnectReason.participantRemoved => 'The teacher removed you from the class.',
          DisconnectReason.clientInitiated => null,
          _ => 'You were disconnected from the class.',
        };
        notifyListeners();
      })
      ..on<ParticipantDisconnectedEvent>((e) {
        raisedHands.remove(e.participant.identity);
        notifyListeners();
      });
    room.addListener(notifyListeners);
    await room.connect(info.url, info.token);
    if (isTeacher) {
      canSpeak = true;
      await board.announce();
      // A missing or busy mic/camera must not stop the class from starting.
      final problems = <String>[];
      try {
        await me?.setMicrophoneEnabled(true);
      } catch (_) {
        problems.add('microphone');
      }
      try {
        await me?.setCameraEnabled(true);
      } catch (_) {
        problems.add('camera');
      }
      if (problems.isNotEmpty) {
        notice = 'No ${problems.join(' or ')} found (or permission was denied). '
            'The class has started; you can still share your screen and chat.';
      }
    }
    notifyListeners();
  }

  Future<void> leave() async {
    board.dispose();
    await _listener?.dispose();
    room.removeListener(notifyListeners);
    await room.disconnect();
    await room.dispose();
  }

  // ----- data messages -----

  Future<void> _send(Map<String, dynamic> msg, {List<String>? to, bool reliable = true}) async {
    try {
      await me?.publishData(utf8.encode(jsonEncode(msg)), reliable: reliable, topic: _topic, destinationIdentities: to);
    } catch (_) {
      // A lost drawing point or laser update is not worth stopping the class for.
    }
  }

  void _onData(DataReceivedEvent e) {
    if (e.topic != _topic) return;
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(utf8.decode(e.data)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final sender = e.participant;
    final fromTeacher = sender != null && isTeacherParticipant(sender);
    if (fromTeacher) {
      final could = board.canDraw;
      if (board.handle(msg)) {
        if (could != board.canDraw) {
          notice = board.canDraw
              ? 'The teacher allowed you to draw. Tap Whiteboard to start.'
              : 'The teacher turned off drawing for you.';
          notifyListeners();
        }
        return;
      }
    } else if (sender != null && board.handleStudent(msg, sender.identity)) {
      return;
    }
    switch (msg['t']) {
      case 'chat':
        chat.add(ChatLine(sender?.name ?? 'Someone', '${msg['text']}', false));
      case 'hand':
        if (sender != null) {
          msg['up'] == true ? raisedHands.add(sender.identity) : raisedHands.remove(sender.identity);
        }
      case 'file':
        if (sender != null && msg['url'] is String && (msg['url'] as String).startsWith('https://')) {
          final f = SharedFile.fromJson(msg);
          if (!files.any((x) => x.url == f.url)) files.insert(0, f);
          notice = '${fromTeacher ? 'The teacher' : sender.name} shared ${f.name}';
        }
      case 'rec':
        if (fromTeacher) recording = msg['on'] == true;
      case 'cmd':
        if (fromTeacher) _onTeacherCommand('${msg['a']}', msg);
    }
    notifyListeners();
  }

  Future<void> _onTeacherCommand(String action, Map<String, dynamic> msg) async {
    switch (action) {
      case 'allow-unmute':
        studentsMayUnmute = msg['on'] == true;
        canSpeak = studentsMayUnmute;
        if (!canSpeak) {
          await me?.setMicrophoneEnabled(false);
          await me?.setCameraEnabled(false);
        }
        notice = studentsMayUnmute
            ? 'The teacher allowed everyone to unmute. Use the mic button to talk.'
            : 'The teacher turned off unmuting for students.';
      case 'mute-all':
        await me?.setMicrophoneEnabled(false);
        if (!studentsMayUnmute) canSpeak = false;
        notice = 'The teacher muted everyone.';
      case 'mute-mic':
        await me?.setMicrophoneEnabled(false);
        notice = 'The teacher turned your mic off.';
      case 'stop-video':
        await me?.setCameraEnabled(false);
        notice = 'The teacher turned your camera off.';
      case 'stop-speak':
        canSpeak = studentsMayUnmute;
        await me?.setMicrophoneEnabled(false);
        await me?.setCameraEnabled(false);
        notice = 'The teacher turned your mic and camera off.';
      case 'allow-share':
        canShare = msg['on'] == true;
        if (!canShare && isSharingScreen) await stopScreenShare();
        notice = canShare
            ? 'The teacher allowed you to share your screen and files.'
            : 'Sharing was turned off by the teacher.';
      case 'stop-share':
        if (isSharingScreen) await stopScreenShare();
        notice = 'The teacher stopped your screen share.';
      case 'ask-camera':
        canSpeak = true;
        cameraRequested = true;
      case 'invite':
        canSpeak = true;
        handUp = false;
        try {
          await me?.setMicrophoneEnabled(true);
          notice = 'The teacher invited you to speak. Your mic is on.';
        } catch (_) {
          notice = 'The teacher invited you to speak, but no microphone was found.';
        }
    }
    notifyListeners();
  }

  // ----- actions -----

  Future<void> sendChat(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    chat.add(ChatLine('Me', t, true));
    notifyListeners();
    await _send({'t': 'chat', 'text': t.length > 500 ? t.substring(0, 500) : t});
  }

  Future<void> toggleHand() async {
    handUp = !handUp;
    notifyListeners();
    await _send({'t': 'hand', 'up': handUp});
  }

  Future<void> toggleMic() async {
    if (!canSpeak) return;
    try {
      await me?.setMicrophoneEnabled(!(me?.isMicrophoneEnabled() ?? false));
    } catch (_) {
      notice = 'No microphone found, or permission was denied.';
    }
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    if (!canSpeak) return;
    try {
      await me?.setCameraEnabled(!(me?.isCameraEnabled() ?? false));
    } catch (_) {
      notice = 'No camera found, or permission was denied.';
    }
    notifyListeners();
  }

  // Teacher only
  Future<void> muteAll() async {
    raisedHands.clear();
    notifyListeners();
    await _send({'t': 'cmd', 'a': 'mute-all'});
  }

  Future<void> invite(String identity) async {
    raisedHands.remove(identity);
    notifyListeners();
    await _send({'t': 'cmd', 'a': 'invite'}, to: [identity]);
  }

  Future<void> stopSpeaking(String identity) => _send({'t': 'cmd', 'a': 'stop-speak'}, to: [identity]);
  Future<void> muteMic(String identity) => _send({'t': 'cmd', 'a': 'mute-mic'}, to: [identity]);
  Future<void> stopVideo(String identity) => _send({'t': 'cmd', 'a': 'stop-video'}, to: [identity]);
  Future<void> askCamera(String identity) => _send({'t': 'cmd', 'a': 'ask-camera'}, to: [identity]);

  Future<void> setStudentsMayShare(bool on) async {
    studentsMayShare = on;
    if (!on) allowedSharers.clear();
    notifyListeners();
    await _send({'t': 'cmd', 'a': 'allow-share', 'on': on});
  }

  Future<void> setStudentShare(String identity, bool on) async {
    on ? allowedSharers.add(identity) : allowedSharers.remove(identity);
    notifyListeners();
    await _send({'t': 'cmd', 'a': 'allow-share', 'on': on}, to: [identity]);
  }

  Future<void> stopStudentShare(String identity) => _send({'t': 'cmd', 'a': 'stop-share'}, to: [identity]);

  bool isScreenSharing(Participant p) =>
      p.videoTrackPublications.any((pub) => pub.source == TrackSource.screenShareVideo && !pub.muted);

  Future<void> setStudentsMayUnmute(bool on) async {
    studentsMayUnmute = on;
    notifyListeners();
    await _send({'t': 'cmd', 'a': 'allow-unmute', 'on': on});
  }

  Future<void> acceptCameraRequest(bool yes) async {
    cameraRequested = false;
    if (yes) {
      try {
        await me?.setCameraEnabled(true);
      } catch (_) {
        notice = 'No camera found, or permission was denied.';
      }
    }
    notifyListeners();
  }

  Future<void> setRecording(bool on) async {
    recording = on;
    notifyListeners();
    await _send({'t': 'rec', 'on': on});
  }

  Future<void> shareFile(String name, List<int> bytes) async {
    final f = await KinoraApi.uploadFile(info, name, bytes);
    files.insert(0, f);
    notifyListeners();
    await _send({'t': 'file', ...f.toJson()});
  }

  /// Shares a Google Drive (or other https) link as a class file entry.
  Future<void> shareLink(String title, String url) async {
    final f = SharedFile(title, url, 0);
    files.insert(0, f);
    notifyListeners();
    await _send({'t': 'file', ...f.toJson()});
  }

  bool get isSharingScreen => me?.isScreenShareEnabled() ?? false;

  /// Windows: pass the chosen screen or window id. Android: no id needed.
  Future<void> startScreenShare({String? sourceId}) async {
    if (isAndroidApp) {
      // Android needs a foreground notification while the screen is captured.
      final ok = await FlutterBackground.initialize(
        androidConfig: const FlutterBackgroundAndroidConfig(
          notificationTitle: 'Kinora',
          notificationText: 'Sharing your screen with the class',
        ),
      );
      if (ok) await FlutterBackground.enableBackgroundExecution();
    }
    await me?.setScreenShareEnabled(
      true,
      screenShareCaptureOptions: ScreenShareCaptureOptions(
        sourceId: sourceId,
        maxFrameRate: 15,
        params: VideoParametersPresets.screenShareH720FPS15,
      ),
    );
    notifyListeners();
  }

  Future<void> stopScreenShare() async {
    await me?.setScreenShareEnabled(false);
    if (isAndroidApp && FlutterBackground.isBackgroundExecutionEnabled) {
      await FlutterBackground.disableBackgroundExecution();
    }
    notifyListeners();
  }

  void clearNotice() => notice = null;
}
