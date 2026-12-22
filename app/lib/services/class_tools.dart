import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';

typedef ToolSend = Future<void> Function(Map<String, dynamic> msg, {List<String>? to});

/// Who students may write to in the chat.
enum ChatMode { everyone, teacherOnly, off }

/// A question the teacher asks the class. With [correct] set it is a quiz.
class Poll {
  Poll(this.id, this.question, this.options, {this.multi = false, this.correct, this.mine = false});
  final String id, question;
  final List<String> options;
  final bool multi;

  /// Right answer. Students only receive it when the results are shared.
  int? correct;

  /// This device started the poll and counts the votes.
  final bool mine;
  bool open = true;

  /// Votes by participant (only on the device that started the poll).
  final Map<String, List<int>> votes = {};

  /// This student's answer once sent.
  List<int>? myVote;

  /// Shared results; null while they are hidden from students.
  List<int>? sharedCounts;
  int sharedTotal = 0;

  List<int> get counts {
    final c = List.filled(options.length, 0);
    for (final v in votes.values) {
      for (final i in v) {
        c[i]++;
      }
    }
    return c;
  }

  Map<String, dynamic> toJson() => {'t': 'poll', 'id': id, 'q': question, 'o': options, 'm': multi};
}

/// An emoji floating up over the class.
class FloatingReaction {
  FloatingReaction(this.id, this.emoji, this.name, this.x);
  final int id;
  final String emoji, name;
  final double x; // 0..1 across the stage
}

/// Class features that travel as small data messages: reactions, feedback, polls,
/// timer, focus mode, spotlight, chat rules and breakout room assignments.
/// Settings are sent as one "state" message, so someone who joins late gets everything at once.
class ClassTools extends ChangeNotifier {
  ClassTools({required this.send, required this.myIdentity});
  final ToolSend send;
  final String Function() myIdentity;

  static const reactionEmojis = ['👏', '👍', '❤️', '😂', '😮', '🎉'];
  static const feedbackEmojis = {'✅': 'Yes', '❌': 'No', '🐢': 'Slower', '⏩': 'Faster', '☕': 'Break'};

  // ----- settings chosen by the teacher -----
  bool focus = false;
  ChatMode chatMode = ChatMode.everyone;
  String? spotlight;
  DateTime? timerEnd;
  int breakoutRooms = 0;

  /// Student ID to breakout room number.
  Map<String, int> breakoutAssign = {};

  // ----- live -----
  final List<FloatingReaction> reactions = [];
  final Map<String, String> feedback = {}; // identity to emoji
  final List<Poll> polls = []; // newest first
  int _nextReaction = 0;
  final _rand = Random();
  final Set<Timer> _timers = {};

  Poll? get activePoll => polls.where((p) => p.open).firstOrNull;
  int? roomOf(String identity) => breakoutRooms == 0 ? null : breakoutAssign[identity.replaceFirst('s-', '')];
  int? get myRoom => roomOf(myIdentity());

  Map<String, dynamic> _state() => {
        't': 'st',
        'focus': focus,
        'chat': chatMode.index,
        'spot': spotlight,
        // Seconds left, not a clock time: phones' clocks are often wrong.
        'timer': timerEnd?.difference(DateTime.now()).inSeconds,
        'rooms': breakoutRooms,
        'assign': breakoutAssign,
      };

  /// Teacher or co-teacher: change settings and tell everyone.
  Future<void> update(void Function() change) async {
    change();
    notifyListeners();
    await send(_state());
  }

  void startTimer(Duration d) => update(() => timerEnd = DateTime.now().add(d));
  void stopTimer() => update(() => timerEnd = null);

  /// Brings someone who just joined up to date.
  Future<void> syncTo(String identity) async {
    await send(_state(), to: [identity]);
    final p = activePoll;
    if (p != null && p.mine) await send(p.toJson(), to: [identity]);
  }

  // ----- reactions and feedback -----

  DateTime _lastReaction = DateTime(0);
  Future<void> react(String emoji) async {
    final now = DateTime.now();
    if (now.difference(_lastReaction).inMilliseconds < 500) return;
    _lastReaction = now;
    _float(emoji, 'Me');
    await send({'t': 'rx', 'e': emoji});
  }

  void _float(String emoji, String name) {
    if (reactions.length > 30) reactions.removeAt(0);
    final r = FloatingReaction(_nextReaction++, emoji, name, 0.1 + _rand.nextDouble() * 0.7);
    reactions.add(r);
    notifyListeners();
    late final Timer t;
    t = Timer(const Duration(seconds: 4), () {
      _timers.remove(t);
      reactions.remove(r);
      notifyListeners();
    });
    _timers.add(t);
  }

  String? get myFeedback => feedback[myIdentity()];

