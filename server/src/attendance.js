// Who was in class and for how long. The video server reports every join and leave
// (LiveKit webhooks), so the time also counts when an app is closed or loses internet.
const LOST_MS = 5 * 3600e3; // no class is this long: the leave was missed

const push = (cls, e) => {
  cls.attendance ??= [];
  cls.attendance.push(e);
  if (cls.attendance.length > 50_000) cls.attendance.splice(0, cls.attendance.length - 50_000);
};
const last = (cls, test) => (cls.attendance ?? []).findLast(test);

// The student was given a pass for the class.
export const logPass = (cls, s, now = Date.now()) => push(cls, { studentId: s.id, name: s.name, at: new Date(now).toISOString() });

export function logJoined(cls, s, sid, now = Date.now()) {
  if (last(cls, (a) => a.sid === sid)) return;
  const e = last(cls, (a) => a.studentId === s.id);
  // The pass from a moment ago becomes this visit; otherwise it is a reconnect.
  if (e && !e.sid && now - Date.parse(e.at) < 10 * 60_000) e.sid = sid;
  else push(cls, { studentId: s.id, name: s.name, at: new Date(now).toISOString(), sid });
}

export function logLeft(cls, sid, now = Date.now()) {
  const e = last(cls, (a) => a.sid === sid);
  if (e && !e.left) e.left = new Date(now).toISOString();
}

export function logEnded(cls, now = Date.now()) {
  for (const a of cls.attendance ?? []) {
    if (a.sid && !a.left && now - Date.parse(a.at) < LOST_MS) a.left = new Date(now).toISOString();
  }
}

const dayOf = (iso, tz) => new Date(Date.parse(iso) + tz * 60_000).toISOString().slice(0, 10);

// One student's visits on one day. minutes is null when the time is not known
// (classes held before Kinora measured it).
function summary(visits, now) {
  if (!visits.length) return { present: false, firstJoin: null, lastLeft: null, minutes: null, inClass: false };
  const spans = [];
  let inClass = false;
  for (const v of visits) {
    if (!v.sid) continue;
    const start = Date.parse(v.at);
    if (v.left) spans.push([start, Date.parse(v.left)]);
    else if (now - start < LOST_MS) {
      spans.push([start, now]);
      inClass = true;
    }
  }
  // Two visits can overlap for a moment when a student changes device; count that time once.
  spans.sort((a, b) => a[0] - b[0]);
  let ms = 0, end = 0;
  for (const [a, b] of spans) {
    ms += Math.max(0, b - Math.max(a, end));
    end = Math.max(end, b);
  }
  return {
    present: true,
    firstJoin: visits[0].at,
    lastLeft: inClass || !end ? null : new Date(end).toISOString(),
    minutes: spans.length ? Math.round(ms / 60_000) : null,
    inClass,
  };
}

function byStudent(cls, test, tz) {
  const m = new Map(); // `${id}|${day}` -> visits
  for (const a of cls.attendance ?? []) {
    const day = dayOf(a.at, tz);
    if (!test(day)) continue;
    const k = `${a.studentId}|${day}`;
    m.has(k) ? m.get(k).push(a) : m.set(k, [a]);
  }
  return m;
}

export function attendanceForDay(cls, day, tz = 0, now = Date.now()) {
  const m = byStudent(cls, (d) => d === day, tz);
  return (cls.students ?? []).map((s) => ({ id: s.id, name: s.name, ...summary(m.get(`${s.id}|${day}`) ?? [], now) }));
}

// Sheets for the Excel file, for the days from..to (YYYY-MM-DD) on which anyone joined.
export function attendanceSheets(cls, from, to, tz = 0, now = Date.now()) {
  const m = byStudent(cls, (d) => d >= from && d <= to, tz);
  const days = [...new Set([...m.keys()].map((k) => k.split('|')[1]))].sort();
  const students = cls.students ?? [];
  const clock = (iso) => (iso ? new Date(Date.parse(iso) + tz * 60_000).toISOString().slice(11, 16) : '');
  const sum = (s, d) => summary(m.get(`${s.id}|${d}`) ?? [], now);
  return [
    {
      name: 'Summary',
      widths: [10, 26, 14, 12, 14, ...days.map(() => 12)],
      rows: [
        ['Student ID', 'Name', 'Days present', 'Class days', 'Total minutes', ...days],
        ...students.map((s) => {
          const all = days.map((d) => sum(s, d));
          return [s.id, s.name, all.filter((x) => x.present).length, days.length, all.reduce((n, x) => n + (x.minutes ?? 0), 0),
            ...all.map((x) => (x.present ? x.minutes ?? 'Present' : 'Absent'))];
        }),
      ],
    },
    {
      name: 'Every day',
      widths: [12, 10, 26, 10, 10, 10, 10],
      rows: [
        ['Date', 'Student ID', 'Name', 'Status', 'Joined', 'Left', 'Minutes'],
        ...days.flatMap((d) => students.map((s) => {
          const x = sum(s, d);
          return [d, s.id, s.name, x.present ? 'Present' : 'Absent', clock(x.firstJoin), x.inClass ? 'In class' : clock(x.lastLeft), x.minutes];
        })),
      ],
    },
  ];
}
