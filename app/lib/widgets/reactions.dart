import 'dart:async';
import 'package:flutter/material.dart';
import '../services/class_tools.dart';
import '../theme.dart';
import '../services/i18n.dart';

/// Emojis floating up over the class video.
class ReactionsOverlay extends StatelessWidget {
  const ReactionsOverlay({super.key, required this.tools});
  final ClassTools tools;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: LayoutBuilder(
          builder: (context, c) => Stack(children: [
            for (final r in tools.reactions)
              TweenAnimationBuilder<double>(
                key: ValueKey(r.id),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(seconds: 4),
                curve: Curves.easeOut,
                builder: (_, v, child) => Positioned(
                  left: r.x * c.maxWidth,
                  bottom: 20 + v * c.maxHeight * 0.55,
                  child: Opacity(opacity: v < 0.7 ? 1 : (1 - v) / 0.3, child: child),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(r.emoji, style: const TextStyle(fontSize: 38)),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                    child: Text(r.name, style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ),
                ]),
              ),
          ]),
        ),
      );
}

/// Choose a reaction, or a lasting answer such as "Slower" that the teacher sees next to your name.
Future<void> showReactionPicker(BuildContext context, ClassTools tools) => showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListenableBuilder(
          listenable: tools,
          builder: (_, __) => Padding(
            padding: const EdgeInsets.all(20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
                for (final e in ClassTools.reactionEmojis)
                  IconButton(
                    icon: Text(e, style: const TextStyle(fontSize: 30)),
                    onPressed: () {
                      tools.react(e);
                      Navigator.pop(ctx);
                    },
                  ),
              ]),
              const Divider(height: 28),
              Text(tr('Tell the teacher (stays next to your name)')),
              const SizedBox(height: 10),
              Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                for (final e in ClassTools.feedbackEmojis.entries)
                  ChoiceChip(
                    label: Text('${e.key} ${tr(e.value)}'),
                    selected: tools.myFeedback == e.key,
                    onSelected: (_) => tools.setFeedback(e.key),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );

/// Countdown shown to the whole class.
class ClassTimer extends StatefulWidget {
  const ClassTimer({super.key, required this.end, this.onStop});
  final DateTime end;

  /// Teacher: tap to stop the timer.
  final VoidCallback? onStop;
  @override
  State<ClassTimer> createState() => _ClassTimerState();
}

class _ClassTimerState extends State<ClassTimer> {
  late final Timer _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.end.difference(DateTime.now()).inSeconds;
    final done = left <= 0;
    return ActionChip(
      backgroundColor: done ? KinoraColors.coral : KinoraColors.teal,
      side: BorderSide.none,
      avatar: const Icon(Icons.timer, size: 18, color: Colors.white),
      label: Text(done ? tr("Time's up") : '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      tooltip: widget.onStop == null ? null : tr('Stop the timer'),
      onPressed: widget.onStop ?? () {},
    );
  }
}
