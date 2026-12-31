import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show Bidi;

enum BoardTool { pen, highlighter, shape, text, eraser, laser }

/// Shapes are drawn by dragging from one point to another. [code] is the name in messages.
enum BoardShape {
  line('l'),
  dashed('d'),
  arrow('a'),
  rectangle('r'),
  circle('c'), // from the centre outwards
  triangle('t'), // right-angled, for slopes and vectors
  axes('x'); // graph axes

  const BoardShape(this.code);
  final String code;
}

/// Height of the drawing area when its width is 1.
const boardHeight = 9 / 16;

/// One drawn line, shape or text. Points are stored 0..1 relative to the drawing area,
/// so they line up on every screen size.
class Stroke {
  Stroke(this.id, this.tool, this.color, this.width, [List<Offset>? points, this.owner, this.shape, this.text]) : points = points ?? [];
  final String id;
  final BoardTool tool; // pen, highlighter, shape or text
  final Color color;
  /// Relative to the area's width: how thick the line is, or how big the letters are.
  final double width;
  /// Every point of a line; the start and end of a drag for a shape; the top corner of a text.
  final List<Offset> points;
  /// Identity of the student who drew it; null for the teacher.
  final String? owner;
  final BoardShape? shape;
  final String? text;

  static const maxText = 500;

  /// The straight lines that make up this drawing, measured in area widths both ways.
  List<List<Offset>> get outline {
    final pts = [for (final p in points) Offset(p.dx, p.dy * boardHeight)];
    final kind = shape;
    if (kind == null || pts.length < 2) return [pts];
    final a = pts.first, b = pts.last;
    List<Offset> head(Offset from, Offset to) {
      final length = (to - from).distance;
      if (length == 0) return [to];
      final back = (from - to) / length * min(max(0.016, width * 4), length);
      Offset turn(double r) => Offset(back.dx * cos(r) - back.dy * sin(r), back.dx * sin(r) + back.dy * cos(r));
      return [to + turn(0.45), to, to + turn(-0.45)];
    }

    switch (kind) {
      case BoardShape.line:
      case BoardShape.dashed:
        return [[a, b]];
      case BoardShape.arrow:
        return [[a, b], head(a, b)];
      case BoardShape.rectangle:
        return [[a, Offset(b.dx, a.dy), b, Offset(a.dx, b.dy), a]];
      case BoardShape.circle:
        final r = (b - a).distance;
        return [[for (var i = 0; i <= 96; i++) a + Offset.fromDirection(i * pi / 48, r)]];
      case BoardShape.triangle:
        return [[a, b, Offset(a.dx, b.dy), a]];
      case BoardShape.axes:
        final box = Rect.fromPoints(a, b);
        return [
          [box.topLeft, box.bottomLeft, box.bottomRight],
          head(box.bottomLeft, box.topLeft),
          head(box.bottomLeft, box.bottomRight),
        ];
    }
  }

  /// Text is laid out for an area 1000 wide and then scaled, so its lines break
  /// in the same places on small and large screens.
  static const textScale = 1000.0;
  bool get _rtl => Bidi.detectRtlDirectionality(text ?? '');
  late final TextPainter textPainter = TextPainter(
    text: TextSpan(text: text, style: TextStyle(color: color, fontSize: width * textScale, height: 1.25)),
    textDirection: _rtl ? TextDirection.rtl : TextDirection.ltr,
  )..layout(maxWidth: max(100, (_rtl ? points.first.dx : 1 - points.first.dx) * textScale));

  /// Where the text is, in area widths. Urdu runs to the left of its point.
  Rect get textBox {
    final p = Offset(points.first.dx, points.first.dy * boardHeight);
    final size = textPainter.size / textScale;
    return (_rtl ? p.translate(-size.width, 0) : p) & size;
  }

