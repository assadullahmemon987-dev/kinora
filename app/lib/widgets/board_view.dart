import 'dart:ui' show PointMode;
import 'package:flutter/material.dart';
import '../services/board.dart';
import '../theme.dart';
import '../services/i18n.dart';

/// The drawing layer: shows strokes and the laser dot. The teacher, and
/// students the teacher allows, can draw on it.
/// [background] is the shared screen or teacher video; in whiteboard mode a white
/// page is shown instead. Everything is kept at 16:9 so drawings line up on every device.
class BoardView extends StatelessWidget {
  const BoardView({super.key, required this.board, required this.background});
  final BoardModel board;
  final Widget background;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: LayoutBuilder(builder: (context, c) {
          final size = Size(c.maxWidth, c.maxHeight);
          Offset rel(Offset p) => Offset((p.dx / size.width).clamp(0, 1), (p.dy / size.height).clamp(0, 1));
          final drawing = board.drawing;
          return ListenableBuilder(
            listenable: board,
            builder: (context, _) => Stack(fit: StackFit.expand, children: [
              board.whiteboard ? Container(color: Colors.white) : background,
              MouseRegion(
                cursor: drawing
                    ? (board.tool == BoardTool.laser ? SystemMouseCursors.none : SystemMouseCursors.precise)
                    : MouseCursor.defer,
                onHover: drawing && board.tool == BoardTool.laser ? (e) => board.move(rel(e.localPosition)) : null,
                child: GestureDetector(
                  behavior: drawing ? HitTestBehavior.opaque : HitTestBehavior.translucent,
                  onPanStart: drawing ? (d) => board.start(rel(d.localPosition)) : null,
                  onPanUpdate: drawing ? (d) => board.move(rel(d.localPosition)) : null,
                  onPanEnd: drawing ? (_) => board.end() : null,
                  child: CustomPaint(painter: _BoardPainter(board.strokes, board.laser), size: size),
                ),
              ),
            ]),
          );
        }),
      ),
    );
  }
}

class _BoardPainter extends CustomPainter {
  _BoardPainter(this.strokes, this.laser);
  final List<Stroke> strokes;
  final Offset? laser;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      final paint = Paint()
        ..color = s.color
        ..strokeWidth = (s.width * size.width).clamp(1.5, 80)
        ..strokeCap = s.tool == BoardTool.highlighter ? StrokeCap.square : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..blendMode = s.tool == BoardTool.highlighter ? BlendMode.multiply : BlendMode.srcOver;
      final pts = [for (final p in s.points) Offset(p.dx * size.width, p.dy * size.height)];
      if (pts.length == 1) {
        canvas.drawPoints(PointMode.points, pts, paint);
        continue;
      }
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length - 1; i++) {
        final mid = Offset((pts[i].dx + pts[i + 1].dx) / 2, (pts[i].dy + pts[i + 1].dy) / 2);
        path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(pts.last.dx, pts.last.dy);
      canvas.drawPath(path, paint);
    }
    final l = laser;
    if (l != null) {
      final c = Offset(l.dx * size.width, l.dy * size.height);
      canvas.drawCircle(c, 14, Paint()..color = const Color(0x55FF1744));
      canvas.drawCircle(c, 6, Paint()..color = const Color(0xFFFF1744));
    }
  }

  @override
  bool shouldRepaint(covariant _BoardPainter old) => true;
}

/// Drawing toolbar. Students get the pens, eraser and undo; the laser, clear
/// and switching the board are the teacher's.
class BoardToolbar extends StatelessWidget {
  const BoardToolbar({super.key, required this.board});
  final BoardModel board;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: board,
      builder: (context, _) {
        final colors = board.tool == BoardTool.highlighter ? BoardModel.highlighterColors : BoardModel.palette;
        final selected = board.tool == BoardTool.highlighter ? board.highlightColor : board.penColor;
        Widget tool(BoardTool t, IconData icon, String tip) => IconButton(
              tooltip: tip,
              isSelected: board.tool == t,
              color: Colors.white,
              selectedIcon: Icon(icon, color: KinoraColors.coral),
              icon: Icon(icon),
              onPressed: () => board.setTool(t),
            );
        return Material(
          color: Colors.black.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                tool(BoardTool.pen, Icons.edit, tr('Pen')),
                tool(BoardTool.highlighter, Icons.highlight, tr('Highlighter')),
                tool(BoardTool.eraser, Icons.auto_fix_normal, board.isTeacher ? tr('Eraser (touch a line to remove it)') : tr('Eraser (removes your own lines)')),
                if (board.isTeacher) tool(BoardTool.laser, Icons.my_location, tr('Laser pointer')),
                const SizedBox(width: 6),
                if (board.tool == BoardTool.pen || board.tool == BoardTool.highlighter)
                  for (final c in colors)
                    GestureDetector(
                      onTap: () => board.setColor(c),
                      child: Container(
                        width: 24,
                        height: 24,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(color: c.toARGB32() == selected.toARGB32() ? KinoraColors.coral : Colors.white54, width: c.toARGB32() == selected.toARGB32() ? 3 : 1),
                        ),
                      ),
                    ),
                if (board.tool == BoardTool.pen)
                  PopupMenuButton<double>(
                    tooltip: tr('Pen size'),
                    icon: const Icon(Icons.line_weight, color: Colors.white),
                    onSelected: board.setPenSize,
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 0.0025, child: Text(tr('Thin'))),
                      PopupMenuItem(value: 0.004, child: Text(tr('Medium'))),
                      PopupMenuItem(value: 0.008, child: Text(tr('Thick'))),
                    ],
                  ),
                const SizedBox(width: 6),
                IconButton(tooltip: tr('Undo'), color: Colors.white, icon: const Icon(Icons.undo), onPressed: board.undo),
                if (board.isTeacher) IconButton(tooltip: tr('Clear all'), color: Colors.white, icon: const Icon(Icons.delete_sweep), onPressed: board.clear),
                if (board.isTeacher) IconButton(
                  tooltip: board.whiteboard ? tr('Back to screen') : tr('Whiteboard'),
                  color: Colors.white,
                  icon: Icon(board.whiteboard ? Icons.desktop_windows : Icons.developer_board),
                  onPressed: () => board.setWhiteboard(!board.whiteboard),
                ),
                IconButton(tooltip: tr('Close tools'), color: Colors.white, icon: const Icon(Icons.close), onPressed: board.toggleAnnotating),
              ]),
            ),
          ),
        );
      },
    );
  }
}
