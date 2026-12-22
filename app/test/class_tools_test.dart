import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinora/services/class_tools.dart';

/// Connects several ClassTools like a class would, passing messages through JSON.
class FakeClass {
  final Map<String, ClassTools> people = {};
  ClassTools add(String id) => people[id] = ClassTools(
        myIdentity: () => id,
        send: (msg, {to}) async {
          final wire = jsonEncode(msg);
          for (final e in people.entries) {
            if (e.key == id || (to != null && !to.contains(e.key))) continue;
            e.value.handle(jsonDecode(wire), sender: id, name: id, fromStaff: id == 'teacher');
          }
        },
      );
}

void main() {
  test('quiz: votes are counted, the answer stays hidden until results are shared', () async {
    final c = FakeClass();
    final teacher = c.add('teacher'), ali = c.add('s-1'), sara = c.add('s-2');
    await teacher.startPoll('2 + 2?', ['3', '4'], correct: 1);
    expect(ali.activePoll!.correct, isNull);
    await ali.vote(ali.activePoll!, [1], ali.pollOwner[ali.activePoll!.id]!);
    await sara.vote(sara.activePoll!, [0], 'teacher');
    expect(teacher.polls.first.counts, [1, 1]);
    expect(sara.polls.first.sharedCounts, isNull);
    await teacher.endPoll(teacher.polls.first, share: true);
    expect(sara.polls.first.sharedCounts, [1, 1]);
    expect(sara.polls.first.correct, 1);
    expect(sara.activePoll, isNull);
  });

  test('invalid votes and late votes are ignored', () async {
    final c = FakeClass();
    final teacher = c.add('teacher'), ali = c.add('s-1');
    await teacher.startPoll('?', ['a', 'b']);
    final p = teacher.polls.first;
    await ali.send({'t': 'pv', 'id': p.id, 'v': [5]});
    await ali.send({'t': 'pv', 'id': p.id, 'v': [0, 1]});
    expect(p.votes, isEmpty);
    await teacher.endPoll(p, share: false);
    await ali.send({'t': 'pv', 'id': p.id, 'v': [0]});
    expect(p.votes, isEmpty);
  });

  test('students cannot change class settings, start polls or end them', () async {
    final c = FakeClass();
    final teacher = c.add('teacher'), ali = c.add('s-1'), sara = c.add('s-2');
    await ali.update(() => ali.focus = true);
    await ali.startPoll('fake', ['a', 'b']);
    expect(teacher.focus || sara.focus, isFalse);
    expect(sara.polls, isEmpty);
    await teacher.startPoll('real', ['a', 'b']);
    await ali.send({'t': 'pe', 'id': teacher.polls.first.id, 'c': [9, 9], 'n': 18});
    expect(sara.activePoll, isNotNull);
    expect(teacher.activePoll, isNotNull);
  });

  test('a late student gets the settings, breakout room and running poll', () async {
    final c = FakeClass();
    final teacher = c.add('teacher');
    await teacher.update(() {
      teacher.focus = true;
      teacher.chatMode = ChatMode.teacherOnly;
      teacher.breakoutRooms = 2;
      teacher.breakoutAssign = {'7': 2};
    });
    teacher.startTimer(const Duration(minutes: 5));
    await teacher.startPoll('?', ['a', 'b']);
    final late = c.add('s-7');
    await teacher.syncTo('s-7');
    expect(late.focus, isTrue);
    expect(late.chatMode, ChatMode.teacherOnly);
    expect(late.myRoom, 2);
    expect(late.timerEnd!.difference(DateTime.now()).inSeconds, closeTo(300, 3));
    expect(late.activePoll!.question, '?');
  });

  test('groups are nearly equal and use every room', () {
    final a = splitIntoRooms([for (var i = 0; i < 10; i++) '$i'], 3);
    final sizes = [for (var r = 1; r <= 3; r++) a.values.where((v) => v == r).length]..sort();
    expect(a.length, 10);
    expect(sizes, [3, 3, 4]);
  });
}
