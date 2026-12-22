import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kinora/services/board.dart';
import 'package:kinora/widgets/board_view.dart';

/// A pretend class: messages go to everyone else as JSON, as in the real app.
class FakeClass {
  final people = <String, BoardModel>{};

  BoardModel join(String id, {bool teacher = false}) {
    final b = BoardModel(
      isTeacher: teacher,
      myId: () => id,
      send: (msg, {reliable = true, to}) async {
        final wire = jsonEncode(msg);
        for (final e in people.entries) {
          if (e.key == id || (to != null && !to.contains(e.key))) continue;
          final m = jsonDecode(wire) as Map<String, dynamic>;
          teacher ? e.value.handle(m) : e.value.handleStudent(m, id);
        }
      },
    );
    people[id] = b;
    return b;
  }
}

void line(BoardModel b, double y) {
  b.start(Offset(0.1, y));
  b.move(Offset(0.5, y));
  b.end();
}

void main() {
  late FakeClass c;
  late BoardModel t, ali, sara;
  setUp(() {
    c = FakeClass();
    t = c.join('t', teacher: true);
    ali = c.join('ali');
    sara = c.join('sara');
  });

  test('students see the board but cannot draw until allowed', () {
    t.setWhiteboard(true);
    line(t, 0.1);
    expect(ali.whiteboard, isTrue);
    expect(ali.boardStrokes.single.points.length, 2);
    ali.annotating = true;
    line(ali, 0.2);
    expect(ali.boardStrokes.length, 1);
    // Even a changed app that sends anyway is ignored.
    ali.send({'t': 'ds', 's': 'b', 'id': 'x', 'k': 'p', 'c': 0, 'w': 0.1, 'p': [0, 0]});
    ali.send({'t': 'board', 'on': false});
    expect(t.boardStrokes.length, 1);
    expect(sara.boardStrokes.length, 1);
    expect(sara.whiteboard, isTrue);
  });

  test('letting everyone draw opens the board and shares the lines', () {
    t.setAllMayDraw(true);
    expect(ali.canDraw && ali.whiteboard, isTrue);
    ali.toggleAnnotating();
    line(ali, 0.2);
    for (final b in [t, ali, sara]) {
      expect(b.boardStrokes.single.owner, 'ali');
      expect(b.boardStrokes.single.points.length, 2);
    }
    t.setAllMayDraw(false);
    expect(ali.drawing, isFalse);
    expect(ali.annotating, isFalse);
  });

  test('one student can be allowed, or stopped while the rest draw', () {
    t.setMayDraw('ali', true);
    expect([ali.canDraw, sara.canDraw], [true, false]);
    t.setAllMayDraw(true);
    t.setMayDraw('ali', false);
    expect([ali.canDraw, sara.canDraw], [false, true]);
  });

  test('students erase and undo only their own lines; the teacher can erase any', () {
    t.setAllMayDraw(true);
    line(t, 0.1);
    ali.toggleAnnotating();
    sara.toggleAnnotating();
    line(ali, 0.2);
    line(sara, 0.3);
    ali.setTool(BoardTool.eraser);
    ali.start(const Offset(0.1, 0.1));
    ali.start(const Offset(0.1, 0.3));
    ali.clear();
    ali.send({'t': 'de', 's': 'b', 'ids': [for (final s in ali.boardStrokes) s.id]});
    expect(t.boardStrokes.map((s) => s.owner), [null, 'sara']);
    sara.undo();
    sara.undo();
    expect(t.boardStrokes.map((s) => s.owner), [null]);
    line(sara, 0.4);
    t.setTool(BoardTool.eraser);
    t.start(const Offset(0.1, 0.4));
    expect(sara.boardStrokes.length, 1);
  });

  test('a late student gets the board, the lines and the permission', () async {
    t.setAllMayDraw(true);
    line(t, 0.1);
    ali.toggleAnnotating();
    line(ali, 0.2);
    final late = c.join('late');
    await t.syncTo('late');
    expect(late.canDraw && late.whiteboard, isTrue);
    expect(late.boardStrokes.map((s) => s.owner), [null, 'ali']);
  });

  test('a teacher who comes back starts everyone from the same state', () async {
    t.setAllMayDraw(true);
    line(t, 0.1);
    final again = c.join('t', teacher: true);
    await again.announce();
    expect([ali.canDraw, ali.whiteboard, ali.boardStrokes.length], [false, false, 0]);
  });

  testWidgets('an allowed student draws with the student toolbar', (tester) async {
    t.setAllMayDraw(true);
    ali.toggleAnnotating();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(children: [
          BoardView(board: ali, background: const SizedBox()),
          Align(alignment: Alignment.topCenter, child: BoardToolbar(board: ali)),
        ]),
      ),
    ));
    expect(find.byTooltip('Pen'), findsOneWidget);
    expect(find.byTooltip('Clear all'), findsNothing);
    expect(find.byTooltip('Laser pointer'), findsNothing);
    await tester.drag(find.byType(BoardView), const Offset(120, 60));
    await tester.pump(const Duration(milliseconds: 300));
    expect(t.boardStrokes.single.owner, 'ali');
    expect(t.boardStrokes.single.points.length, ali.boardStrokes.single.points.length);
  });
}
