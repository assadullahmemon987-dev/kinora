import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:livekit_client/livekit_client.dart';
import 'api.dart';
import 'i18n.dart';
import 'board.dart';
import 'class_tools.dart';
import '../platform.dart';

/// One chat line in the class.
class ChatLine {
  ChatLine(this.from, this.text, this.mine, {this.to});
  final String from, text;
  final bool mine;

  /// Set on private messages: who it was sent to.
  final String? to;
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

  /// The teacher or a co-teacher: may use the class controls.
  bool get isStaff => isTeacher || (me != null && isStaffParticipant(me!));
  bool get inBreakout => info.breakout != null;

  /// Reactions, polls, timer, focus mode, breakout rooms.
  late final ClassTools tools = ClassTools(
    send: (msg, {to}) => _send(msg, to: to),
    myIdentity: () => me?.identity ?? '',
  );

  /// Waiting room, lock and waiting students (teacher and co-teachers).
  LiveInfo? live;
  Timer? _liveTimer;
  bool _wasStaff = false;

  /// Chat messages that arrived since the chat was last open.
  int unread = 0;

  /// Saves mobile data: no camera videos, only sound and shared screens.
  bool lowData = false;

  /// While this person is in a breakout room the main class stays connected but silent.
  bool mediaPaused = false;
  bool _micBefore = false, _cameraBefore = false;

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

  String _roleOf(Participant p) {
    try {
      return '${(jsonDecode(p.metadata ?? '{}') as Map)['role']}';
    } catch (_) {
      return '';
    }
  }

  bool isTeacherParticipant(Participant p) => _roleOf(p) == 'teacher';
  bool isCoTeacher(Participant p) => _roleOf(p) == 'coteacher';
  bool isStaffParticipant(Participant p) => isTeacherParticipant(p) || isCoTeacher(p);

  List<RemoteParticipant> get staff => room.remoteParticipants.values.where(isStaffParticipant).toList();