  /// Whether [p] (0..1) touches this drawing, within [radius] area widths.
  bool touches(Offset p, double radius) {
    if (points.isEmpty) return false;
    final q = Offset(p.dx, p.dy * boardHeight);
    if (text != null) return textBox.inflate(radius / 2).contains(q);
    for (final l in outline) {
      for (var i = 0; i < l.length; i++) {
        final a = l[i], d = l[min(i + 1, l.length - 1)] - a;
        final along = d.distanceSquared == 0 ? 0.0 : (((q - a).dx * d.dx + (q - a).dy * d.dy) / d.distanceSquared).clamp(0.0, 1.0);
        if ((a + d * along - q).distance < radius + width / 2) return true;
      }
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'k': switch (tool) { BoardTool.highlighter => 'h', BoardTool.shape => 's', BoardTool.text => 't', _ => 'p' },
        'c': color.toARGB32(),
        'w': width,
        'p': [for (final o in points) ...[_r(o.dx), _r(o.dy)]],
        if (owner != null) 'o': owner,
        if (shape != null) 'f': shape!.code,
        if (text != null) 'x': text,
      };

  static Stroke fromJson(Map m, {String? owner}) {
    final points = _pts(m['p']);
    // A shape this version does not know is shown as a line.
    final shape = m['k'] == 's' ? BoardShape.values.firstWhere((s) => s.code == m['f'], orElse: () => BoardShape.line) : null;
    final text = m['k'] == 't' ? _limit('${m['x']}') : null;
    if (text != null && points.isEmpty) throw const FormatException('Text without a place');
    return Stroke(
      '${m['id']}',
      switch (m['k']) { 'h' => BoardTool.highlighter, 's' => BoardTool.shape, 't' => BoardTool.text, _ => BoardTool.pen },
      Color((m['c'] as num).toInt()),
      (m['w'] as num).toDouble(),
      points,
      owner ?? m['o'] as String?,
      shape,
      text,
    );
  }

  static String _limit(String s) => s.runes.length <= maxText ? s : String.fromCharCodes(s.runes.take(maxText));
}

double _r(double v) => (v * 10000).roundToDouble() / 10000;
List<Offset> _pts(dynamic raw) {
  final l = (raw as List).cast<num>();
  return [for (var i = 0; i + 1 < l.length; i += 2) Offset(l[i].toDouble(), l[i + 1].toDouble())];
}

typedef BoardSend = Future<void> Function(Map<String, dynamic> msg, {bool reliable, List<String>? to});

/// Shared drawing state for the whiteboard and screen annotations.
/// Changes are sent as small data messages that everyone applies, so all see
/// the same picture. The teacher can always draw. Students can draw only on the
/// whiteboard, only when the teacher allows it, and can erase only their own lines.
class BoardModel extends ChangeNotifier {
  BoardModel({required this.isTeacher, required this.send, this.myId});
  final bool isTeacher;
  final BoardSend send;
  /// This student's identity in the class.
  final String? Function()? myId;

  // Who may draw: everyone or no one, with exceptions the other way round.
  bool allMayDraw = false;
  final Set<String> drawExceptions = {};
  bool mayDraw(String? identity) => identity != null && allMayDraw != drawExceptions.contains(identity);

  bool get canDraw => isTeacher || mayDraw(myId?.call());
  /// The pens are out and work on what is on the stage now.
  bool get drawing => canDraw && annotating && (isTeacher || whiteboard);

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

  // What this person has selected
  BoardTool tool = BoardTool.pen;
  Color penColor = palette[1];
  Color highlightColor = highlighterColors[0];
  double penSize = 0.004;
  BoardShape shape = BoardShape.arrow;
  double textSize = 0.03;

  /// true: show the white board; false: draw over the shared screen / video.
  bool whiteboard = false;
  /// Drawing tools visible. Everyone always sees strokes.
  bool annotating = false;

  /// The whiteboard's pages. The teacher turns them for everyone.
  static const maxPages = 30;
  final List<List<Stroke>> pages = [[]];
  int page = 0;
  List<Stroke> get boardStrokes => pages[page];
  final List<Stroke> screenStrokes = [];
  List<Stroke> get strokes => whiteboard ? boardStrokes : screenStrokes;

