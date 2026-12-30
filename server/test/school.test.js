// Timetable, homework, attendance time, teacher accounts, backups and the password limit.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, writeFileSync, readdirSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { AccessToken } from 'livekit-server-sdk';
import { unzipSync, strFromU8 } from 'fflate';
import { createApp } from '../src/app.js';
import { ClassStore } from '../src/classes.js';
import { TeacherStore } from '../src/teachers.js';
import { FileStore } from '../src/files.js';
import { LoginLimiter, TRIES } from '../src/limiter.js';
import { backupJson, KEEP_BACKUPS } from '../src/safe-json.js';
import { attendanceForDay } from '../src/attendance.js';
import { occurrences, overlaps, parseEntry } from '../src/schedule.js';

const KEY = 'devkey', SECRET = 'secretsecretsecretsecretsecret12';
const tmp = () => mkdtempSync(path.join(os.tmpdir(), 'kinora-test-'));

async function withClass(fn, opts = {}) {
  const store = opts.store ?? new ClassStore(null);
  const app = createApp({ apiKey: KEY, apiSecret: SECRET, livekitUrl: 'wss://x', store, teachers: new TeacherStore(null), files: new FileStore(tmp(), 0), rooms: { removeParticipant: async () => {} }, ...opts });
  const srv = app.listen(0);
  const base = `http://127.0.0.1:${srv.address().port}`;
  const call = async (method, url, body, headers = {}) => {
    const raw = body instanceof Uint8Array;
    const r = await fetch(base + url, { method, headers: { 'Content-Type': raw ? 'application/octet-stream' : 'application/json', ...headers }, body: raw ? body : body && JSON.stringify(body) });
    const type = r.headers.get('content-type') ?? '';
    return { status: r.status, body: type.includes('json') ? await r.json() : Buffer.from(await r.arrayBuffer()) };
  };
  try {
    const c = (await call('POST', '/classes', { title: 'Physics' })).body;
    const teacher = { 'X-Teacher-Key': c.teacherKey };
    const students = (await call('POST', `/classes/${c.code}/students`, { names: ['Ali', 'Sara'] }, teacher)).body.students;
    const as = (s) => ({ 'X-Student-Id': s.id, 'X-Password': s.password });
    const webhook = async (e) => {
      const body = JSON.stringify(e);
      const at = new AccessToken(KEY, SECRET);
      at.sha256 = createHash('sha256').update(body).digest('base64');
      return call('POST', '/livekit/webhook', Buffer.from(body), { Authorization: await at.toJwt() });
    };
    await fn({ call, c, p: `/classes/${c.code}`, teacher, students, as, store, webhook });
  } finally { srv.close(); clearTimeout(store.timer); }
}

test('timetable: teacher adds and deletes, students read, overlap is reported', () => withClass(async ({ call, p, teacher, students: [ali], as }) => {
  const e = { days: [1, 3], time: '17:00', minutes: 120, tz: 300 };
  assert.equal((await call('POST', `${p}/schedule`, e, as(ali))).status, 403);
  assert.equal((await call('POST', `${p}/schedule`, { ...e, days: [] }, teacher)).status, 400);
  assert.equal((await call('POST', `${p}/schedule`, { ...e, time: '25:00' }, teacher)).status, 400);
  const a = await call('POST', `${p}/schedule`, e, teacher);
  assert.equal(a.status, 201);
  assert.equal(a.body.overlap, false);
  assert.equal((await call('POST', `${p}/schedule`, { ...e, days: [3], time: '18:30' }, teacher)).body.overlap, true);
  assert.equal((await call('POST', `${p}/schedule`, { ...e, days: [3], time: '19:00', minutes: 60 }, teacher)).body.overlap, true); // meets 18:30-20:30
  assert.equal((await call('GET', `${p}/schedule`, null, as(ali))).body.items.length, 3);
  assert.equal((await call('GET', `${p}/schedule`)).status, 403);
  assert.equal((await call('DELETE', `${p}/schedule/${a.body.items[0].id}`, null, teacher)).body.items.length, 2);
}));