  /// Exactly one device tells newcomers the class state: the teacher's, or a co-teacher's while the teacher is away.
  bool _bringsUpToDate(Participant newcomer) {
    if (inBreakout) return false;
    if (isTeacher) return true;
    return isStaff && !staff.any((p) => p.identity != newcomer.identity && (isTeacherParticipant(p) || p.identity.compareTo(me!.identity) < 0));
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
        if (!_bringsUpToDate(e.participant)) return;
        final to = [e.participant.identity];
        if (recording) _send({'t': 'rec', 'on': true}, to: to);
        if (studentsMayUnmute) _send({'t': 'cmd', 'a': 'allow-unmute', 'on': true}, to: to);
        if (studentsMayShare) _send({'t': 'cmd', 'a': 'allow-share', 'on': true}, to: to);
        if (isTeacher) board.syncTo(e.participant.identity);
        tools.syncTo(e.participant.identity);
        for (final f in files) {
          _send({'t': 'file', ...f.toJson()}, to: to);
        }
      })
      ..on<TrackPublishedEvent>((_) => _applySubscriptions())
      ..on<TrackSubscribedEvent>((_) => _applySubscriptions())
      ..on<ParticipantMetadataUpdatedEvent>((_) => _checkRole())
      ..on<RoomDisconnectedEvent>((e) {
        endedReason = switch (e.reason) {
          DisconnectReason.duplicateIdentity => tr('Your account was signed in on another device, so you were signed out here.'),
          DisconnectReason.participantRemoved => tr('The teacher removed you from the class.'),
          DisconnectReason.roomDeleted => tr('The teacher ended the class.'),
          DisconnectReason.clientInitiated => null,
          _ => tr('You were disconnected from the class.'),
        };
        notifyListeners();
      })
      ..on<ParticipantDisconnectedEvent>((e) {
        raisedHands.remove(e.participant.identity);
        tools.left(e.participant.identity);
        notifyListeners();
      });
    room.addListener(notifyListeners);
    tools.addListener(notifyListeners);
    await room.connect(info.url, info.token);
    if (inBreakout) {
      // Small groups: everyone can talk and share.
      canSpeak = canShare = true;
      try {
        await me?.setMicrophoneEnabled(true);
      } catch (_) {
        notice = tr('No microphone found, or permission was denied.');
      }
    } else if (isTeacher) {
      canSpeak = true;
      await board.announce();
      // A missing or busy mic/camera must not stop the class from starting.
      final problems = <String>[];
      try {
        await me?.setMicrophoneEnabled(true);
      } catch (_) {
        problems.add(tr('microphone'));
      }
      try {
        await me?.setCameraEnabled(true);
      } catch (_) {
        problems.add(tr('camera'));
      }
      if (problems.isNotEmpty) {
        notice = tr('No {0} found (or permission was denied). The class has started; you can still share your screen and chat.', [problems.join(tr(' or '))]);
      }
    }
    _checkRole();
    notifyListeners();
  }

  /// Runs when joining and when the teacher makes this student a co-teacher (or stops it).
  void _checkRole() {
    if (inBreakout) return;
    if (isStaff && !_wasStaff) {
      _wasStaff = true;
      if (!isTeacher) {
        canSpeak = canShare = true;
        notice = tr('You are a co-teacher in this class.');
      }
      _refreshLive(first: true);
      _liveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _refreshLive());
    } else if (!isStaff && _wasStaff) {
      _wasStaff = false;
      _liveTimer?.cancel();
      live = null;
      canSpeak = studentsMayUnmute;
      canShare = studentsMayShare;
      if (!canSpeak) {
        me?.setMicrophoneEnabled(false);
        me?.setCameraEnabled(false);
      }
      notice = tr('You are no longer a co-teacher.');
    }
    notifyListeners();
  }

  Future<void> _refreshLive({bool first = false}) async {
    final LiveInfo info;
    try {
      info = await KinoraApi.live(this.info);
    } catch (_) {
      return; // Offline for a moment, or an older server without these features.
    }
    if (_left) return;
    if (first && tools.breakoutRooms == 0 && info.breakoutRooms > 0) {
      // The teacher's app was restarted while breakout rooms were open.
      tools.breakoutRooms = info.breakoutRooms;
      tools.breakoutAssign = info.breakoutAssign;
    }
    _setLive(info);
  }

  void _setLive(LiveInfo info) {
    final known = {for (final w in live?.waiting ?? const <MapEntry<String, String>>[]) w.key};
    final fresh = info.waiting.where((w) => !known.contains(w.key)).toList();
    if (fresh.isNotEmpty) {
      notice = fresh.length == 1 ? tr('{0} is in the waiting room.', [fresh.first.value]) : tr('{0} students are in the waiting room.', [fresh.length]);
    }
    live = info;
    notifyListeners();
  }

  // ----- waiting room, lock, end (teacher and co-teachers) -----

  Future<void> setWaitingRoom(bool on) async => _setLive(await KinoraApi.setLive(info, waitingRoom: on));
  Future<void> setLocked(bool on) async => _setLive(await KinoraApi.setLive(info, locked: on));
  Future<void> admit([List<String>? ids]) async => _setLive(await KinoraApi.admit(info, ids));

  /// [identity] is a participant identity; waiting students are removed with 's-' + their ID.
  Future<void> removeFromClass(String identity) async =>
      _setLive(await KinoraApi.removeFromClass(info, identity.replaceFirst('s-', '')));

  Future<void> setCoTeacher(String identity, bool on) =>
      KinoraApi.setCoTeacher(info.code, info.teacherKey!, identity.replaceFirst('s-', ''), on);

  Future<void> endForEveryone() => KinoraApi.endClass(info);

  // ----- breakout rooms -----

  Future<void> openBreakouts(int rooms, Map<String, int> assign) async {
    _setLive(await KinoraApi.setBreakout(info, rooms, assign));
    await tools.update(() {
      tools.breakoutRooms = rooms;
      tools.breakoutAssign = assign;
    });
  }

  Future<void> closeBreakouts() async {
    // Tell students first, so they leave by themselves instead of being cut off.
    await tools.update(() {
      tools.breakoutRooms = 0;
      tools.breakoutAssign = {};
    });
    await KinoraApi.closeBreakout(info);
  }

  Future<void> broadcast(String text) => _send({'t': 'say', 'text': text});
  Future<void> askForHelp(int room) async {
    if (staff.isNotEmpty) await _send({'t': 'help', 'room': room}, to: [for (final p in staff) p.identity]);
  }

  // ----- what this device downloads -----

  Future<void> setLowData(bool on) async {
    lowData = on;
    notifyListeners();
    await _applySubscriptions();
  }

  Future<void> pauseMedia(bool on) async {
    mediaPaused = on;
    if (on) {
      _micBefore = me?.isMicrophoneEnabled() ?? false;
      _cameraBefore = me?.isCameraEnabled() ?? false;
      try {
        await me?.setMicrophoneEnabled(false);
        await me?.setCameraEnabled(false);
      } catch (_) {
        // Nothing was on.
      }
    } else if (isStaff && !_left && room.connectionState == ConnectionState.connected) {
      // Back from visiting a group: go on teaching as before. Students come back muted.
      try {
        if (_micBefore) await me?.setMicrophoneEnabled(true);
        if (_cameraBefore) await me?.setCameraEnabled(true);
      } catch (_) {
        notice = tr('Turn your microphone and camera on again.');
      }
    }
    await _applySubscriptions();
    notifyListeners();
  }

  Future<void> _applySubscriptions() async {
    for (final p in room.remoteParticipants.values.toList()) {
      for (final pub in p.trackPublications.values.toList()) {
        final want = !mediaPaused && !(lowData && pub.source == TrackSource.camera);
        if (pub.subscribed == want) continue;
        want ? await pub.subscribe() : await pub.unsubscribe();
      }
    }
  }

  bool _left = false;

  Future<void> leave() async {
    _left = true;
    _liveTimer?.cancel();
    tools.removeListener(notifyListeners);
    tools.dispose();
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
    final fromStaff = sender != null && isStaffParticipant(sender);
    if (fromTeacher) {
      final could = board.canDraw;
      if (board.handle(msg)) {
        if (could != board.canDraw) {
          notice = board.canDraw
              ? tr('The teacher allowed you to draw. Tap Whiteboard to start.')
              : tr('The teacher turned off drawing for you.');
          notifyListeners();
        }
        return;
      }
    } else if (sender != null && board.handleStudent(msg, sender.identity)) {
      return;
    }
    if (sender != null) {
      try {
        if (tools.handle(msg, sender: sender.identity, name: sender.name, fromStaff: fromStaff)) return;
      } catch (_) {
        return; // Badly formed message.
      }
    }
    switch (msg['t']) {
      case 'chat':
        final private = msg['pm'] == true;
        // The teacher's chat rules also hold for students with an old or changed app.
        final allowed = fromStaff ||
            inBreakout ||
            switch (tools.chatMode) {
              ChatMode.everyone => true,
              ChatMode.teacherOnly => private && isStaff,
              ChatMode.off => false,
            };
        if (!allowed) return;
        chat.add(ChatLine(sender?.name ?? tr('Someone'), '${msg['text']}', false, to: private ? 'me' : null));
        unread++;
      case 'say':
        if (fromStaff) announcement = '${msg['text']}';
      case 'help':
        if (isStaff) notice = tr('{0} asks for help in breakout room {1}.', [sender?.name ?? tr('A student'), msg['room']]);
      case 'hand':
        if (sender != null) {
          msg['up'] == true ? raisedHands.add(sender.identity) : raisedHands.remove(sender.identity);
        }
      case 'file':
        if (sender != null && msg['url'] is String && (msg['url'] as String).startsWith('https://')) {
          final f = SharedFile.fromJson(msg);
          if (!files.any((x) => x.url == f.url)) files.insert(0, f);
          notice = tr('{0} shared {1}', [fromTeacher ? tr('The teacher') : sender.name, f.name]);
        }
      case 'rec':
        if (fromStaff) recording = msg['on'] == true;
      case 'cmd':
        if (fromStaff) _onTeacherCommand('${msg['a']}', msg, fromTeacher: fromTeacher);
    }
    notifyListeners();
  }

  /// Message from the teacher to all breakout rooms, shown until closed.
  String? announcement;

  Future<void> _onTeacherCommand(String action, Map<String, dynamic> msg, {required bool fromTeacher}) async {
    if (isStaff) {
      // Class settings changed by the teacher or another co-teacher: just keep the buttons right.
      if (action == 'allow-unmute') studentsMayUnmute = msg['on'] == true;
      if (action == 'allow-share') studentsMayShare = msg['on'] == true;
      const direct = {'mute-mic', 'stop-video', 'stop-share', 'ask-camera'};
      if (isTeacher || !fromTeacher || !direct.contains(action)) return notifyListeners();
    }
    switch (action) {
      case 'lower-hand':
        handUp = false;
        notice = tr('The teacher lowered your hand.');
      case 'allow-unmute':
        studentsMayUnmute = msg['on'] == true;
        canSpeak = studentsMayUnmute;
        if (!canSpeak) {
          await me?.setMicrophoneEnabled(false);
          await me?.setCameraEnabled(false);
        }
        notice = studentsMayUnmute
            ? tr('The teacher allowed everyone to unmute. Use the mic button to talk.')
            : tr('The teacher turned off unmuting for students.');
      case 'mute-all':
        await me?.setMicrophoneEnabled(false);
        if (!studentsMayUnmute) canSpeak = false;
        notice = tr('The teacher muted everyone.');
      case 'mute-mic':
        await me?.setMicrophoneEnabled(false);
        notice = tr('The teacher turned your mic off.');
      case 'stop-video':
        await me?.setCameraEnabled(false);
        notice = tr('The teacher turned your camera off.');
      case 'stop-speak':
        canSpeak = studentsMayUnmute;
        await me?.setMicrophoneEnabled(false);
        await me?.setCameraEnabled(false);
        notice = tr('The teacher turned your mic and camera off.');
      case 'allow-share':
        canShare = msg['on'] == true;
        if (!canShare && isSharingScreen) await stopScreenShare();
        notice = canShare
            ? tr('The teacher allowed you to share your screen and files.')
            : tr('Sharing was turned off by the teacher.');
      case 'stop-share':
        if (isSharingScreen) await stopScreenShare();
        notice = tr('The teacher stopped your screen share.');
      case 'ask-camera':
        canSpeak = true;
        cameraRequested = true;
      case 'invite':
        canSpeak = true;
        handUp = false;
        try {
          await me?.setMicrophoneEnabled(true);
          notice = tr('The teacher invited you to speak. Your mic is on.');
        } catch (_) {
          notice = tr('The teacher invited you to speak, but no microphone was found.');
        }
    }
    notifyListeners();
  }

  // ----- actions -----

  /// [to] is the list of people for a private message, [toName] how to show them.
  Future<void> sendChat(String text, {List<String>? to, String? toName}) async {
    var t = text.trim();
    if (t.isEmpty) return;
    if (t.length > 500) t = t.substring(0, 500);
    if (to != null && to.isEmpty) {
      notice = tr('That person is not in the class right now.');
      return notifyListeners();
    }
    chat.add(ChatLine(tr('Me'), t, true, to: to == null ? null : toName));
    notifyListeners();
    await _send({'t': 'chat', 'text': t, if (to != null) 'pm': true}, to: to);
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
      notice = tr('No microphone found, or permission was denied.');
    }
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    if (!canSpeak) return;
    try {
      await me?.setCameraEnabled(!(me?.isCameraEnabled() ?? false));
    } catch (_) {
      notice = tr('No camera found, or permission was denied.');
    }
    notifyListeners();
  }

  // Teacher only
  Future<void> muteAll() async {
    raisedHands.clear();
    notifyListeners();
    await _send({'t': 'cmd', 'a': 'mute-all'});
  }

  Future<void> lowerHand(String identity) async {
    raisedHands.remove(identity);
    notifyListeners();
    await _send({'t': 'cmd', 'a': 'lower-hand'}, to: [identity]);
  }

  Future<void> lowerAllHands() async {
    if (raisedHands.isEmpty) return;
    final up = raisedHands.toList();
    raisedHands.clear();
    notifyListeners();
    await _send({'t': 'cmd', 'a': 'lower-hand'}, to: up);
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
        notice = tr('No camera found, or permission was denied.');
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
        androidConfig: FlutterBackgroundAndroidConfig(
          notificationTitle: 'Kinora',
          notificationText: tr('Sharing your screen with the class'),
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