  // Name of a drawing area in messages: 's' is the shared screen, 'b' the first
  // page, then 'b1', 'b2'... Apps from before pages know only 'b' and 's'.
  static String _pageName(int i) => i == 0 ? 'b' : 'b$i';
  String get _surface => whiteboard ? _pageName(page) : 's';
  List<Stroke>? _pageNamed(String s) {
    for (var i = 0; i < pages.length; i++) {
      if (_pageName(i) == s) return pages[i];
    }
    return null;
  }

  // Lines for a page that is not here go nowhere.
  List<Stroke> _list(String s) => s == 's' ? screenStrokes : _pageNamed(s) ?? [];

  Map<String, dynamic> get _pageMessage => {'t': 'pg', 'n': pages.length, 'i': page};

  /// Teacher: show page [i] to everyone. The page after the last one is a new page.
  void goToPage(int i) {
    if (!isTeacher || i < 0 || i > pages.length || i >= maxPages) return;
    _stopStroke();
    if (i == pages.length) pages.add([]);
    page = i;
    notifyListeners();
    send(_pageMessage);
  }

  void _stopStroke() {
    _sendPending();
    _current = null;
  }

  Offset? laser;
  Timer? _laserTimer;

  Stroke? _current;
  final List<Offset> _pending = [];
  Timer? _flush;
  final _rand = Random();

  // ---------- drawing on this device ----------

  void setTool(BoardTool t) {
    tool = t;
    notifyListeners();
  }

  void setColor(Color c) {
    if (tool == BoardTool.highlighter) {
      highlightColor = c;
    } else {
      penColor = c;
      if (tool != BoardTool.shape && tool != BoardTool.text) tool = BoardTool.pen;
    }
    notifyListeners();
  }

  void setPenSize(double s) {
    penSize = s;
    notifyListeners();
  }

  void setShape(BoardShape s) {
    shape = s;
    tool = BoardTool.shape;
    notifyListeners();
  }

  void setTextSize(double s) {
    textSize = s;
    notifyListeners();
  }

  void toggleAnnotating() {
    annotating = !annotating;
    if (!annotating) _showLaser(null);
    notifyListeners();
  }

  void setWhiteboard(bool on) {
    _stopStroke();
    whiteboard = on;
    if (on) annotating = true;
    notifyListeners();
    send({'t': 'board', 'on': on});
  }

  /// Teacher: let every student draw, or none. Opens the whiteboard when turned on.
  void setAllMayDraw(bool on) {
    allMayDraw = on;
    drawExceptions.clear();
    _permissionChanged(open: on);
  }

  /// Teacher: change one student.
  void setMayDraw(String identity, bool on) {
    on == allMayDraw ? drawExceptions.remove(identity) : drawExceptions.add(identity);
    _permissionChanged(open: on);
  }

  void _permissionChanged({required bool open}) {
    notifyListeners();
    send(_permission);
    if (open && !whiteboard) setWhiteboard(true);
  }

  Map<String, dynamic> get _permission => {'t': 'draw-perm', 'all': allMayDraw, 'ids': [...drawExceptions]};

  /// Teacher joined: students still in the class may hold the picture and
  /// permissions of an earlier visit, so start everyone from the same state.
  Future<void> announce() async {
    await send(_permission);
    await send(_pageMessage);
    await send({'t': 'board', 'on': whiteboard});
    await send({'t': 'dc', 's': 'b'});
    await send({'t': 'dc', 's': 's'});
  }

