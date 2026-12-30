import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api.dart';
import '../services/i18n.dart';
import '../services/reminders.dart';
import '../services/school.dart';
import '../theme.dart';
import '../widgets/invite.dart';

/// The class timetable. The teacher sets it; students see it and get reminders.
class ScheduleScreen extends StatefulWidget {
  const ScheduleScreen({super.key, required this.access});
  final ClassAccess access;
  @override
  State<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends State<ScheduleScreen> {
  String _title = '';
  List<ClassTime>? _items;
  String? _error;
  int _before = 10;

  @override
  void initState() {
    super.initState();
    _load();
    Reminders.minutesBefore().then((m) {
      if (mounted) setState(() => _before = m);
    });
  }

  Future<void> _load() async {
    try {
      final s = await KinoraApi.schedule(widget.access);
      if (!mounted) return;
      setState(() {
        _title = s.title;
        _items = s.items;
        _error = null;
      });
      if (s.items.isNotEmpty && _before > 0) await Reminders.askPermission();
      await Reminders.sync();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _add() async {
    final entry = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => const _AddTime());
    if (entry == null) return;
    try {
      final overlap = await KinoraApi.addClassTime(widget.access, entry);
      await _load();
      if (overlap && mounted) {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('Two classes at the same time')),
            content: Text(tr('Saved, but another class on this server is at the same time. '
                'The free server has room for one big class at a time, so please move one of them.')),
            actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('OK')))],
          ),
        );
      }
    } catch (e) {
      if (mounted) _snack('$e');
    }
  }

  Future<void> _delete(ClassTime t) async {
    try {
      await KinoraApi.deleteClassTime(widget.access, t.id);
      await _load();
    } catch (e) {
      if (mounted) _snack('$e');
    }
  }

  Future<void> _calendar(ClassTime t) async {
    final link = t.calendarLink(_title, await inviteLink(widget.access.code), DateTime.now());
    if (link != null) await launchUrl(link, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final items = _items;
    final next = items == null ? null : nextClass(items, now);
    return Scaffold(
      appBar: AppBar(title: Text(_title.isEmpty ? tr('Timetable') : tr('{0} timetable', [_title]))),
      floatingActionButton: widget.access.isTeacher
          ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: Text(tr('Add class time')))
          : null,
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
          : items == null
              ? const Center(child: CircularProgressIndicator())
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                      if (next != null)
                        Card(
                          color: KinoraColors.teal,
                          child: ListTile(
                            textColor: Colors.white,
                            iconColor: Colors.white,
                            leading: const Icon(Icons.event_available),
                            title: Text(next.start.isAfter(now.toUtc()) ? tr('Next class') : tr('Class time is now')),
                            subtitle: Text(formatDayTime(next.start.toLocal())),
                          ),
                        ),
                      if (items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                              widget.access.isTeacher
                                  ? tr('Add the days and times of this class. Students see them and get a reminder on Android phones.')
                                  : tr('Your teacher has not added class times yet.'),
                              textAlign: TextAlign.center),
                        ),
                      for (final t in items) _tile(t, now),
                      if (Reminders.supported) ...[
                        const Divider(height: 32),
                        ListTile(
                          leading: const Icon(Icons.notifications_active_outlined),
                          title: Text(tr('Remind me')),
                          trailing: DropdownButton<int>(
                            value: _before,
                            items: [
                              for (final m in Reminders.choices)
                                DropdownMenuItem(value: m, child: Text(m == 0 ? tr('Never') : tr('{0} minutes before', [m]))),
                            ],
                            onChanged: (m) {
                              setState(() => _before = m!);
                              Reminders.setMinutesBefore(m!);
                            },
                          ),
                        ),
                      ] else if (items.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(tr('For a reminder, tap the calendar button to add the class to Google Calendar. The Android app reminds you by itself.')),
                        ),
                    ]),
                  ),
                ),
    );
  }

  Widget _tile(ClassTime t, DateTime now) {
    final starts = t.nextStarts(now);
    if (starts.isEmpty) {
      // A single class that is over: only the teacher still sees it, to delete it.
      if (!widget.access.isTeacher) return const SizedBox.shrink();
    }
    final local = [for (final s in starts) s.toLocal()]..sort((a, b) => a.weekday - b.weekday);
    final when = starts.isEmpty
        ? '${t.date}'
        : t.date != null
            ? formatDay(local.first)
            : tr('Every {0}', [local.map((d) => weekdayName(d.weekday)).join(isUrdu ? '، ' : ', ')]);
    final end = starts.isEmpty ? null : local.first.add(Duration(minutes: t.minutes));
    return Card(
      child: ListTile(
        leading: Icon(t.date == null ? Icons.event_repeat : Icons.event),
        title: Text(when),
        subtitle: Text([
          if (end != null) '${formatTime(local.first)} - ${formatTime(end)}' else tr('Finished'),
          if (t.note.isNotEmpty) t.note,
        ].join('\n')),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (starts.isNotEmpty)
            IconButton(tooltip: tr('Add to Google Calendar'), icon: const Icon(Icons.edit_calendar_outlined), onPressed: () => _calendar(t)),
          if (widget.access.isTeacher)
            IconButton(tooltip: tr('Delete'), icon: const Icon(Icons.delete_outline), onPressed: () => _delete(t)),
        ]),
      ),
    );
  }
}

