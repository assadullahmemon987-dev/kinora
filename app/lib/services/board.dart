import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';

enum BoardTool { pen, highlighter, eraser, laser }

/// One drawn line. Points are stored 0..1 relative to the drawing area,
/// so they line up on every screen size.
class Stroke {
  Stroke(this.id, this.tool, this.color, this.width, [List<Offset>? points]) : points = points ?? [];
  final String id;
  final BoardTool tool; // pen or highlighter
  final Color color;
  final double width; // relative to area width
  final List<Offset> points;

  Map<String, dynamic> toJson() => {
        'id': id,
        'k': tool == BoardTool.highlighter ? 'h' : 'p',
        'c': color.toARGB32(),
        'w': width,
        'p': [for (final o in points) ...[_r(o.dx), _r(o.dy)]],
      };

  static Stroke fromJson(Map m) => Stroke(
        '${m['id']}',
        m['k'] == 'h' ? BoardTool.highlighter : BoardTool.pen,
        Color((m['c'] as num).toInt()),
        (m['w'] as num).toDouble(),
        _pts(m['p']),
      );
}

double _r(double v) => (v * 10000).roundToDouble() / 10000;
List<Offset> _pts(dynamic raw) {
  final l = (raw as List).cast<num>();
  return [for (var i = 0; i + 1 < l.length; i += 2) Offset(l[i].toDouble(), l[i + 1].toDouble())];
}

typedef BoardSend = Future<void> Function(Map<String, dynamic> msg, {bool reliable, List<String>? to});

/// Shared drawing state for the whiteboard and screen annotations.
/// The teacher draws; changes are sent as small data messages and
/// students apply them, so everyone sees the same picture.
class BoardModel extends ChangeNotifier {
  BoardModel({required this.canDraw, required this.send});
  final bool canDraw;
  final BoardSend send;

  static const palette = [
    Color(0xFF1E2324), // black
    Color(0xFFE53935), // red
    Color(0xFF1E88E5), // blue
    Color(0xFF43A047), // green
    Color(0xFFFF6F59), // coral
    Color(0xFF8E24AA), // purple
    Color(0xFFFFFFFF), // white
  ];
  static const highlighterColors = [Color(0xFFFFEB3B), Color(0xFF76FF03), Color(0xFF40C4FF), Color(0xFFFF80AB)];

  // What the teacher has selected
  BoardTool tool = BoardTool.pen;
  Color penColor = palette[1];
  Color highlightColor = highlighterColors[0];
  double penSize = 0.004;

  /// true: show the white board; false: draw over the shared screen / video.
  bool whiteboard = false;
  /// Drawing tools visible (teacher). Students always see strokes.
  bool annotating = false;

  final List<Stroke> boardStrokes = [];
  final List<Stroke> screenStrokes = [];
  List<Stroke> get strokes => whiteboard ? boardStrokes : screenStrokes;
  String get _surface => whiteboard ? 'b' : 's';
  List<Stroke> _list(String s) => s == 'b' ? boardStrokes : screenStrokes;

  Offset? laser;
  Timer? _laserTimer;

  Stroke? _current;
  final List<Offset> _pending = [];
  Timer? _flush;
  final _rand = Random();

  // ---------- teacher input ----------

  void setTool(BoardTool t) {
    tool = t;
    notifyListeners();
  }

  void setColor(Color c) {
    if (tool == BoardTool.highlighter) {
      highlightColor = c;
    } else {
      penColor = c;
      tool = BoardTool.pen;
    }
    notifyListeners();
  }

  void setPenSize(double s) {
    penSize = s;
    notifyListeners();
  }

  void toggleAnnotating() {
    annotating = !annotating;
    if (!annotating) _showLaser(null);
    notifyListeners();
  }

  void setWhiteboard(bool on) {
    whiteboard = on;
    if (on) annotating = true;
    notifyListeners();
    send({'t': 'board', 'on': on});
  }

  void start(Offset p) {
    if (!canDraw) return;
    switch (tool) {
      case BoardTool.laser:
        _laserMove(p);
      case BoardTool.eraser:
        _eraseAt(p);
      case BoardTool.pen:
      case BoardTool.highlighter:
        final hl = tool == BoardTool.highlighter;
        _current = Stroke(
          '${DateTime.now().microsecondsSinceEpoch}${_rand.nextInt(999)}',
          tool,
          hl ? highlightColor.withValues(alpha: 0.4) : penColor,
          hl ? penSize * 5 : penSize,
          [p],
        );
        strokes.add(_current!);
        notifyListeners();
        send({'t': 'ds', 's': _surface, ..._current!.toJson()});
    }
  }