  void start(Offset p) {
    if (!drawing) return;
    switch (tool) {
      case BoardTool.laser:
        _laserMove(p);
      case BoardTool.eraser:
        _eraseAt(p);
      case BoardTool.text:
        break; // Typed in a box, see putText.
      case BoardTool.shape:
        // Shown once it has a size, so a tap leaves nothing behind.
        _current = Stroke(_newId(), tool, penColor, penSize, [p], _me, shape);
      case BoardTool.pen:
      case BoardTool.highlighter:
        final hl = tool == BoardTool.highlighter;
        _current = Stroke(
          _newId(),
          tool,
          hl ? highlightColor.withValues(alpha: 0.4) : penColor,
          hl ? penSize * 5 : penSize,
          [p],
          _me,
        );
        strokes.add(_current!);
        notifyListeners();
        send({'t': 'ds', 's': _surface, ..._current!.toJson()});
    }
  }

  String _newId() => '${DateTime.now().microsecondsSinceEpoch}${_rand.nextInt(999)}';
  String? get _me => isTeacher ? null : myId?.call();

  void move(Offset p) {
    if (!drawing) return;
    switch (tool) {
      case BoardTool.laser:
        _laserMove(p);
      case BoardTool.eraser:
        _eraseAt(p);
      case BoardTool.text:
        break;
      case BoardTool.shape:
        final s = _current;
        if (s == null || s.shape == null) return;
        if (s.points.length == 1) {
          if ((s.points.first - p).distance < 0.008) return;
          s.points.add(p);
          strokes.add(s);
        } else {
          s.points.last = p;
        }
        _shapeChanged = true;
        _startFlush();
        notifyListeners();
      case BoardTool.pen:
      case BoardTool.highlighter:
        final s = _current;
        if (s == null || s.shape != null) return;
        if (s.points.isNotEmpty && (s.points.last - p).distance < 0.0015) return;
        s.points.add(p);
        _pending.add(p);
        _startFlush();
        notifyListeners();
    }
  }

  bool _shapeChanged = false;
  void _startFlush() => _flush ??= Timer(Duration(milliseconds: isTeacher ? 60 : 200), _sendPending);

  /// The person's own text at [p] (any text for the teacher), to change it.
  Stroke? textAt(Offset p) {
    for (final s in strokes.reversed) {
      if (s.text != null && _mayErase(s) && s.touches(p, 0.01)) return s;
    }
    return null;
  }

  /// Opens a place for text at [p] on the page that is shown now. Call the result
  /// with the typed text; empty text removes [old]. The page may be turned meanwhile.
  void Function(String) textEntry(Offset p, {Stroke? old}) {
    final surface = _surface;
    return (typed) {
      if (!canDraw) return;
      final list = _list(surface);
      final text = Stroke._limit(typed.trimRight());
      if (text.trim().isEmpty) {
        if (old == null) return;
        list.removeWhere((s) => s.id == old.id);
        notifyListeners();
        send({'t': 'de', 's': surface, 'ids': [old.id]});
        return;
      }
      // Leave some room beside and below the first letter.
      final size = old?.width ?? textSize;
      final rtl = Bidi.detectRtlDirectionality(text);
      final at = old?.points.first ??
          Offset(p.dx.clamp(rtl ? 0.15 : 0.0, rtl ? 1.0 : 0.85), max(0, min(p.dy, 1 - size * 1.25 / boardHeight)));
      final s = Stroke(old?.id ?? _newId(), BoardTool.text, old?.color ?? penColor, size, [at], old == null ? _me : old.owner, null, text);
      _put(list, s);
      notifyListeners();
      send({'t': 'ds', 's': surface, ...s.toJson()});
    };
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
    if (s != null && _shapeChanged) {
      // A shape is small, so it is sent whole each time.
      _shapeChanged = false;
      send({'t': 'ds', 's': _surface, ...s.toJson()});
      return;
    }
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
    final hit = strokes.where((s) => _mayErase(s) && s.touches(p, radius)).map((s) => s.id).toList();
    if (hit.isEmpty) return;
    strokes.removeWhere((s) => hit.contains(s.id));
    notifyListeners();
    send({'t': 'de', 's': _surface, 'ids': hit});
  }

  bool _mayErase(Stroke s) => isTeacher || s.owner == myId?.call();

