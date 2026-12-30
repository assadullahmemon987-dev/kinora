/// Timetable, homework and teacher account data from the class server.
library;

class ClassTime {
  ClassTime(this.id, this.days, this.date, this.time, this.minutes, this.tz, this.note);
  final String id, time, note;

  /// 1 = Monday ... 7 = Sunday. Empty for a class on one [date] (yyyy-mm-dd).
  final List<int> days;
  final String? date;
  final int minutes;

  /// The teacher's time zone, in minutes ahead of UTC.
  final int tz;

  static ClassTime fromJson(Map m) => ClassTime('${m['id']}', [for (final d in m['days'] as List? ?? const []) (d as num).toInt()],
      m['date'] as String?, '${m['time']}', (m['minutes'] as num).toInt(), (m['tz'] as num).toInt(), '${m['note'] ?? ''}');

  DateTime _startOn(DateTime utcDay) {
    final hm = time.split(':');
    return utcDay.add(Duration(minutes: int.parse(hm[0]) * 60 + int.parse(hm[1]) - tz));
  }

  /// The next start for each weekday (or the one date), in UTC. A class that has not
  /// ended yet still counts, unless [notStarted].
  List<DateTime> nextStarts(DateTime now, {bool notStarted = false}) {
    final after = notStarted ? now.toUtc() : now.toUtc().subtract(Duration(minutes: minutes));
    if (date != null) {
      final d = DateTime.parse(date!);
      final s = _startOn(DateTime.utc(d.year, d.month, d.day));
      return s.isAfter(after) ? [s] : [];
    }
    final today = DateTime.utc(now.toUtc().year, now.toUtc().month, now.toUtc().day);
    final out = <DateTime>[];
    for (final day in days) {
      for (var i = -2; i <= 9; i++) {
        final d = today.add(Duration(days: i));
        if (d.weekday != day) continue;
        final s = _startOn(d);
        if (s.isAfter(after)) {
          out.add(s);
          break;
        }
      }
    }
    return out..sort();
  }

  /// A Google Calendar page with this class filled in, repeating every week if it is weekly.
  Uri? calendarLink(String title, String link, DateTime now) {
    final starts = nextStarts(now);
    if (starts.isEmpty) return null;
    // Times without a zone are read in the calendar's own zone, the same as this device's.
    // UTC times would put a class before 5 in the morning on the wrong weekday in Pakistan.
    String stamp(DateTime d) => d.toLocal().toIso8601String().substring(0, 19).replaceAll(RegExp('[-:]'), '');
    const names = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
    final byDay = {for (final s in starts) names[s.toLocal().weekday - 1]}.join(',');
    return Uri.https('calendar.google.com', '/calendar/render', {
      'action': 'TEMPLATE',
      'text': title,
      'dates': '${stamp(starts.first)}/${stamp(starts.first.add(Duration(minutes: minutes)))}',
      'details': [if (note.isNotEmpty) note, link].join('\n'),
      if (date == null) 'recur': 'RRULE:FREQ=WEEKLY;BYDAY=$byDay',
    });
  }
}

/// The soonest class of a timetable that has not ended, or null.
({DateTime start, ClassTime item})? nextClass(List<ClassTime> items, DateTime now) {
  ({DateTime start, ClassTime item})? best;
  for (final i in items) {
    final s = i.nextStarts(now).firstOrNull;
    if (s != null && (best == null || s.isBefore(best.start))) best = (start: s, item: i);
  }
  return best;
}

class WorkFile {
  WorkFile(this.id, this.name, this.url, this.size);
  final String id, name, url;
  final int size;
  static List<WorkFile> list(Object? l, String base) => [
        for (final m in l as List? ?? const []) WorkFile('${m['id']}', '${m['name']}', '$base${m['url']}', (m['size'] as num?)?.toInt() ?? 0),
      ];
}

/// One student's work for one homework.
class Work {
  Work(this.studentId, this.name, this.text, this.files, this.at, this.late, this.mark, this.feedback, this.marked);
  final String studentId, name, text, feedback;
  final List<WorkFile> files;

  /// When it was handed in; null when it was not.
  final DateTime? at;
  final bool late, marked;
  final num? mark;

  static Work fromJson(Map m, String base) => Work('${m['id'] ?? ''}', '${m['name'] ?? ''}', '${m['text'] ?? ''}', WorkFile.list(m['files'], base),
      DateTime.tryParse('${m['at']}')?.toLocal(), m['late'] == true, m['mark'] as num?, '${m['feedback'] ?? ''}', m['markedAt'] != null);
}

class Homework {
  Homework(this.id, this.title, this.text, this.due, this.maxMark, this.files, this.mine, this.work);
  final String id, title, text;
  final DateTime? due;
  final num? maxMark;
  final List<WorkFile> files;

  /// The student's own work (student view).
  final Work? mine;

  /// Everyone's work (teacher view).
  final List<Work> work;

  static Homework fromJson(Map m, String base) => Homework(
      '${m['id']}',
      '${m['title']}',
      '${m['text'] ?? ''}',
      DateTime.tryParse('${m['due']}')?.toLocal(),
      m['maxMark'] as num?,
      WorkFile.list(m['files'], base),
      m['mine'] == null ? null : Work.fromJson(m['mine'] as Map, base),
      [for (final w in m['work'] as List? ?? const []) Work.fromJson(w as Map, base)]);
}
