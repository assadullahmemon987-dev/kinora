// Class timetable. An entry is weekly (days 1 = Monday ... 7 = Sunday) or on one date.
// Times are wall-clock times at the teacher's offset from UTC (Pakistan = 300 minutes).
import { randomBytes } from 'node:crypto';

const DAY = 864e5;

export function parseEntry(b) {
  const { time, minutes, note, tz, date } = b ?? {};
  const days = [...new Set((Array.isArray(b?.days) ? b.days : []).filter((d) => Number.isInteger(d) && d >= 1 && d <= 7))].sort();
  if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(time ?? '')) return { error: 'Choose a start time.' };
  if (!Number.isInteger(minutes) || minutes < 10 || minutes > 240) return { error: 'A class can last from 10 minutes to 4 hours.' };
  if (!Number.isInteger(tz) || Math.abs(tz) > 840) return { error: 'Wrong time zone.' };
  const oneDate = /^\d{4}-\d{2}-\d{2}$/.test(date ?? '') && !Number.isNaN(Date.parse(date)) ? date : null;
  if (!oneDate && !days.length) return { error: 'Choose at least one day.' };
  return {
    entry: {
      id: randomBytes(6).toString('hex'),
      ...(oneDate ? { date: oneDate } : { days }),
      time, minutes, tz,
      note: String(note ?? '').trim().slice(0, 200),
    },
  };
}

// Start and end (ms) of each class between two moments.
export function occurrences(e, from, to) {
  const [h, m] = e.time.split(':').map(Number);
  const out = [];
  const add = (dayUtc) => {
    const start = dayUtc + (h * 60 + m - e.tz) * 60_000;
    const end = start + e.minutes * 60_000;
    if (end > from && start < to) out.push({ start, end });
  };
  if (e.date) add(Date.parse(e.date));
  else {
    for (let d = Math.floor(from / DAY) * DAY - 2 * DAY; d < to + 2 * DAY; d += DAY) {
      if (e.days.includes(new Date(d).getUTCDay() || 7)) add(d);
    }
  }
  return out;
}

// The free server has room for one big class at a time, so the teacher is warned about overlaps.
export function overlaps(a, b, now = Date.now()) {
  const from = a.date ? Date.parse(a.date) - DAY : now;
  const to = from + (a.date ? 3 : 15) * DAY;
  const theirs = occurrences(b, from, to);
  return occurrences(a, from, to).some((x) => theirs.some((y) => x.start < y.end && y.start < x.end));
}
