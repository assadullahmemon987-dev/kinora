import 'dart:typed_data';
import 'dart:ui' show ImageByteFormat, PictureRecorder, PointMode;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import '../services/board.dart';
import '../theme.dart';
import '../services/i18n.dart';
import '../services/save_file.dart';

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
                    ? (board.tool == BoardTool.laser ? SystemMouseCursors.none : board.tool == BoardTool.text ? SystemMouseCursors.text : SystemMouseCursors.precise)
                    : MouseCursor.defer,
                onHover: drawing && board.tool == BoardTool.laser ? (e) => board.move(rel(e.localPosition)) : null,
                child: GestureDetector(
                  behavior: drawing ? HitTestBehavior.opaque : HitTestBehavior.translucent,
                  // Otherwise browsers with a screen reader turn every touch into a tap in the middle.
                  excludeFromSemantics: true,
                  // Start where the finger went down, not where the drag was noticed.
                  dragStartBehavior: DragStartBehavior.down,
                  onTapUp: drawing
                      ? (d) {
                          final p = rel(d.localPosition);
                          if (board.tool == BoardTool.text) {
                            _typeText(context, board, p);
                          } else {
                            board.start(p);
                            board.end();
                          }
                        }
                      : null,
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
      if (s.text != null) {
        canvas.save();
        canvas.scale(size.width / Stroke.textScale);
        s.textPainter.paint(canvas, s.textBox.topLeft * Stroke.textScale);
        canvas.restore();
        continue;
      }
      final paint = Paint()
        ..color = s.color
        ..strokeWidth = (s.width * size.width).clamp(1.5, 80)
        ..strokeCap = s.tool == BoardTool.highlighter ? StrokeCap.square : StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..blendMode = s.tool == BoardTool.highlighter ? BlendMode.multiply : BlendMode.srcOver;
      if (s.shape != null) {
        for (final line in s.outline) {
          final path = Path()..addPolygon([for (final p in line) p * size.width], false);
          canvas.drawPath(s.shape == BoardShape.dashed ? _dashes(path, size.width * (0.012 + s.width)) : path, paint);
        }
        continue;
      }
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

  static Path _dashes(Path path, double dash) {
    final out = Path();
    for (final m in path.computeMetrics()) {
      for (var at = 0.0; at < m.length; at += dash * 2) {
        out.addPath(m.extractPath(at, at + dash), Offset.zero);
      }
    }
    return out;
  }

  @override
  bool shouldRepaint(covariant _BoardPainter old) => true;
}

/// The whiteboard page that is shown now, as a PNG picture.
Future<Uint8List> boardPicture(BoardModel board) async {
  const size = Size(1920, 1080);
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)..drawRect(Offset.zero & size, Paint()..color = Colors.white);
  _BoardPainter(board.boardStrokes, null).paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  picture.dispose();
  final data = await image.toByteData(format: ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<void> _savePicture(BuildContext context, BoardModel board) async {
  final messenger = ScaffoldMessenger.of(context);
  String two(int n) => '$n'.padLeft(2, '0');
  final now = DateTime.now();
  final name = 'Whiteboard ${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}.${two(now.minute)} page ${board.page + 1}.png';
  try {
    if (await saveBytes(name, await boardPicture(board))) messenger.showSnackBar(SnackBar(content: Text(tr('Picture of the page saved.'))));
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(tr('The picture could not be saved. Please try again.'))));
  }
}

Future<void> _typeText(BuildContext context, BoardModel board, Offset p) async {
  final old = board.textAt(p);
  final put = board.textEntry(p, old: old);
  final typed = await showDialog<String>(context: context, builder: (_) => _TextDialog(old?.text ?? ''));
  if (typed != null) put(typed);
}

/// Asks for the text, with buttons for symbols that keyboards do not have.
class _TextDialog extends StatefulWidget {
  const _TextDialog(this.text);
  final String text;
  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  static const _symbols = 'θ α β γ λ μ π ρ σ τ φ ω Δ Σ Ω ° × ÷ ± ≈ ≠ ≤ ≥ √ ∞ ∝ → ⃗ ⁰ ¹ ² ³ ⁻ ₀ ₁ ₂ ½';
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _insert(String symbol) {
    final v = _text.value;
    final at = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    _text.value = TextEditingValue(
      text: v.text.replaceRange(at.start, at.end, symbol),
      selection: TextSelection.collapsed(offset: at.start + symbol.length),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.text.isEmpty ? tr('Add text') : tr('Change text')),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: _text, autofocus: true, minLines: 2, maxLines: 5, maxLength: Stroke.maxText),
              Wrap(children: [
                for (final s in _symbols.split(' '))
                  InkWell(
                    onTap: () => _insert(s),
                    child: SizedBox(width: 38, height: 38, child: Center(child: Text(s, style: const TextStyle(fontSize: 18)))),
                  ),
              ]),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: Text(widget.text.isEmpty ? tr('Add') : tr('Save'))),
        ],
      );
}

