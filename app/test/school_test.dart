import 'package:flutter_test/flutter_test.dart';
import 'package:kinora/services/school.dart';

ClassTime entry({List<int> days = const [], String? date, String time = '17:00', int minutes = 120, int tz = 300}) =>
    ClassTime('x', days, date, time, minutes, tz, '');

void main() {
  // Monday 4 January 2027, 17:00 in Pakistan is 12:00 UTC.
  test('weekly class: next start, and a running class still counts', () {
    final e = entry(days: [1, 3]);
    final sunday = DateTime.utc(2027, 1, 3, 10);
    expect(e.nextStarts(sunday), [DateTime.utc(2027, 1, 4, 12), DateTime.utc(2027, 1, 6, 12)]);
    final during = DateTime.utc(2027, 1, 4, 13);
    expect(nextClass([e], during)!.start, DateTime.utc(2027, 1, 4, 12));
    expect(e.nextStarts(during, notStarted: true), [DateTime.utc(2027, 1, 6, 12), DateTime.utc(2027, 1, 11, 12)]);
    expect(nextClass([e], DateTime.utc(2027, 1, 4, 14, 1))!.start, DateTime.utc(2027, 1, 6, 12));
  });

  test('class after midnight in Pakistan falls on the day before in UTC', () {
    expect(entry(days: [1], time: '02:00').nextStarts(DateTime.utc(2027, 1, 2)), [DateTime.utc(2027, 1, 3, 21)]);
  });

  test('one-day class disappears when it is over', () {
    final e = entry(date: '2027-01-04');
    expect(nextClass([e], DateTime.utc(2027, 1, 4, 13))!.start, DateTime.utc(2027, 1, 4, 12));
    expect(nextClass([e], DateTime.utc(2027, 1, 4, 14, 1)), isNull);
  });

  test('calendar link repeats weekly on the local weekday', () {
    final link = entry(days: [1, 3]).calendarLink('Physics', 'https://x', DateTime.utc(2027, 1, 3, 10))!;
    final start = DateTime.utc(2027, 1, 4, 12).toLocal();
    expect(link.queryParameters['dates'], startsWith('20270104T${start.hour.toString().padLeft(2, '0')}0000/'));
    expect(link.queryParameters['recur'], 'RRULE:FREQ=WEEKLY;BYDAY=MO,WE');
  });
}
