import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../src/app.js';
import { LiveState, LOCK_HOURS } from '../src/live.js';

async function withClass(fn) {
  const calls = [];
  const rooms = Object.fromEntries(['removeParticipant', 'deleteRoom', 'updateParticipant']
    .map((k) => [k, async (...a) => { calls.push([k, ...a]); }]));
  const app = createApp({ apiKey: 'devkey', apiSecret: 'secretsecretsecretsecretsecret12', livekitUrl: 'wss://x', rooms });
  const srv = app.listen(0);
  const base = `http://127.0.0.1:${srv.address().port}`;
  const call = async (method, path, body, headers = {}) => {
    const r = await fetch(base + path, { method, headers: { 'Content-Type': 'application/json', ...headers }, body: body && JSON.stringify(body) });
    return { status: r.status, body: await r.json() };
  };
  try {
    const c = (await call('POST', '/classes', { title: 'Physics' })).body;
    const teacher = { 'X-Teacher-Key': c.teacherKey };
    const students = (await call('POST', `/classes/${c.code}/students`, { names: ['Ali', 'Sara'] }, teacher)).body.students;
    const as = (s) => ({ 'X-Student-Id': s.id, 'X-Password': s.password });
    const join = (s) => call('POST', '/join', { code: c.code, studentId: s.id, password: s.password });
    await fn({ call, calls, c, p: `/classes/${c.code}`, teacher, students, as, join });
  } finally { srv.close(); }
}
const claims = (jwt) => JSON.parse(Buffer.from(jwt.split('.')[1], 'base64url'));

test('waiting room: student waits, is admitted, then joins; removing sends them back to waiting', () => withClass(async ({ call, p, teacher, students: [ali, sara], as, join }) => {
  assert.equal((await join(ali)).status, 200);
  assert.equal((await call('POST', `${p}/live`, { waitingRoom: true }, as(ali))).status, 403);
  await call('POST', `${p}/live`, { waitingRoom: true }, teacher);

  const w = await join(ali);
  assert.equal(w.status, 403);
  assert.equal(w.body.waiting, true);
  assert.equal(w.body.token, undefined);
  assert.equal((await join(ali)).body.ticket, w.body.ticket);
  const w2 = await join(sara);
  const state = async (t) => (await call('GET', `/waiting/${t}`)).body.state;
  assert.equal(await state(w.body.ticket), 'waiting');
  assert.deepEqual((await call('GET', `${p}/live`, null, teacher)).body.waiting.map((x) => x.name), ['Ali', 'Sara']);
  // Waiting is not attending.
  assert.equal((await call('GET', `${p}/attendance`, null, teacher)).body.students[1].present, false);

  await call('POST', `${p}/admit`, { ids: [ali.id] }, teacher);
  assert.equal(await state(w.body.ticket), 'admitted');
  assert.equal((await join(ali)).status, 200);
  await call('POST', `${p}/remove/${sara.id}`, {}, teacher);
  assert.equal(await state(w2.body.ticket), 'denied');
  await call('POST', `${p}/remove/${ali.id}`, {}, teacher);
  assert.equal((await join(ali)).body.waiting, true);
  // The teacher never waits, and switching it off lets everyone in.
  await call('POST', `${p}/live`, { waitingRoom: false }, teacher);
  assert.equal((await join(sara)).status, 200);
}));

test('lock keeps students out, not co-teachers, and expires by itself', () => withClass(async ({ call, p, teacher, students: [ali, sara], join }) => {
  await call('POST', `${p}/students/${sara.id}/coteacher`, { on: true }, teacher);
  await call('POST', `${p}/live`, { locked: true }, teacher);
  assert.equal((await join(ali)).body.locked, true);
  assert.equal((await join(sara)).status, 200);
  await call('POST', `${p}/live`, { locked: false }, teacher);
  assert.equal((await join(ali)).status, 200);
  const l = new LiveState();
  l.setLocked('1', true, 0);
  assert.equal(l.isLocked('1', 1000), true);
  assert.equal(l.isLocked('1', LOCK_HOURS * 3600e3 + 1), false);
}));

test('co-teacher can run the class but not promote, end it or remove another co-teacher', () => withClass(async ({ call, calls, p, teacher, students: [ali, sara], as, join }) => {
  assert.equal((await call('GET', `${p}/live`, null, as(sara))).status, 403);
  assert.equal((await call('POST', `${p}/students/${sara.id}/coteacher`, { on: true }, as(sara))).status, 403);
  await call('POST', `${p}/students/${sara.id}/coteacher`, { on: true }, teacher);
  assert.deepEqual(calls.at(-1).slice(0, 3), ['updateParticipant', p.split('/')[2], `s-${sara.id}`]);
  const j = (await join(sara)).body;
  assert.equal(j.role, 'coteacher');
  assert.equal(claims(j.token).video.roomAdmin, false);
  assert.equal((await call('GET', `${p}/live`, null, as(sara))).status, 200);
  assert.equal((await call('POST', `${p}/remove/${ali.id}`, {}, as(sara))).status, 200);
  assert.equal((await call('POST', `${p}/remove/${sara.id}`, {}, as(sara))).status, 403);
  assert.equal((await call('POST', `${p}/end`, {}, as(sara))).status, 403);
  await call('POST', `${p}/students/${sara.id}/coteacher`, { on: false }, teacher);
  assert.equal((await call('GET', `${p}/live`, null, as(sara))).status, 403);
}));

test('breakout rooms: students only enter their own room; ending closes them', () => withClass(async ({ call, calls, c, p, teacher, students: [ali, sara], as }) => {
  assert.equal((await call('POST', `${p}/breakout`, { rooms: 0 }, teacher)).status, 400);
  assert.equal((await call('POST', `${p}/breakout/1/join`, {}, as(ali))).status, 404);
  const r = await call('POST', `${p}/breakout`, { rooms: 2, assign: { [ali.id]: 1, [sara.id]: 2, 9999: 1 } }, teacher);
  assert.deepEqual(r.body.breakout, { rooms: 2, assign: { [ali.id]: 1, [sara.id]: 2 } });
  const j = await call('POST', `${p}/breakout/1/join`, {}, as(ali));
  assert.equal(claims(j.body.token).video.room, `${c.code}-b1`);
  assert.equal((await call('POST', `${p}/breakout/2/join`, {}, as(ali))).status, 403);
  const t = await call('POST', `${p}/breakout/2/join`, {}, { ...teacher, 'X-Name': encodeURIComponent('Sir Asad') });
  assert.equal(t.body.name, 'Sir Asad');
  assert.equal((await call('POST', `${p}/end`, {}, teacher)).status, 200);
  assert.deepEqual(calls.filter((x) => x[0] === 'deleteRoom').map((x) => x[1]), [`${c.code}-b1`, `${c.code}-b2`, c.code]);
  assert.equal((await call('POST', `${p}/breakout/1/join`, {}, as(ali))).status, 404);
}));

test('a waiting phone that slept leaves the list and comes back when it wakes', () => {
  const l = new LiveState();
  const ticket = l.wait('1', { id: '1001', name: 'Ali' }, 0);
  assert.equal(l.waitingList('1', 60_000).length, 0);
  assert.equal(l.check(ticket, 61_000), 'waiting');
  assert.equal(l.waitingList('1', 62_000).length, 1);
  l.waitingList('1', 200_000);
  l.admitAll('1');
  assert.equal(l.check(ticket, 201_000), 'admitted');
});
