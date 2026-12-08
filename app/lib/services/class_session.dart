import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_background/flutter_background.dart';
import 'package:livekit_client/livekit_client.dart';
import 'api.dart';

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
  String? notice;

  bool get isTeacher => info.isTeacher;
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
    _listener = room.createListener();
    _listener!
      ..on<DataReceivedEvent>(_onData)
      ..on<ParticipantConnectedEvent>((e) {
        // Tell late joiners that the class is being recorded.
        if (!isTeacher) return;
        final to = [e.participant.identity];
        if (recording) _send({'t': 'rec', 'on': true}, to: to);
        for (final f in files) {
          _send({'t': 'file', ...f.toJson()}, to: to);
        }
      })
      ..on<ParticipantDisconnectedEvent>((e) {
        raisedHands.remove(e.participant.identity);
        notifyListeners();
      });
    room.addListener(notifyListeners);
    await room.connect(info.url, info.token);
    if (isTeacher) {
      canSpeak = true;
      await me?.setMicrophoneEnabled(true);
      await me?.setCameraEnabled(true);
    }
    notifyListeners();
  }

  Future<void> leave() async {
    await _listener?.dispose();
    room.removeListener(notifyListeners);
    await room.disconnect();
    await room.dispose();
  }

  // ----- data messages -----

  Future<void> _send(Map<String, dynamic> msg, {List<String>? to}) async {
    await me?.publishData(utf8.encode(jsonEncode(msg)), reliable: true, topic: _topic, destinationIdentities: to);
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
    switch (msg['t']) {
      case 'chat':
        chat.add(ChatLine(sender?.name ?? 'Someone', '${msg['text']}', false));
      case 'hand':
        if (sender != null) {
          msg['up'] == true ? raisedHands.add(sender.identity) : raisedHands.remove(sender.identity);
        }
      case 'file':
        if (fromTeacher && msg['url'] is String && (msg['url'] as String).startsWith('https://')) {
          final f = SharedFile.fromJson(msg);
          if (!files.any((x) => x.url == f.url)) files.insert(0, f);
          notice = 'The teacher shared ${f.name}';
        }
      case 'rec':
        if (fromTeacher) recording = msg['on'] == true;
      case 'cmd':
        if (fromTeacher) _onTeacherCommand('${msg['a']}');
    }
    notifyListeners();
  }

  Future<void> _onTeacherCommand(String action) async {
    switch (action) {
      case 'mute-all':
      case 'stop-speak':
        canSpeak = false;
        await me?.setMicrophoneEnabled(false);
        await me?.setCameraEnabled(false);
        notice = 'The teacher turned your mic off.';
      case 'invite':
        canSpeak = true;
        handUp = false;
        await me?.setMicrophoneEnabled(true);
        notice = 'The teacher invited you to speak. Your mic is on.';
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
    await me?.setMicrophoneEnabled(!(me?.isMicrophoneEnabled() ?? false));
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    if (!canSpeak) return;
    await me?.setCameraEnabled(!(me?.isCameraEnabled() ?? false));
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
    if (defaultTargetPlatform == TargetPlatform.android) {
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
    if (defaultTargetPlatform == TargetPlatform.android && FlutterBackground.isBackgroundExecutionEnabled) {
      await FlutterBackground.disableBackgroundExecution();
    }
    notifyListeners();
  }

  void clearNotice() => notice = null;
}
