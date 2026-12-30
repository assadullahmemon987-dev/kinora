import 'dart:math';
import 'package:flutter/material.dart';
import '../services/class_session.dart';
import '../services/class_tools.dart';
import '../services/i18n.dart';

/// Teacher and co-teachers: split the class into small groups, move students, visit and close rooms.
Future<void> showBreakoutDialog(BuildContext context, ClassSession s, {required void Function(int room) onVisit}) =>
    showDialog(context: context, builder: (_) => _BreakoutDialog(s: s, onVisit: onVisit));

class _BreakoutDialog extends StatefulWidget {
  const _BreakoutDialog({required this.s, required this.onVisit});
  final ClassSession s;
  final void Function(int room) onVisit;
  @override
  State<_BreakoutDialog> createState() => _BreakoutDialogState();
}

class _BreakoutDialogState extends State<_BreakoutDialog> {
  ClassSession get s => widget.s;
  late int _rooms = max(1, s.tools.breakoutRooms);
  late Map<String, int> _assign = {...s.tools.breakoutAssign};
  bool _busy = false;
  String? _error;

  bool get _open => s.tools.breakoutRooms > 0;

  /// Co-teachers can visit any room, so they are not put in one.
  List<({String id, String name})> get _students => [
        for (final p in s.students)
          if (!s.isCoTeacher(p)) (id: p.identity.replaceFirst('s-', ''), name: p.name),
      ]..sort((a, b) => a.name.compareTo(b.name));

  @override
  void initState() {
    super.initState();
    if (!_open) {
      _rooms = (_students.length / 4).ceil().clamp(1, 20);
      _shuffle();
    }
  }

  void _shuffle() => _assign = splitIntoRooms([for (final p in _students) p.id], _rooms);

  Future<void> _run(Future<void> Function() task, {bool close = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
      if (close && mounted) Navigator.pop(context);
    } catch (e) {
      _error = '$e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _broadcast() async {
    final c = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Message to all rooms')),
        content: TextField(controller: c, autofocus: true, maxLength: 300, decoration: InputDecoration(hintText: tr('e.g. 2 minutes left'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(tr('Send'))),
        ],
      ),
    );
    if (text != null && text.isNotEmpty) await s.broadcast(text);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: s,
        builder: (context, _) {
          final students = _students;
          return AlertDialog(
            title: Text(_open ? tr('Breakout rooms are open') : tr('Breakout rooms')),
            content: SizedBox(
              width: 460,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text(tr('Rooms')),
                  IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: _rooms > 1 ? () => _setRooms(_rooms - 1) : null),
                  Text('$_rooms', style: Theme.of(context).textTheme.titleMedium),
                  IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: _rooms < 20 ? () => _setRooms(_rooms + 1) : null),
                  const Spacer(),
                  if (!_open)
                    TextButton.icon(onPressed: () => setState(_shuffle), icon: const Icon(Icons.shuffle), label: Text(tr('Mix again'))),
                ]),
                if (_open)
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    for (var n = 1; n <= s.tools.breakoutRooms; n++)
                      ActionChip(
                        avatar: const Icon(Icons.login, size: 18),
                        label: Text(tr('Visit room {0}', [n])),
                        onPressed: () {
                          Navigator.pop(context);
                          widget.onVisit(n);
                        },
                      ),
                    ActionChip(avatar: const Icon(Icons.campaign, size: 18), label: Text(tr('Message all rooms')), onPressed: _broadcast),
                  ]),
                const Divider(),
                if (students.isEmpty) Padding(padding: EdgeInsets.all(12), child: Text(tr('No students have joined yet.'))),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final p in students)
                      ListTile(
                        dense: true,
                        title: Text(p.name),
                        trailing: DropdownButton<int>(
                          value: _assign[p.id] ?? 0,
                          items: [
                            DropdownMenuItem(value: 0, child: Text(tr('Main class'))),
                            for (var n = 1; n <= _rooms; n++) DropdownMenuItem(value: n, child: Text(tr('Room {0}', [n]))),
                          ],
                          onChanged: (n) => setState(() => n == 0 ? _assign.remove(p.id) : _assign[p.id] = n!),
                        ),
                      ),
                  ]),
                ),
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
              if (_open) TextButton(onPressed: _busy ? null : () => _run(s.closeBreakouts, close: true), child: Text(tr('Close all rooms'))),
              FilledButton(
                onPressed: _busy || _assign.isEmpty ? null : () => _run(() => s.openBreakouts(_rooms, {..._assign}), close: true),
                child: Text(_open ? tr('Save changes') : tr('Open rooms')),
              ),
            ],
          );
        },
      );

  void _setRooms(int n) => setState(() {
        _rooms = n;
        // Before opening, spread everyone again; afterwards only the students of a removed room lose their place.
        _open ? _assign.removeWhere((_, r) => r > n) : _shuffle();
      });
}
