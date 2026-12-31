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

  test('shapes reach everyone, a tap leaves nothing, and the eraser finds their edges', () {
    t.setWhiteboard(true);
    t.setShape(BoardShape.rectangle);
    t.start(const Offset(0.5, 0.5));
    t.end();
    expect(t.boardStrokes, isEmpty);
    t.start(const Offset(0.2, 0.2));
    t.move(const Offset(0.5, 0.5));
    t.move(const Offset(0.8, 0.8));
    t.end();
    final s = ali.boardStrokes.single;
    expect(s.shape, BoardShape.rectangle);
    expect(s.points, const [Offset(0.2, 0.2), Offset(0.8, 0.8)]);
    t.setTool(BoardTool.eraser);
    t.start(const Offset(0.5, 0.5)); // the empty middle
    expect(ali.boardStrokes.length, 1);
    t.start(const Offset(0.5, 0.2)); // the top edge
    expect(ali.boardStrokes, isEmpty);
  });

  test('text can be added, changed and removed; students change only their own', () {
    t.setAllMayDraw(true);
    t.textEntry(const Offset(0.1, 0.1))('F = ma');
    expect(ali.boardStrokes.single.text, 'F = ma');
    expect(ali.textAt(const Offset(0.11, 0.12)), isNull);
    final old = t.textAt(const Offset(0.11, 0.12))!;
    t.textEntry(const Offset(0.11, 0.12), old: old)('v = u + at');
    expect(ali.boardStrokes.single.text, 'v = u + at');
    t.textEntry(const Offset(0.11, 0.12), old: old)(' ');
    expect([t.boardStrokes.length, ali.boardStrokes.length], [0, 0]);
    // Typing goes on the page where it began; a student stopped meanwhile adds nothing.
    final put = ali.textEntry(const Offset(0.1, 0.1));
    final late = ali.textEntry(const Offset(0.1, 0.5));
    t.goToPage(1);
    put('W = Fd');
    expect([t.pages[0].length, t.pages[1].length], [1, 0]);
    t.setAllMayDraw(false);
    late('no');
    expect(sara.pages[0].length, 1);
  });

  test('the teacher turns pages for everyone and each page keeps its drawing', () async {
    t.setAllMayDraw(true);
    line(t, 0.1);
    t.goToPage(1);
    ali.toggleAnnotating();
    line(ali, 0.2);
    line(ali, 0.3);
    ali.goToPage(0);
    ali.send({'t': 'pg', 'n': 1, 'i': 0});
    for (final b in [t, ali, sara]) {
      expect((b.page, b.pages.map((p) => p.length).toList().toString()), (1, '[1, 2]'));
    }
    t.goToPage(0);
    expect(sara.boardStrokes.single.owner, isNull);
    final late = c.join('late');
    await t.syncTo('late');
    expect((late.page, late.pages.map((p) => p.length).toList().toString()), (0, '[1, 2]'));
    t.clear();
    expect(late.pages.map((p) => p.length), [0, 2]);
    await c.join('t', teacher: true).announce();
    expect((ali.page, ali.pages.length, ali.boardStrokes.length), (0, 1, 0));
  });

  testWidgets('the teacher types on the board, turns the page and saves a picture', (tester) async {
    t.setWhiteboard(true);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Stack(children: [
          BoardView(board: t, background: const SizedBox()),
          Align(alignment: Alignment.topCenter, child: BoardToolbar(board: t)),
          Align(alignment: Alignment.bottomCenter, child: BoardPages(board: t)),
        ]),
      ),
    ));
    await tester.tap(find.byTooltip('Text (tap the board to type)'));
    await tester.pump();
    await tester.tap(find.byType(BoardView));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'v');
    await tester.tap(find.text('²'));
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(ali.boardStrokes.single.text, 'v²');
    for (final shape in BoardShape.values) {
      t.setShape(shape);
      t.start(const Offset(0.2, 0.2));
      t.move(const Offset(0.6, 0.6));
      t.end();
    }
    await tester.pump();
    final png = await tester.runAsync(() => boardPicture(t));
    expect(png!.sublist(1, 4), 'PNG'.codeUnits);
    await tester.tap(find.byTooltip('New page'));
    await tester.pump();
    expect(find.text('Page 2 of 2'), findsOneWidget);
    expect(ali.page, 1);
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