test('timetable times follow the teacher\'s clock, also across midnight UTC', () => {
  const at = (iso) => Date.parse(iso);
  const mon = parseEntry({ days: [1], time: '02:00', minutes: 60, tz: 300 }).entry; // Monday 2:00 in Pakistan = Sunday 21:00 UTC
  assert.deepEqual(occurrences(mon, at('2027-01-03T00:00Z'), at('2027-01-09T00:00Z')).map((o) => new Date(o.start).toISOString()), ['2027-01-03T21:00:00.000Z']);
  const one = parseEntry({ date: '2027-01-04', time: '01:30', minutes: 60, tz: 300 }).entry;
  assert.equal(overlaps(one, mon, at('2026-12-30T00:00Z')), true);
  assert.equal(overlaps(parseEntry({ date: '2027-01-04', time: '01:00', minutes: 60, tz: 300 }).entry, mon), false);
});

test('homework: hand in, private between students, mark, change again, delete files', () => withClass(async ({ call, p, teacher, students: [ali, sara], as }) => {
  assert.equal((await call('POST', `${p}/homework`, { title: 'X' }, as(ali))).status, 403);
  assert.equal((await call('POST', `${p}/homework`, { title: ' ' }, teacher)).status, 400);
  const { id } = (await call('POST', `${p}/homework`, { title: 'Newton', text: 'Page 4', due: '2020-01-01T00:00:00Z', maxMark: 10 }, teacher)).body;
  const h = `${p}/homework/${id}`;
  const png = new Uint8Array([1, 2, 3]);
  await call('POST', `${h}/files`, png, { ...teacher, 'X-File-Name': 'question.pdf' });

  assert.equal((await call('POST', `${h}/submit`, { text: '' }, as(ali))).status, 400);
  const up = await call('POST', `${h}/files`, png, { ...as(ali), 'X-File-Name': 'page1.jpg' });
  assert.equal(up.status, 201);
  const file = up.body.items[0].mine.files[0];
  assert.equal((await call('POST', `${h}/files`, png, { ...as(ali), 'X-File-Name': 'virus.exe' })).status, 400);
  // Not handed in yet: the teacher does not see it as done.
  const work = async () => (await call('GET', `${p}/homework`, null, teacher)).body.items[0].work;
  assert.equal((await work())[0].at, null);
  await call('POST', `${h}/submit`, { text: 'F = ma' }, as(ali));
  assert.equal((await work())[0].late, true);
  assert.equal((await work())[0].files.length, 1);

  const saraView = await call('GET', `${p}/homework`, null, as(sara));
  assert.equal(saraView.body.items[0].mine, null);
  assert.ok(!JSON.stringify(saraView.body).includes('F = ma') && !JSON.stringify(saraView.body).includes('Ali'));

  assert.equal((await call('POST', `${h}/mark`, { studentId: ali.id, mark: 11 }, teacher)).status, 400);
  assert.equal((await call('POST', `${h}/mark`, { studentId: sara.id, mark: 5 }, teacher)).status, 400);
  assert.equal((await call('POST', `${h}/mark`, { studentId: 'constructor', mark: 5 }, teacher)).status, 400);
  assert.equal((await call('POST', `${h}/mark`, { studentId: ali.id, mark: 9 }, as(sara))).status, 403);
  await call('POST', `${h}/mark`, { studentId: ali.id, mark: 0, feedback: 'Good' }, teacher);
  const mine = async () => (await call('GET', `${p}/homework`, null, as(ali))).body.items[0].mine;
  assert.equal((await mine()).mark, 0);
  assert.equal((await call('POST', `${h}/submit`, { text: 'new' }, as(ali))).status, 409);
  assert.equal((await call('DELETE', `${h}/files/${file.id}`, null, as(ali))).status, 409);
  await call('POST', `${h}/mark`, { studentId: ali.id, again: true, feedback: 'Add units' }, teacher);
  assert.equal((await call('POST', `${h}/submit`, { text: 'F = ma, newtons' }, as(ali))).status, 200);
  assert.equal((await mine()).feedback, 'Add units');

  assert.equal((await call('GET', file.url)).status, 200);
  await call('DELETE', h, null, teacher);
  assert.equal((await call('GET', file.url)).status, 404);
}));

test('homework files over 10 MB are refused', () => withClass(async ({ call, p, teacher }) => {
  const { id } = (await call('POST', `${p}/homework`, { title: 'X' }, teacher)).body;
  const r = await call('POST', `${p}/homework/${id}/files`, new Uint8Array(10 * 1024 * 1024 + 1), { ...teacher, 'X-File-Name': 'a.pdf' });
  assert.equal(r.status, 413);
  assert.match(r.body.error, /10 MB/);
}));