  /// Removes this person's own last line.
  void undo() {
    final i = strokes.lastIndexWhere((s) => s.owner == _me);
    if (i < 0) return;
    final s = strokes.removeAt(i);
    notifyListeners();
    send({'t': 'de', 's': _surface, 'ids': [s.id]});
  }

  void clear() {
    if (!isTeacher) return;
    strokes.clear();
    notifyListeners();
    send({'t': 'dc', 's': _surface});
  }

  /// Sends the whole picture to a student who just joined.
  Future<void> syncTo(String identity) async {
    await send(_permission, to: [identity]);
    await send(_pageMessage, to: [identity]);
    await send({'t': 'board', 'on': whiteboard}, to: [identity]);
    final all = {for (var i = 0; i < pages.length; i++) _pageName(i): pages[i], 's': screenStrokes};
    for (final entry in all.entries) {
      // Lines can be added or erased while this is sending.
      for (final s in List.of(entry.value)) {
        if (!entry.value.contains(s)) continue;
        // Long strokes are split so each message stays small.
        final pts = s.points;
        for (var i = 0; i < pts.length; i += 300) {
          final part = pts.sublist(i, min(i + 300, pts.length));
          if (i == 0) {
            await send({'t': 'ds', 's': entry.key, ...Stroke(s.id, s.tool, s.color, s.width, part, s.owner, s.shape, s.text).toJson()}, to: [identity]);
          } else {
            await send({'t': 'dp', 's': entry.key, 'id': s.id, 'p': [for (final o in part) ...[_r(o.dx), _r(o.dy)]]}, to: [identity]);
          }
        }
      }
    }
  }

  // ---------- messages from others ----------

  /// A drawing message from a student. Ignored unless the teacher allowed them
  /// to draw, and it can only add or change that student's own whiteboard lines.
  /// Returns true if the message was a board message.
  bool handleStudent(Map<String, dynamic> m, String from) {
    if (!const {'ds', 'dp', 'de', 'dc', 'lz', 'board', 'pg', 'draw-perm'}.contains(m['t'])) return false;
    final list = _pageNamed('${m['s']}');
    if (!mayDraw(from) || list == null) return true;
    try {
      switch (m['t']) {
        case 'ds':
          final s = Stroke.fromJson(m, owner: from);
          if (list.any((x) => x.id == s.id && x.owner != from)) return true;
          _put(list, s);
        case 'dp':
          final pts = _pts(m['p']);
          for (final s in list) {
            if (s.id == '${m['id']}' && s.owner == from) s.points.addAll(pts);
          }
        case 'de':
          final ids = (m['ids'] as List).map((e) => '$e').toSet();
          list.removeWhere((s) => s.owner == from && ids.contains(s.id));
      }
    } catch (_) {
      return true; // Not a message this app understands.
    }
    notifyListeners();
    return true;
  }

  /// Adds a drawing, or changes it in place when it is already there.
  static void _put(List<Stroke> list, Stroke s) {
    final i = list.indexWhere((x) => x.id == s.id);
    i < 0 ? list.add(s) : list[i] = s;
  }

  /// A message from the teacher. Returns true if it was a board message.
  bool handle(Map<String, dynamic> m) {
    switch (m['t']) {
      case 'pg':
        _stopStroke();
        final n = (m['n'] as num).toInt().clamp(1, maxPages);
        while (pages.length < n) {
          pages.add([]);
        }
        pages.length = n;
        page = (m['i'] as num).toInt().clamp(0, n - 1);
      case 'board':
        _stopStroke();
        whiteboard = m['on'] == true;
      case 'draw-perm':
        final could = canDraw;
        allMayDraw = m['all'] == true;
        drawExceptions
          ..clear()
          ..addAll((m['ids'] as List).map((e) => '$e'));
        if (could && !canDraw) {
          annotating = false;
          _pending.clear();
          _shapeChanged = false;
          _current = null;
        }
      case 'ds':
        final list = _list('${m['s']}');
        final s = Stroke.fromJson(m);
        _put(list, s);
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