class _AddTime extends StatefulWidget {
  const _AddTime();
  @override
  State<_AddTime> createState() => _AddTimeState();
}

class _AddTimeState extends State<_AddTime> {
  bool _weekly = true;
  final Set<int> _days = {};
  DateTime _date = DateTime.now();
  TimeOfDay _time = const TimeOfDay(hour: 17, minute: 0);
  int _minutes = 120;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final at = DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);
    String two(int n) => n.toString().padLeft(2, '0');
    Navigator.pop(context, {
      if (_weekly) 'days': (_days.toList()..sort()) else 'date': '${_date.year}-${two(_date.month)}-${two(_date.day)}',
      'time': '${two(_time.hour)}:${two(_time.minute)}',
      'minutes': _minutes,
      'tz': (_weekly ? DateTime.now() : at).timeZoneOffset.inMinutes,
      'note': _note.text.trim(),
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('Add class time')),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, label: Text(tr('Every week'))),
                  ButtonSegment(value: false, label: Text(tr('One day'))),
                ],
                selected: {_weekly},
                onSelectionChanged: (v) => setState(() => _weekly = v.first),
              ),
              const SizedBox(height: 16),
              if (_weekly)
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (var d = 1; d <= 7; d++)
                    FilterChip(
                      label: Text(weekdayName(d)),
                      selected: _days.contains(d),
                      onSelected: (on) => setState(() => on ? _days.add(d) : _days.remove(d)),
                    ),
                ])
              else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.calendar_today),
                  title: Text(formatDay(_date)),
                  onTap: () async {
                    final today = DateTime.now();
                    final d = await showDatePicker(context: context, initialDate: _date, firstDate: today, lastDate: today.add(const Duration(days: 730)));
                    if (d != null) setState(() => _date = d);
                  },
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.schedule),
                title: Text(tr('Starts at {0}', [formatTime(DateTime(2024, 1, 1, _time.hour, _time.minute))])),
                onTap: () async {
                  final t = await showTimePicker(context: context, initialTime: _time);
                  if (t != null) setState(() => _time = t);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.hourglass_bottom),
                title: Text(tr('Length')),
                trailing: DropdownButton<int>(
                  value: _minutes,
                  items: [for (final m in const [30, 45, 60, 90, 120, 150, 180]) DropdownMenuItem(value: m, child: Text(tr('{0} minutes', [m])))],
                  onChanged: (m) => setState(() => _minutes = m!),
                ),
              ),
              const SizedBox(height: 8),
              TextField(controller: _note, maxLength: 200, decoration: InputDecoration(labelText: tr('Note (optional), e.g. Chapter 3'))),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(onPressed: _weekly && _days.isEmpty ? null : _save, child: Text(tr('Save'))),
        ],
      );
}