test('attendance measures time from the video server, through reconnects', () => withClass(async ({ call, c, p, teacher, students: [ali], store, webhook }) => {
  assert.equal((await call('POST', '/livekit/webhook', Buffer.from('{}'), { Authorization: 'bad' })).status, 401);
  const e = (event, sid) => ({ event, room: { name: c.code }, participant: { identity: `s-${ali.id}`, sid } });
  await call('POST', '/join', { code: c.code, studentId: ali.id, password: ali.password });
  await webhook(e('participant_joined', 'PA_1'));
  await webhook(e('participant_joined', 'PA_1')); // repeated delivery
  await webhook(e('participant_joined', 'PA_2')); // reconnected before the old one left
  await webhook(e('participant_left', 'PA_1'));
  await webhook({ event: 'participant_joined', room: { name: `${c.code}-b1` }, participant: { identity: `s-${ali.id}`, sid: 'PA_9' } });
  const list = store.get(c.code).attendance;
  assert.deepEqual(list.map((a) => a.sid), ['PA_1', 'PA_2']);
  assert.ok(list[0].left && !list[1].left);
  await webhook({ event: 'room_finished', room: { name: c.code } });
  assert.ok(list[1].left);

  const t = (hm) => `2026-12-30T${hm}:00.000Z`;
  const cls = { students: [{ id: '1', name: 'A' }, { id: '2', name: 'B' }, { id: '3', name: 'C' }], attendance: [
    { studentId: '1', at: t('12:00'), sid: 'a', left: t('12:30') },
    { studentId: '1', at: t('12:20'), sid: 'b', left: t('13:00') }, // overlap counted once
    { studentId: '2', at: t('12:00') }, // from before time was measured
  ] };
  const [a, b, absent] = attendanceForDay(cls, '2026-12-30', 300, Date.parse(t('14:00')));
  assert.equal(a.minutes, 60);
  assert.equal(a.lastLeft, t('13:00'));
  assert.deepEqual([b.present, b.minutes], [true, null]);
  assert.equal(absent.present, false);

  const x = await call('GET', `${p}/attendance.xlsx?from=2026-01-01&to=2099-01-01&tz=300`, null, teacher);
  const zip = unzipSync(new Uint8Array(x.body));
  assert.match(strFromU8(zip['xl/worksheets/sheet1.xml']), /Ali/);
  assert.equal((await call('GET', `${p}/attendance.xlsx?from=2026-01-01&to=2099-01-01`)).status, 403);
}));

test('teacher account opens the classes on another device', () => withClass(async ({ call, c }) => {
  const me = { username: 'Asd.Teacher', password: 'long enough', name: 'Sir' };
  assert.equal((await call('POST', '/teachers/signup', { ...me, password: 'short' })).status, 400);
  const other = (await call('POST', '/classes', { title: 'Not mine' })).body;
  const up = await call('POST', '/teachers/signup', { ...me, classes: [{ code: c.code, teacherKey: c.teacherKey }, { code: other.code, teacherKey: 'guess' }] });
  assert.deepEqual(up.body.classes.map((x) => x.code), [c.code]);
  assert.equal((await call('POST', '/teachers/signup', { ...me, username: 'asd.teacher' })).status, 400);
  assert.equal((await call('POST', '/teachers/login', { ...me, password: 'wrong one' })).status, 401);

  const phone = (await call('POST', '/teachers/login', me)).body;
  assert.equal(phone.classes[0].teacherKey, c.teacherKey);
  const auth = { 'X-Teacher-Token': phone.token };
  const made = (await call('POST', '/classes', { title: 'New' }, auth)).body;
  assert.ok((await call('GET', '/teachers/me', null, { 'X-Teacher-Token': up.body.token })).body.classes.some((x) => x.code === made.code));
  // A new password signs the other devices out.
  assert.equal((await call('POST', '/teachers/password', { password: 'another long one' }, auth)).status, 200);
  assert.equal((await call('GET', '/teachers/me', null, { 'X-Teacher-Token': up.body.token })).status, 401);
  assert.equal((await call('GET', '/teachers/me', null, auth)).status, 200);
  assert.equal((await call('POST', '/teachers/login', me)).status, 401);
}));