  /// Choosing the same answer again clears it.
  Future<void> setFeedback(String emoji) async {
    final next = myFeedback == emoji ? null : emoji;
    _setFeedback(myIdentity(), next);
    await send({'t': 'fb', 'e': next});
  }

  void _setFeedback(String identity, String? emoji) {
    emoji == null ? feedback.remove(identity) : feedback[identity] = emoji;
    notifyListeners();
  }

  Future<void> clearFeedback() async {
    feedback.clear();
    notifyListeners();
    await send({'t': 'fbc'});
  }

  void left(String identity) {
    feedback.remove(identity);
    notifyListeners();
  }

  // ----- polls -----

  Future<void> startPoll(String question, List<String> options, {bool multi = false, int? correct}) async {
    final running = activePoll;
    if (running != null && running.mine) await endPoll(running, share: false);
    final p = Poll('${DateTime.now().microsecondsSinceEpoch}', question, options, multi: multi, correct: correct, mine: true);
    polls.insert(0, p);
    notifyListeners();
    await send(p.toJson());
  }

  Future<void> endPoll(Poll p, {required bool share}) async {
    p.open = false;
    if (share) {
      p.sharedCounts = p.counts;
      p.sharedTotal = p.votes.length;
    }
    notifyListeners();
    await send({
      't': 'pe',
      'id': p.id,
      if (share) ...{'c': p.counts, 'n': p.votes.length, 'ok': p.correct},
    });
  }

  Future<void> vote(Poll p, List<int> choice, String owner) async {
    p.myVote = choice;
    notifyListeners();
    await send({'t': 'pv', 'id': p.id, 'v': choice}, to: [owner]);
  }

  /// Who started each poll that this device received.
  final Map<String, String> pollOwner = {};

  // ----- incoming messages -----

  /// Returns true if the message was for these tools.
  /// [fromStaff] is decided by the server-signed role, so students can't send teacher messages.
  bool handle(Map<String, dynamic> m, {required String sender, required String name, required bool fromStaff}) {
    switch (m['t']) {
      case 'rx':
        if (reactionEmojis.contains(m['e'])) _float('${m['e']}', name);
      case 'fb':
        final e = m['e'];
        if (e == null || feedbackEmojis.containsKey(e)) _setFeedback(sender, e as String?);
      case 'fbc':
        if (fromStaff) feedback.clear();
      case 'st':
        if (fromStaff) _applyState(m);
      case 'poll':
        if (fromStaff && !polls.any((p) => p.id == '${m['id']}')) {
          for (final p in polls) {
            if (!p.mine) p.open = false;
          }
          final p = Poll('${m['id']}', '${m['q']}', [for (final o in m['o'] as List) '$o'], multi: m['m'] == true);
          pollOwner[p.id] = sender;
          polls.insert(0, p);
        }
      case 'pv':
        final p = polls.where((p) => p.mine && p.open && p.id == '${m['id']}').firstOrNull;
        final v = (m['v'] as List).whereType<int>().toSet().toList();
        if (p != null && v.isNotEmpty && v.every((i) => i >= 0 && i < p.options.length) && (p.multi || v.length == 1)) {
          p.votes[sender] = v;
        }
      case 'pe':
        final p = polls.where((p) => p.id == '${m['id']}').firstOrNull;
        if (p != null && pollOwner[p.id] == sender) {
          p.open = false;
          final c = m['c'];
          if (c is List && c.length == p.options.length) {
            p.sharedCounts = [for (final n in c) (n as num).toInt()];
            p.sharedTotal = (m['n'] as num?)?.toInt() ?? 0;
            p.correct = (m['ok'] as num?)?.toInt();
          }
        }
      default:
        return false;
    }
    notifyListeners();
    return true;
  }

  void _applyState(Map<String, dynamic> m) {
    focus = m['focus'] == true;
    final chat = (m['chat'] as num?)?.toInt() ?? 0;
    chatMode = ChatMode.values[chat.clamp(0, ChatMode.values.length - 1)];
    spotlight = m['spot'] as String?;
    final left = (m['timer'] as num?)?.toInt();
    timerEnd = left == null ? null : DateTime.now().add(Duration(seconds: left));
    breakoutRooms = (m['rooms'] as num?)?.toInt() ?? 0;
    breakoutAssign = {for (final e in ((m['assign'] ?? {}) as Map).entries) '${e.key}': (e.value as num).toInt()};
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }
}

/// Splits students into [rooms] groups of nearly equal size, in random order.
Map<String, int> splitIntoRooms(List<String> ids, int rooms, [Random? random]) {
  final shuffled = [...ids]..shuffle(random);
  return {for (var i = 0; i < shuffled.length; i++) shuffled[i]: i % rooms + 1};
}