/// Which whiteboard page is shown. The teacher's arrows turn it for everyone.
class BoardPages extends StatelessWidget {
  const BoardPages({super.key, required this.board});
  final BoardModel board;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: board,
        builder: (context, _) {
          if (!board.whiteboard || (!board.isTeacher && board.pages.length == 1)) return const SizedBox();
          final last = board.page == board.pages.length - 1;
          final label = Text(tr('Page {0} of {1}', [board.page + 1, board.pages.length]), style: const TextStyle(color: Colors.white));
          return Material(
            color: Colors.black.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(16),
            child: board.isTeacher
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                        tooltip: tr('Previous page'),
                        color: Colors.white,
                        disabledColor: Colors.white30,
                        icon: const Icon(Icons.chevron_left),
                        onPressed: board.page == 0 ? null : () => board.goToPage(board.page - 1)),
                    label,
                    IconButton(
                        tooltip: last ? tr('New page') : tr('Next page'),
                        color: Colors.white,
                        disabledColor: Colors.white30,
                        icon: Icon(last ? Icons.add : Icons.chevron_right),
                        onPressed: board.page + 1 >= BoardModel.maxPages ? null : () => board.goToPage(board.page + 1)),
                  ])
                : Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), child: label),
          );
        },
      );
}

(IconData, String) _shapeLook(BoardShape s) => switch (s) {
      BoardShape.line => (Icons.horizontal_rule, tr('Straight line')),
      BoardShape.dashed => (Icons.more_horiz, tr('Dashed line')),
      BoardShape.arrow => (Icons.north_east, tr('Arrow')),
      BoardShape.rectangle => (Icons.rectangle_outlined, tr('Rectangle')),
      BoardShape.circle => (Icons.circle_outlined, tr('Circle (drag from the centre)')),
      BoardShape.triangle => (Icons.signal_cellular_0_bar, tr('Right-angled triangle')),
      BoardShape.axes => (Icons.show_chart, tr('Graph axes')),
    };

/// Drawing toolbar. Students get the pens, shapes, text, eraser, undo and saving
/// a picture; the laser, clear and switching the board are the teacher's.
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
                PopupMenuButton<BoardShape>(
                  tooltip: tr('Shapes'),
                  icon: Icon(board.tool == BoardTool.shape ? _shapeLook(board.shape).$1 : Icons.category_outlined,
                      color: board.tool == BoardTool.shape ? KinoraColors.coral : Colors.white),
                  onSelected: board.setShape,
                  itemBuilder: (_) => [
                    for (final s in BoardShape.values)
                      PopupMenuItem(value: s, child: Row(children: [Icon(_shapeLook(s).$1), const SizedBox(width: 12), Flexible(child: Text(_shapeLook(s).$2))])),
                  ],
                ),
                tool(BoardTool.text, Icons.title, tr('Text (tap the board to type)')),
                tool(BoardTool.eraser, Icons.auto_fix_normal, board.isTeacher ? tr('Eraser (touch a line to remove it)') : tr('Eraser (removes your own lines)')),
                if (board.isTeacher) tool(BoardTool.laser, Icons.my_location, tr('Laser pointer')),
                const SizedBox(width: 6),
                if (board.tool != BoardTool.eraser && board.tool != BoardTool.laser)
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
                if (board.tool == BoardTool.text)
                  PopupMenuButton<double>(
                    tooltip: tr('Text size'),
                    icon: const Icon(Icons.format_size, color: Colors.white),
                    onSelected: board.setTextSize,
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 0.02, child: Text(tr('Small'))),
                      PopupMenuItem(value: 0.03, child: Text(tr('Medium'))),
                      PopupMenuItem(value: 0.05, child: Text(tr('Large'))),
                    ],
                  ),
                if (board.tool == BoardTool.pen || board.tool == BoardTool.shape)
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
                if (board.whiteboard)
                  IconButton(tooltip: tr('Save this page as a picture'), color: Colors.white, icon: const Icon(Icons.save_alt), onPressed: () => _savePicture(context, board)),
                if (board.isTeacher) IconButton(tooltip: board.whiteboard ? tr('Clear this page') : tr('Clear all'), color: Colors.white, icon: const Icon(Icons.delete_sweep), onPressed: board.clear),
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