test('a class can be restored from its backup on a new server, but not taken over', () => withClass(async ({ call, c, p, teacher, students: [ali], as }) => {
  await call('POST', `${p}/schedule`, { days: [1], time: '09:00', minutes: 60, tz: 300 }, teacher);
  await call('POST', `${p}/homework`, { title: 'Newton' }, teacher);
  await call('POST', `${p}/library/links`, { title: 'Notes', url: 'https://example.com/a' }, teacher);
  assert.equal((await call('GET', `${p}/backup`, null, as(ali))).status, 403);
  const backup = (await call('GET', `${p}/backup`, null, teacher)).body;
  const signUp = (call2) => call2('POST', '/teachers/signup', { username: 'sir', password: 'long enough' }).then((r) => ({ 'X-Teacher-Token': r.body.token }));
  const auth = await signUp(call);
  assert.equal((await call('POST', '/classes/restore', backup)).status, 401);
  assert.equal((await call('POST', '/classes/restore', { kinoraBackup: 1, class: { code: c.code } }, auth)).status, 400);
  const stolen = structuredClone(backup);
  stolen.class.teacherKey = 'a'.repeat(32);
  assert.equal((await call('POST', '/classes/restore', stolen, auth)).status, 409);

  await withClass(async ({ call: call2 }) => {
    const auth2 = await signUp(call2);
    assert.equal((await call2('POST', '/classes/restore', backup, auth2)).status, 200);
    assert.equal((await call2('POST', '/join', { code: c.code, studentId: ali.id, password: ali.password })).status, 200);
    for (const what of ['schedule', 'homework', 'library']) assert.equal((await call2('GET', `${p}/${what}`, null, as(ali))).body.items.length, 1, what);
    assert.equal((await call2('GET', '/teachers/me', null, auth2)).body.classes[0].code, c.code);
  });
}));

test('wrong passwords are limited; the teacher can reset; others are not locked out', () => withClass(async ({ call, c, p, teacher, students: [ali, sara] }) => {
  const join = (s, password) => call('POST', '/join', { code: c.code, studentId: s.id, password });
  for (let i = 0; i < TRIES; i++) assert.equal((await join(ali, '000000')).status, 401);
  const r = await join(ali, ali.password);
  assert.equal(r.status, 429);
  assert.match(r.body.error, /Try again in \d+ minutes/);
  assert.equal((await call('GET', `${p}/library`, null, { 'X-Student-Id': ali.id, 'X-Password': '1' })).status, 429);
  assert.equal((await join(sara, sara.password)).status, 200);
  const fresh = (await call('POST', `${p}/students/${ali.id}/reset`, {}, teacher)).body;
  assert.equal((await join(ali, fresh.password)).status, 200);

  const l = new LoginLimiter();
  for (let i = 0; i < TRIES; i++) l.failed('1.1.1.1', 'x', 0);
  assert.equal(l.wait('1.1.1.1', 'x', 0), 15);
  assert.equal(l.wait('2.2.2.2', 'x', 0), 0); // the real student at home
  assert.equal(l.wait('1.1.1.1', 'x', 16 * 60_000), 0);
}));

test('a damaged class file is set aside and the backup is used', () => {
  const file = path.join(tmp(), 'classes.json');
  const a = new ClassStore(file);
  const cls = a.create('Physics');
  for (let d = 1; d <= KEEP_BACKUPS + 3; d++) backupJson(file, new Date(Date.UTC(2026, 11, d)));
  assert.equal(backupJson(file, new Date(Date.UTC(2026, 11, KEEP_BACKUPS + 3))), false);
  assert.equal(readdirSync(path.join(path.dirname(file), 'backups')).length, KEEP_BACKUPS);

  const text = readFileSync(file, 'utf8');
  writeFileSync(file, text.slice(0, text.length / 2));
  const b = new ClassStore(file);
  assert.equal(b.get(cls.code).title, 'Physics');
  b.create('Another');
  assert.equal(JSON.parse(readFileSync(file, 'utf8')).length, 2);
  assert.ok(readdirSync(path.dirname(file)).some((n) => n.includes('damaged')));
});
