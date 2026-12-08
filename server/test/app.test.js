import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../src/app.js';

async function withServer(fn) {
  const app = createApp({ apiKey: 'devkey', apiSecret: 'secretsecretsecretsecretsecret12', livekitUrl: 'wss://example' });
  const srv = app.listen(0);
  const base = `http://127.0.0.1:${srv.address().port}`;
  try { await fn(base); } finally { srv.close(); }
}
const post = (base, path, body) => fetch(base + path, {
  method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
}).then(async r => ({ status: r.status, body: await r.json() }));
const role = (jwt) => JSON.parse(JSON.parse(Buffer.from(jwt.split('.')[1], 'base64url')).metadata).role;

test('teacher creates class, teacher and student join with correct roles', () => withServer(async (base) => {
  const c = await post(base, '/classes', { title: 'Maths' });
  assert.equal(c.status, 201);
  assert.match(c.body.code, /^\d{9}$/);
  const t = await post(base, '/join', { code: c.body.code, name: 'Ms A', teacherKey: c.body.teacherKey });
  assert.equal(t.body.role, 'teacher');
  assert.equal(role(t.body.token), 'teacher');
  // Without an account, the code alone is not enough.
  assert.equal((await post(base, '/join', { code: c.body.code, name: 'Ali', teacherKey: 'wrong' })).status, 401);
}));

test('student accounts: only listed students join; block, reset, attendance', () => withServer(async (base) => {
  const c = (await post(base, '/classes', { title: 'Maths' })).body;
  const t = { 'Content-Type': 'application/json', 'X-Teacher-Key': c.teacherKey };
  const call = (method, path, body, headers = t) => fetch(base + path, { method, headers, body: body && JSON.stringify(body) })
    .then(async (r) => ({ status: r.status, body: r.status === 204 ? null : await r.json() }));

  assert.equal((await call('POST', `/classes/${c.code}/students`, { names: ['x'] }, { 'Content-Type': 'application/json' })).status, 403);
  const added = (await call('POST', `/classes/${c.code}/students`, { names: ['Ali Khan', 'Sara'] })).body.students;
  assert.equal(added.length, 2);
  assert.match(added[0].password, /^\d{6}$/);
  const [ali, sara] = added;

  const ok = await post(base, '/join', { code: c.code, studentId: ali.id, password: ali.password });
  assert.equal(ok.status, 200);
  assert.equal(ok.body.role, 'student');
  assert.equal(ok.body.name, 'Ali Khan');
  assert.equal(ok.body.identity, `s-${ali.id}`); // same identity on every device
  assert.equal((await post(base, '/join', { code: c.code, studentId: ali.id, password: '000000' })).status, 401);

  await call('POST', `/classes/${c.code}/students/${sara.id}/block`, { blocked: true });
  const blocked = await post(base, '/join', { code: c.code, studentId: sara.id, password: sara.password });
  assert.equal(blocked.status, 401);
  assert.match(blocked.body.error, /blocked/);

  const reset = (await call('POST', `/classes/${c.code}/students/${ali.id}/reset`)).body;
  assert.equal((await post(base, '/join', { code: c.code, studentId: ali.id, password: ali.password })).status, reset.password === ali.password ? 200 : 401);
  assert.equal((await post(base, '/join', { code: c.code, studentId: ali.id, password: reset.password })).status, 200);

  const att = (await call('GET', `/classes/${c.code}/attendance`)).body;
  assert.deepEqual(att.students.map((s) => [s.name, s.present]), [['Ali Khan', true], ['Sara', false]]);

  // Library needs a login too
  assert.equal((await fetch(`${base}/classes/${c.code}/library`)).status, 401);
  assert.equal((await fetch(`${base}/classes/${c.code}/library`, { headers: { 'X-Student-Id': ali.id, 'X-Password': reset.password } })).status, 200);
}));

test('rejects unknown code', () => withServer(async (base) => {
  assert.equal((await post(base, '/join', { code: '123', name: 'x' })).status, 404);
}));

test('a listed student can share a file in class; strangers cannot', () => withServer(async (base) => {
  const c = (await post(base, '/classes', {})).body;
  const st = (await fetch(`${base}/classes/${c.code}/students`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Teacher-Key': c.teacherKey }, body: JSON.stringify({ names: ['Ali'] }) }).then((r) => r.json())).students[0];
  const up = (h) => fetch(`${base}/classes/${c.code}/files`, { method: 'POST', headers: { 'X-File-Name': 'hw.pdf', 'Content-Type': 'application/octet-stream', ...h }, body: '%PDF' });
  assert.equal((await up({ 'X-Student-Id': st.id, 'X-Password': st.password })).status, 201);
  assert.equal((await up({ 'X-Student-Id': st.id, 'X-Password': 'nope' })).status, 403);
}));

test('teacher uploads a file, students download it, others cannot upload', () => withServer(async (base) => {
  const c = (await post(base, '/classes', {})).body;
  const up = (key, name, body) => fetch(`${base}/classes/${c.code}/files`, {
    method: 'POST', headers: { 'X-Teacher-Key': key, 'X-File-Name': name, 'Content-Type': 'application/octet-stream' }, body,
  });
  assert.equal((await up('nope', 'a.pdf', 'x')).status, 403);
  assert.equal((await up(c.teacherKey, 'virus.exe', 'x')).status, 400);
  const r = await up(c.teacherKey, 'Lesson 1.pdf', '%PDF-hello');
  assert.equal(r.status, 201);
  const f = await r.json();
  const d = await fetch(base + f.url);
  assert.equal(d.headers.get('content-type'), 'application/pdf');
  assert.equal(await d.text(), '%PDF-hello');
}));

test('library: teacher adds link and voice note, students list them, files survive cleanup', async () => {
  const { FileStore } = await import('../src/files.js');
  const files = new FileStore((await import('node:fs')).mkdtempSync('/tmp/kin-'));
  const app = createApp({ apiKey: 'devkey', apiSecret: 'secretsecretsecretsecretsecret12', livekitUrl: 'wss://x', files });
  const srv = app.listen(0);
  const base = `http://127.0.0.1:${srv.address().port}`;
  try {
    const c = (await post(base, '/classes', {})).body;
    const h = { 'X-Teacher-Key': c.teacherKey, 'Content-Type': 'application/json' };
    let r = await fetch(`${base}/classes/${c.code}/library/links`, { method: 'POST', headers: h, body: JSON.stringify({ title: 'Week 1 slides', url: 'https://drive.google.com/x' }) });
    assert.equal(r.status, 201);
    r = await fetch(`${base}/classes/${c.code}/library/files`, { method: 'POST', headers: { ...h, 'Content-Type': 'application/octet-stream', 'X-File-Name': 'voice.m4a', 'X-Title': 'Homework%20help' }, body: 'audio' });
    const voice = await r.json();
    assert.equal(voice.kind, 'audio');
    assert.equal(voice.title, 'Homework help');
    assert.equal((await fetch(`${base}/classes/${c.code}/library/links`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{"url":"https://a"}' })).status, 403);
    const lib = await (await fetch(`${base}/classes/${c.code}/library`, { headers: h })).json();
    assert.equal(lib.items.length, 2);
    assert.equal(await files.cleanup(Date.now() + 30 * 864e5), 0);
    assert.equal((await fetch(base + voice.url)).status, 200);
    assert.equal((await fetch(`${base}/classes/${c.code}/library/${voice.id}`, { method: 'DELETE', headers: h })).status, 204);
    assert.equal((await fetch(base + voice.url)).status, 404);
  } finally { srv.close(); }
});
