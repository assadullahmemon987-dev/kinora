// What is happening in each class right now: waiting room, lock and breakout rooms.
// Kept in memory only; a server restart simply clears it.
import { randomBytes } from 'node:crypto';

export const LOCK_HOURS = 3;
export const MAX_BREAKOUTS = 20;
const TICKET_MS = 4 * 3600e3;
const STALE_MS = 20_000; // a waiting student who stopped asking has gone away

export class LiveState {
  constructor() {
    this.byCode = new Map();
    this.tickets = new Map(); // ticket -> { code, id, name, at, denied }
  }

  get(code) {
    let l = this.byCode.get(code);
    if (!l) this.byCode.set(code, l = { waiting: new Map(), admitted: new Set(), lockedUntil: 0, breakout: null });
    return l;
  }

  // The lock switches itself off so a forgotten lock can't block tomorrow's class.
  isLocked(code, now = Date.now()) {
    return this.get(code).lockedUntil > now;
  }

  setLocked(code, on, now = Date.now()) {
    this.get(code).lockedUntil = on ? now + LOCK_HOURS * 3600e3 : 0;
  }

  // Puts a student in the waiting room and returns the ticket they check with.
  // The ticket avoids checking the (slow) password hash on every check.
  wait(code, student, now = Date.now()) {
    for (const [k, t] of this.tickets) if (now - t.at > TICKET_MS) this.tickets.delete(k);
    const l = this.get(code);
    const old = l.waiting.get(student.id);
    if (old) {
      old.seen = now;
      return old.ticket;
    }
    const ticket = randomBytes(16).toString('hex');
    l.waiting.set(student.id, { id: student.id, name: student.name, ticket, seen: now });
    this.tickets.set(ticket, { code, id: student.id, name: student.name, at: now, denied: false });
    return ticket;
  }

  // 'waiting', 'admitted' or 'denied'.
  check(ticket, now = Date.now()) {
    const t = this.tickets.get(ticket);
    if (!t) return 'denied';
    const l = this.get(t.code);
    if (l.admitted.has(t.id) || t.denied) {
      this.tickets.delete(ticket);
      return t.denied ? 'denied' : 'admitted';
    }
    // A phone that was asleep for a while goes back on the list.
    const w = l.waiting.get(t.id) ?? { id: t.id, name: t.name, ticket };
    w.seen = now;
    l.waiting.set(t.id, w);
    return 'waiting';
  }

  waitingList(code, now = Date.now()) {
    const l = this.get(code);
    for (const w of l.waiting.values()) if (now - w.seen > STALE_MS) l.waiting.delete(w.id);
    return [...l.waiting.values()].map(({ id, name }) => ({ id, name }));
  }

  admit(code, ids) {
    const l = this.get(code);
    for (const id of ids) if (l.waiting.delete(id)) l.admitted.add(id);
  }

  deny(code, id) {
    const l = this.get(code);
    const t = this.tickets.get(l.waiting.get(id)?.ticket);
    if (t) t.denied = true;
    l.waiting.delete(id);
  }

  // Also reaches students whose phone is asleep right now.
  admitAll(code) {
    const asleep = [...this.tickets.values()].filter((t) => t.code === code && !t.denied).map((t) => t.id);
    const l = this.get(code);
    for (const id of asleep) l.admitted.add(id);
    this.admit(code, [...l.waiting.keys()]);
  }

  // The class is over: the next one starts fresh.
  clear(code) {
    for (const [k, t] of this.tickets) if (t.code === code) this.tickets.delete(k);
    this.byCode.delete(code);
  }
}

export const breakoutRoom = (code, n) => `${code}-b${n}`;