  void move(Offset p) {
    if (!canDraw) return;
    switch (tool) {
      case BoardTool.laser:
        _laserMove(p);
      case BoardTool.eraser:
        _eraseAt(p);
      case BoardTool.pen:
      case BoardTool.highlighter:
        final s = _current;
        if (s == null) return;
        if (s.points.isNotEmpty && (s.points.last - p).distance < 0.0015) return;
        s.points.add(p);
        _pending.add(p);
        _flush ??= Timer(const Duration(milliseconds: 60), _sendPending);
        notifyListeners();
    }
  }

  void end() {
    _sendPending();
    _current = null;
    if (tool == BoardTool.laser) {
      _laserTimer?.cancel();
      _laserTimer = Timer(const Duration(milliseconds: 800), () {
        _showLaser(null);
        send({'t': 'lz'}, reliable: false);
      });
    }
  }

  void _sendPending() {
    _flush?.cancel();
    _flush = null;
    final s = _current;
    if (s == null || _pending.isEmpty) return;
    send({'t': 'dp', 's': _surface, 'id': s.id, 'p': [for (final o in _pending) ...[_r(o.dx), _r(o.dy)]]});
    _pending.clear();
  }

  DateTime _lastLaserSend = DateTime(0);
  void _laserMove(Offset p) {
    _laserTimer?.cancel();
    _showLaser(p);
    final now = DateTime.now();
    if (now.difference(_lastLaserSend).inMilliseconds >= 40) {
      _lastLaserSend = now;
      send({'t': 'lz', 'x': _r(p.dx), 'y': _r(p.dy)}, reliable: false);
    }
  }

  void _showLaser(Offset? p) {
    laser = p;
    notifyListeners();
  }

  void _eraseAt(Offset p) {
    const radius = 0.015;
    final hit = strokes.where((s) => s.points.any((q) => (q - p).distance < radius + s.width)).map((s) => s.id).toList();
    if (hit.isEmpty) return;
    strokes.removeWhere((s) => hit.contains(s.id));
    notifyListeners();
    send({'t': 'de', 's': _surface, 'ids': hit});
  }

  void undo() {
    if (strokes.isEmpty) return;
    final s = strokes.removeLast();
    notifyListeners();
    send({'t': 'de', 's': _surface, 'ids': [s.id]});
  }

  void clear() {
    strokes.clear();
    notifyListeners();
    send({'t': 'dc', 's': _surface});
  }

  /// Sends the whole picture to a student who just joined.
  Future<void> syncTo(String identity) async {
    await send({'t': 'board', 'on': whiteboard}, to: [identity]);
    for (final entry in {'b': boardStrokes, 's': screenStrokes}.entries) {
      for (final s in entry.value) {
        // Long strokes are split so each message stays small.
        final pts = s.points;
        for (var i = 0; i < pts.length; i += 300) {
          final part = pts.sublist(i, min(i + 300, pts.length));
          if (i == 0) {
            await send({'t': 'ds', 's': entry.key, ...Stroke(s.id, s.tool, s.color, s.width, part).toJson()}, to: [identity]);
          } else {
            await send({'t': 'dp', 's': entry.key, 'id': s.id, 'p': [for (final o in part) ...[_r(o.dx), _r(o.dy)]]}, to: [identity]);
          }
        }
      }
    }
  }

  // ---------- messages from the teacher (students) ----------

  /// Returns true if the message was a board message.
  bool handle(Map<String, dynamic> m) {
    switch (m['t']) {
      case 'board':
        whiteboard = m['on'] == true;
      case 'ds':
        final list = _list('${m['s']}');
        final s = Stroke.fromJson(m);
        list.removeWhere((x) => x.id == s.id);
        list.add(s);
      case 'dp':
        final list = _list('${m['s']}');
        for (final s in list) {
          if (s.id == '${m['id']}') {
            s.points.addAll(_pts(m['p']));
            break;
          }
        }
      case 'de':
        final ids = (m['ids'] as List).map((e) => '$e').toSet();
        _list('${m['s']}').removeWhere((s) => ids.contains(s.id));
      case 'dc':
        _list('${m['s']}').clear();
      case 'lz':
        laser = m['x'] == null ? null : Offset((m['x'] as num).toDouble(), (m['y'] as num).toDouble());
        _laserTimer?.cancel();
        if (laser != null) _laserTimer = Timer(const Duration(seconds: 2), () => _showLaser(null));
      default:
        return false;
    }
    notifyListeners();
    return true;
  }

  @override
  void dispose() {
    _flush?.cancel();
    _laserTimer?.cancel();
    super.dispose();
  }
}
