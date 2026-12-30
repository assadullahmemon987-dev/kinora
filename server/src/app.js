import express from 'express';
import { AccessToken, RoomServiceClient, WebhookReceiver } from 'livekit-server-sdk';
import { ClassStore } from './classes.js';
import { FileStore, MAX_FILE_BYTES } from './files.js';
import { addStudent, resetPassword, findStudent, checkLogin, publicStudent } from './students.js';
import { logPass, logJoined, logLeft, logEnded, attendanceForDay, attendanceSheets } from './attendance.js';
import { makeXlsx } from './xlsx.js';
import { TeacherStore, cleanUsername } from './teachers.js';
import { LoginLimiter } from './limiter.js';
import { parseEntry, overlaps } from './schedule.js';
import { parseHomework, newHomework, newWork, homeworkFor, homeworkForStaff, allFiles, MAX_FILES, MAX_HOMEWORK_FILE } from './homework.js';
import { LiveState, MAX_BREAKOUTS, breakoutRoom } from './live.js';

export const MAX_STUDENTS = 100;

export function createApp({ apiKey, apiSecret, livekitUrl, store = new ClassStore(), files = new FileStore(), live = new LiveState(), teachers = new TeacherStore(), limiter = new LoginLimiter(), rooms = new RoomServiceClient(livekitUrl.replace(/^ws/, 'http'), apiKey, apiSecret) }) {
  const app = express();
  app.set('trust proxy', 'loopback'); // Caddy on this server tells us the visitor's address.
  const webhooks = new WebhookReceiver(apiKey, apiSecret);
  // Removes a student from a live class (e.g. when blocked). Ignores "not in room".
  const kick = async (code, studentId) => {
    const l = live.get(code);
    l.admitted.delete(studentId);
    live.deny(code, studentId);
    const names = [code];
    for (let n = 1; n <= (l.breakout?.rooms ?? 0); n++) names.push(breakoutRoom(code, n));
    await Promise.all(names.map((r) => rooms.removeParticipant(r, `s-${studentId}`).catch(() => {})));
  };
  const closeBreakouts = async (code) => {
    const b = live.get(code).breakout;
    live.get(code).breakout = null;
    for (let n = 1; n <= (b?.rooms ?? 0); n++) await rooms.deleteRoom(breakoutRoom(code, n)).catch(() => {});
  };
  const roleOf = (s) => (s.coTeacher ? 'coteacher' : 'student');
  const makeToken = ({ identity, name, role, room }) => {
    const at = new AccessToken(apiKey, apiSecret, { identity, name, ttl: '4h', metadata: JSON.stringify({ role }) });
    at.addGrant({ room, roomJoin: true, canSubscribe: true, canPublishData: true, canPublish: true, roomAdmin: role === 'teacher' });
    return at.toJwt();
  };
  app.use((req, res, next) => {
    res.set('Access-Control-Allow-Origin', '*');
    res.set('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
    res.set('Access-Control-Allow-Headers', 'Content-Type, X-Name, X-Teacher-Key, X-File-Name, X-Title, X-Student-Id, X-Password, X-Teacher-Token');
    if (req.method === 'OPTIONS') return res.sendStatus(204);
    next();
  });
  // A class backup is much larger than any other request.
  const smallJson = express.json({ limit: '64kb' });
  const backupBody = express.json({ limit: '15mb' });
  app.use((req, res, next) => (req.path === '/classes/restore' ? backupBody : smallJson)(req, res, next));

  // Checks a student's password, with a limit on wrong tries. Returns { student } or { error, status }.
  const login = (req, cls, id, password) => {
    const account = `${cls.code}/${String(id ?? '').trim().slice(0, 20)}`;
    const minutes = limiter.wait(req.ip, account);
    if (minutes) return { error: `Too many wrong passwords. Try again in ${minutes} minutes, or ask your teacher.`, status: 429 };
    const r = checkLogin(cls, id, password);
    if (r.student) limiter.passed(req.ip, account);
    else if (!r.blocked) limiter.failed(req.ip, account);
    return r.error ? { error: r.error, status: 401 } : r;
  };
  const headerLogin = (req, cls) => login(req, cls, req.get('X-Student-Id'), req.get('X-Password'));

  // The video server reports who joined and left. Only reachable from this machine.
  app.post('/livekit/webhook', express.text({ type: () => true }), async (req, res) => {
    let e;
    try { e = await webhooks.receive(req.body, req.get('Authorization')); } catch { return res.sendStatus(401); }
    res.sendStatus(200);
    const cls = store.get(e.room?.name);
    if (!cls || cls.code !== e.room.name) return; // breakout rooms: students stay in the main class meanwhile
    const p = e.participant;
    const student = p?.identity?.startsWith('s-') ? findStudent(cls, p.identity.slice(2)) : null;
    if (e.event === 'participant_joined' && student) logJoined(cls, student, p.sid);
    else if (e.event === 'participant_left' && p) logLeft(cls, p.sid);
    else if (e.event === 'room_finished') logEnded(cls);
    else return;
    store.persistSoon();
  });

  // ----- Teacher accounts: open your classes on any device -----

  const account = (t, token) => ({
    token, username: t.username, name: t.name,
    classes: t.classes.map((c) => store.get(c)).filter(Boolean).map((c) => ({ code: c.code, title: c.title, teacherKey: c.teacherKey })),
  });
  // Adds the classes this device holds the keys of to the account.
  const linkClasses = (t, list) => {
    for (const c of (Array.isArray(list) ? list : []).slice(0, 200)) {
      const cls = store.get(c?.code);
      if (cls && c.teacherKey === cls.teacherKey) teachers.addClass(t, cls.code);
    }
  };
  const signedIn = (req, res) => {
    const t = teachers.byToken(req.get('X-Teacher-Token'));
    if (!t) res.status(401).json({ error: 'Please log in to your teacher account again.' });
    return t;
  };

  // Body: { username, password, name, classes: [{ code, teacherKey }] }
  app.post('/teachers/signup', (req, res) => {
    const r = teachers.signUp(req.body ?? {});
    if (r.error) return res.status(400).json({ error: r.error });
    linkClasses(r.teacher, req.body.classes);
    res.status(201).json(account(r.teacher, r.token));
  });

  app.post('/teachers/login', (req, res) => {
    const who = `teacher/${cleanUsername(req.body?.username).slice(0, 60)}`;
    const minutes = limiter.wait(req.ip, who);
    if (minutes) return res.status(429).json({ error: `Too many wrong passwords. Try again in ${minutes} minutes.` });
    const r = teachers.logIn(req.body ?? {});
    if (r.error) {
      limiter.failed(req.ip, who);
      return res.status(401).json({ error: r.error });
    }
    limiter.passed(req.ip, who);
    linkClasses(r.teacher, req.body.classes);
    res.json(account(r.teacher, r.token));
  });

  app.get('/teachers/me', (req, res) => {
    const t = signedIn(req, res);
    if (t) res.json(account(t));
  });

  app.post('/teachers/password', (req, res) => {
    const t = signedIn(req, res);
    if (!t) return;
    const r = teachers.changePassword(t, req.body?.password, req.get('X-Teacher-Token'));
    r.error ? res.status(400).json(r) : res.json({ ok: true });
  });

  app.post('/teachers/logout', (req, res) => {
    teachers.logOut(req.get('X-Teacher-Token'));
    res.json({ ok: true });
  });

  app.get('/health', (req, res) => res.json({ ok: true }));

  // Teacher creates a class and receives the code plus a private teacher key.
  app.post('/classes', (req, res) => {
    const cls = store.create(req.body?.title);
    const t = teachers.byToken(req.get('X-Teacher-Token'));
    if (t) teachers.addClass(t, cls.code);
    res.status(201).json({ code: cls.code, title: cls.title, teacherKey: cls.teacherKey });
  });

  // Everything about one class except the uploaded files, for the teacher to keep safe.
  app.get('/classes/:code/backup', (req, res) => {
    const cls = teacherClass(req, res);
    if (cls) res.json({ kinoraBackup: 1, savedAt: new Date().toISOString(), class: cls });
  });

  // Puts a class back from its backup, for example on a new server.
  app.post('/classes/restore', (req, res) => {
    const t = signedIn(req, res);
    if (!t) return;
    const cls = readBackup(req.body);
    if (!cls) return res.status(400).json({ error: 'This is not a Kinora backup file.' });
    if (!store.restore(cls)) return res.status(409).json({ error: 'This class code belongs to another teacher.' });
    teachers.addClass(t, cls.code);
    res.json({ code: cls.code, title: cls.title, teacherKey: cls.teacherKey });
  });

  // Join a class. Teacher: code + teacherKey. Student: code + student ID + password.
  // Each student always gets the same identity, so a second device signing in
  // with the same account replaces the first (no sharing one login).
  app.post('/join', async (req, res) => {
    const { code, name, teacherKey, studentId, password } = req.body ?? {};
    const cls = code && store.get(code);
    if (!cls) return res.status(404).json({ error: 'No class found with that code.' });

    const isTeacher = Boolean(teacherKey) && teacherKey === cls.teacherKey;
    let identity, displayName, role;
    if (isTeacher) {
      displayName = String(name ?? '').trim().slice(0, 40) || 'Teacher';
      identity = 'teacher';
      role = 'teacher';
    } else {
      const r = login(req, cls, studentId, password);
      if (r.error) return res.status(r.status).json({ error: r.error });
      const l = live.get(cls.code);
      role = roleOf(r.student);
      if (role === 'student' && live.isLocked(cls.code)) {
        return res.status(403).json({ error: 'The teacher has locked this class. Ask them to unlock it.', locked: true });
      }
      if (role === 'student' && cls.waitingRoom && !l.admitted.has(r.student.id)) {
        // 403 with an error text, so app versions without a waiting screen show a clear message.
        return res.status(403).json({
          error: 'You are in the waiting room. The teacher will let you in soon.',
          waiting: true,
          title: cls.title,
          ticket: live.wait(cls.code, r.student),
        });
      }
      displayName = r.student.name;
      identity = `s-${r.student.id}`;
      logPass(cls, r.student);
      store.persistSoon();
    }
    res.json({
      token: await makeToken({ identity, name: displayName, role, room: cls.code }),
      url: livekitUrl,
      room: cls.code,
      title: cls.title,
      role,
      identity,
      name: displayName,
    });
  });

  // ----- Live class controls (teacher and co-teachers) -----

  // Returns { cls, identity, name, role } for the teacher or a listed student, or answers 403.
  const member = (req, res, { staff = false } = {}) => {
    const cls = store.get(req.params.code);
    if (cls && req.get('X-Teacher-Key') === cls.teacherKey) {
      return { cls, identity: 'teacher', name: decodeURIComponent(req.get('X-Name') || '').slice(0, 40) || 'Teacher', role: 'teacher' };
    }
    const r = cls && headerLogin(req, cls);
    if (r?.status === 429) {
      res.status(429).json({ error: r.error });
      return null;
    }
    if (r?.student && (!staff || r.student.coTeacher)) {
      return { cls, student: r.student, identity: `s-${r.student.id}`, name: r.student.name, role: roleOf(r.student) };
    }
    res.status(403).json({ error: staff ? 'Only the teacher or a co-teacher can do this.' : 'You are not in this class.' });
    return null;
  };
  const staff = (req, res) => member(req, res, { staff: true })?.cls;

  // A student in the waiting room asks every few seconds whether they were let in.
  app.get('/waiting/:ticket', (req, res) => res.json({ state: live.check(req.params.ticket) }));

  const liveInfo = (cls) => ({
    waitingRoom: Boolean(cls.waitingRoom),
    locked: live.isLocked(cls.code),
    waiting: live.waitingList(cls.code),
    breakout: live.get(cls.code).breakout,
  });

  app.get('/classes/:code/live', (req, res) => {
    const cls = staff(req, res);
    if (cls) res.json(liveInfo(cls));
  });

  // Body: { waitingRoom?: bool, locked?: bool }
  app.post('/classes/:code/live', (req, res) => {
    const cls = staff(req, res);
    if (!cls) return;
    const { waitingRoom, locked } = req.body ?? {};
    if (typeof waitingRoom === 'boolean') {
      cls.waitingRoom = waitingRoom;
      store.persist();
      if (!waitingRoom) live.admitAll(cls.code);
    }
    if (typeof locked === 'boolean') live.setLocked(cls.code, locked);
    res.json(liveInfo(cls));
  });

  // Body: { ids: [...] } or { all: true }
  app.post('/classes/:code/admit', (req, res) => {
    const cls = staff(req, res);
    if (!cls) return;
    if (req.body?.all === true) live.admitAll(cls.code);
    else live.admit(cls.code, (Array.isArray(req.body?.ids) ? req.body.ids : []).map(String));
    res.json(liveInfo(cls));
  });

  // Removes a student from the class or the waiting room. They can come back unless blocked or locked out.
  app.post('/classes/:code/remove/:id', async (req, res) => {
    const m = member(req, res, { staff: true });
    if (!m) return;
    const target = findStudent(m.cls, req.params.id);
    if (target?.coTeacher && m.role !== 'teacher') return res.status(403).json({ error: 'Only the teacher can remove a co-teacher.' });
    await kick(m.cls.code, req.params.id);
    res.json(liveInfo(m.cls));
  });

  // Ends the class for everyone.
  app.post('/classes/:code/end', async (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    await closeBreakouts(cls.code);
    live.clear(cls.code);
    await rooms.deleteRoom(cls.code).catch(() => {});
    res.json({ ok: true });
  });

  // Teacher makes a student a co-teacher (or a normal student again). Applies at once if they are in class.
  app.post('/classes/:code/students/:id/coteacher', async (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    const s = findStudent(cls, req.params.id);
    if (!s) return res.status(404).json({ error: 'Student not found.' });
    s.coTeacher = req.body?.on !== false;
    store.persist();
    await rooms.updateParticipant(cls.code, `s-${s.id}`, { metadata: JSON.stringify({ role: roleOf(s) }) }).catch(() => {});
    res.json(publicStudent(s));
  });

  // ----- Breakout rooms: small groups, each in its own video room -----

  // Body: { rooms: 3, assign: { "1001": 1, "1002": 2 } }. Send again to move students.
  app.post('/classes/:code/breakout', async (req, res) => {
    const cls = staff(req, res);
    if (!cls) return;
    const count = Number(req.body?.rooms);
    if (!Number.isInteger(count) || count < 1 || count > MAX_BREAKOUTS) {
      return res.status(400).json({ error: `Choose between 1 and ${MAX_BREAKOUTS} rooms.` });
    }
    const assign = {};
    for (const [id, n] of Object.entries(req.body?.assign ?? {})) {
      if (findStudent(cls, id) && Number.isInteger(n) && n >= 1 && n <= count) assign[id] = n;
    }
    live.get(cls.code).breakout = { rooms: count, assign };
    res.json(liveInfo(cls));
  });

  app.delete('/classes/:code/breakout', async (req, res) => {
    const cls = staff(req, res);
    if (!cls) return;
    await closeBreakouts(cls.code);
    res.json(liveInfo(cls));
  });

  // A pass for one breakout room. Students only get the room they were put in.
  app.post('/classes/:code/breakout/:n/join', async (req, res) => {
    const m = member(req, res);
    if (!m) return;
    const n = Number(req.params.n);
    const b = live.get(m.cls.code).breakout;
    if (!b || !Number.isInteger(n) || n < 1 || n > b.rooms) return res.status(404).json({ error: 'That breakout room is closed.' });
    if (m.role === 'student' && b.assign[m.student.id] !== n) return res.status(403).json({ error: 'You are not in that breakout room.' });
    res.json({
      token: await makeToken({ identity: m.identity, name: m.name, role: m.role, room: breakoutRoom(m.cls.code, n) }),
      url: livekitUrl,
      room: m.cls.code,
      title: `Breakout room ${n}`,
      role: m.role,
      identity: m.identity,
      name: m.name,
    });
  });

  // ----- Student accounts (teacher only) -----

  const teacherClass = (req, res) => {
    const cls = store.get(req.params.code);
    if (!cls || req.get('X-Teacher-Key') !== cls.teacherKey) {
      res.status(403).json({ error: 'Only the teacher can manage students.' });
      return null;
    }
    return cls;
  };

  app.get('/classes/:code/students', (req, res) => {
    const cls = teacherClass(req, res);
    if (cls) res.json({ students: (cls.students ?? []).map(publicStudent) });
  });

  // Body: { names: ["Ali Khan", "Sara"] }. Returns each new student's ID and password (shown once).
  app.post('/classes/:code/students', (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    const names = (Array.isArray(req.body?.names) ? req.body.names : []).map((n) => String(n).trim()).filter(Boolean);
    if (!names.length) return res.status(400).json({ error: 'Enter at least one student name.' });
    if ((cls.students?.length ?? 0) + names.length > 500) return res.status(400).json({ error: 'A class can have up to 500 students.' });
    const created = names.map((n) => addStudent(cls, n));
    store.persist();
    res.status(201).json({ students: created });
  });

  app.post('/classes/:code/students/:id/reset', async (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    const r = resetPassword(cls, req.params.id);
    if (!r) return res.status(404).json({ error: 'Student not found.' });
    limiter.reset(`${cls.code}/${r.id}`);
    store.persist();
    await kick(cls.code, r.id);
    res.json(r);
  });

  app.post('/classes/:code/students/:id/block', async (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    const s = findStudent(cls, req.params.id);
    if (!s) return res.status(404).json({ error: 'Student not found.' });
    s.blocked = req.body?.blocked !== false;
    store.persist();
    if (s.blocked) await kick(cls.code, s.id);
    res.json(publicStudent(s));
  });

  app.delete('/classes/:code/students/:id', async (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    cls.students = (cls.students ?? []).filter((s) => s.id !== req.params.id);
    store.persist();
    await kick(cls.code, req.params.id);
    res.sendStatus(204);
  });

  // ?day=2026-12-08&tz=300 (minutes ahead of UTC, e.g. Pakistan = 300)
  app.get('/classes/:code/attendance', (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    const tz = Number(req.query.tz) || 0;
    const day = /^\d{4}-\d{2}-\d{2}$/.test(req.query.day ?? '')
      ? req.query.day
      : new Date(Date.now() + tz * 60000).toISOString().slice(0, 10);
    res.json({ day, students: attendanceForDay(cls, day, tz) });
  });

  // ?from=2026-12-01&to=2026-12-31&tz=300. Answers with an Excel file.
  app.get('/classes/:code/attendance.xlsx', (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    const { from, to } = req.query;
    if (![from, to].every((d) => /^\d{4}-\d{2}-\d{2}$/.test(d ?? '')) || from > to) return res.status(400).json({ error: 'Choose the first and last day.' });
    res.set('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    res.send(makeXlsx(attendanceSheets(cls, from, to, Number(req.query.tz) || 0)));
  });

  // ----- Timetable -----

  app.get('/classes/:code/schedule', (req, res) => {
    const m = member(req, res);
    if (m) res.json({ title: m.cls.title, items: m.cls.schedule ?? [] });
  });

  // Body: { days: [1, 3], time: "17:00", minutes: 120, tz: 300, note } or { date: "2027-01-05", ... }
  app.post('/classes/:code/schedule', (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    const { entry, error } = parseEntry(req.body);
    if (error) return res.status(400).json({ error });
    if ((cls.schedule?.length ?? 0) >= 50) return res.status(400).json({ error: 'Delete old class times first.' });
    const clash = store.all().some((c) => (c.schedule ?? []).some((x) => overlaps(entry, x)));
    cls.schedule = [...(cls.schedule ?? []), entry];
    store.persist();
    res.status(201).json({ items: cls.schedule, overlap: clash });
  });

  app.delete('/classes/:code/schedule/:id', (req, res) => {
    const cls = teacherClass(req, res);
    if (!cls) return;
    cls.schedule = (cls.schedule ?? []).filter((x) => x.id !== req.params.id);
    store.persist();
    res.json({ items: cls.schedule });
  });

  // ----- Homework -----

  const homeworkView = (m) => {
    const list = (m.cls.homework ?? []);
    return {
      title: m.cls.title,
      staff: m.role !== 'student',
      items: list.map((h) => (m.role === 'student' ? homeworkFor(h, m.student.id) : homeworkForStaff(h, m.cls.students ?? []))),
    };
  };
  // Finds the homework, or answers 404.
  const theHomework = (m, req, res) => {
    const h = (m.cls.homework ?? []).find((x) => x.id === req.params.hid);
    if (!h) res.status(404).json({ error: 'That homework was deleted.' });
    return h;
  };

  app.get('/classes/:code/homework', (req, res) => {
    const m = member(req, res);
    if (m) res.json(homeworkView(m));
  });

  // Body: { title, text, due: ISO time or null, maxMark: number or null }
  app.post('/classes/:code/homework', (req, res) => {
    const m = member(req, res, { staff: true });
    if (!m) return;
    const { fields, error } = parseHomework(req.body);
    if (error) return res.status(400).json({ error });
    const h = newHomework(fields);
    m.cls.homework = [h, ...(m.cls.homework ?? [])];
    store.persist();
    res.status(201).json({ id: h.id });
  });

  app.delete('/classes/:code/homework/:hid', async (req, res) => {
    const m = member(req, res, { staff: true });
    const h = m && theHomework(m, req, res);
    if (!h) return;
    m.cls.homework = m.cls.homework.filter((x) => x !== h);
    store.persist();
    for (const f of allFiles(h)) await files.remove(f.id);
    res.json(homeworkView(m));
  });

  // Raw file in the body. Staff attach it to the homework; a student adds it to their own work.
  const canEditWork = (h, id, res) => {
    if (h.work[id]?.mark == null && !h.work[id]?.markedAt) return true;
    res.status(409).json({ error: 'The teacher has already marked this homework.' });
    return false;
  };
  app.post('/classes/:code/homework/:hid/files', (req, res, next) => {
    // Check who is asking before reading a large body.
    const m = member(req, res);
    const h = m && theHomework(m, req, res);
    if (!h || (m.role === 'student' && !canEditWork(h, m.student.id, res))) return;
    req.found = { m, h };
    next();
  }, express.raw({ type: () => true, limit: MAX_HOMEWORK_FILE }), async (req, res) => {
    const { m, h } = req.found;
    const list = () => (m.role === 'student' ? h.work[m.student.id] ??= newWork(m.student) : h).files;
    const full = () => list().length >= MAX_FILES;
    if (full()) return res.status(400).json({ error: `You can add up to ${MAX_FILES} files.` });
    let f;
    try {
      f = await files.save(m.cls.code, decodeURIComponent(req.get('X-File-Name') || 'file'), req.body, { permanent: true });
    } catch (e) {
      return res.status(400).json({ error: e.message });
    }
    // Things may have changed while the file was being saved.
    const gone = !m.cls.homework.includes(h) || full() || (m.role === 'student' && h.work[m.student.id].markedAt);
    if (gone) {
      await files.remove(f.id);
      return res.status(409).json({ error: 'The file could not be added. Open the homework again.' });
    }
    list().push(f);
    if (m.role === 'student' && h.work[m.student.id].at) h.work[m.student.id].at = new Date().toISOString();
    store.persist();
    res.status(201).json(homeworkView(m));
  });

  app.delete('/classes/:code/homework/:hid/files/:fid', async (req, res) => {
    const m = member(req, res);
    const h = m && theHomework(m, req, res);
    if (!h || (m.role === 'student' && !canEditWork(h, m.student.id, res))) return;
    const owner = m.role === 'student' ? h.work[m.student.id] : h;
    const f = owner?.files.find((x) => x.id === req.params.fid);
    if (f) {
      owner.files = owner.files.filter((x) => x !== f);
      store.persist();
      await files.remove(f.id);
    }
    res.json(homeworkView(m));
  });

  // A student hands in their work. Body: { text }. Can be sent again until it is marked.
  app.post('/classes/:code/homework/:hid/submit', (req, res) => {
    const m = member(req, res);
    const h = m && theHomework(m, req, res);
    if (!h) return;
    if (m.role !== 'student') return res.status(400).json({ error: 'Only students hand in homework.' });
    if (!canEditWork(h, m.student.id, res)) return;
    const text = String(req.body?.text ?? '').trim().slice(0, 8000);
    const w = h.work[m.student.id] ?? newWork(m.student);
    if (!text && !w.files.length) return res.status(400).json({ error: 'Write an answer or add a file first.' });
    h.work[m.student.id] = Object.assign(w, { name: m.student.name, text, at: new Date().toISOString() });
    store.persist();
    res.json(homeworkView(m));
  });

  // Body: { studentId, mark: number or null, feedback }. { again: true } lets the student change it.
  app.post('/classes/:code/homework/:hid/mark', (req, res) => {
    const m = member(req, res, { staff: true });
    const h = m && theHomework(m, req, res);
    if (!h) return;
    const { studentId, mark = null, feedback, again } = req.body ?? {};
    const w = Object.hasOwn(h.work, String(studentId)) ? h.work[studentId] : null;
    if (!w?.at) return res.status(400).json({ error: 'This student has not handed in the homework.' });
    if (again === true) Object.assign(w, { mark: null, markedAt: null });
    else {
      if (mark !== null && !(typeof mark === 'number' && mark >= 0 && mark <= (h.maxMark ?? 1000))) {
        return res.status(400).json({ error: `The mark must be between 0 and ${h.maxMark ?? 1000}.` });
      }
      Object.assign(w, { mark, markedAt: new Date().toISOString() });
    }
    w.feedback = String(feedback ?? '').trim().slice(0, 2000);
    store.persist();
    res.json(homeworkView(m));
  });

  // Teacher uploads a file (PPT, PDF, Word, image) for a class. Raw bytes in the body.
  app.post('/classes/:code/files', express.raw({ type: '*/*', limit: MAX_FILE_BYTES }), async (req, res) => {
    const cls = store.get(req.params.code);
    // The teacher, or a listed student the teacher allowed to share (allowed in the app).
    const ok = cls && (req.get('X-Teacher-Key') === cls.teacherKey
      || !headerLogin(req, cls).error);
    if (!ok) return res.status(403).json({ error: 'You are not allowed to share files in this class.' });
    try {
      const f = await files.save(cls.code, decodeURIComponent(req.get('X-File-Name') || 'file'), req.body);
      res.status(201).json(f);
    } catch (e) {
      res.status(400).json({ error: e.message });
    }
  });

  // ----- Class library: permanent materials students can open any time with the class code -----

  const isTeacher = (req, cls) => cls && req.get('X-Teacher-Key') === cls.teacherKey;
  const kindOf = (name) => {
    const ext = name.split('.').pop().toLowerCase();
    if (['m4a', 'mp3', 'aac', 'wav', 'ogg', 'webm'].includes(ext)) return 'audio';
    if (['png', 'jpg', 'jpeg', 'gif', 'webp'].includes(ext)) return 'image';
    if (ext === 'pdf') return 'pdf';
    if (['ppt', 'pptx'].includes(ext)) return 'slides';
    return 'document';
  };

  // Students send X-Student-Id and X-Password; the teacher sends X-Teacher-Key.
  app.get('/classes/:code/library', (req, res) => {
    const cls = store.get(req.params.code);
    if (!cls) return res.status(404).json({ error: 'No class found with that code.' });
    if (!isTeacher(req, cls)) {
      const r = headerLogin(req, cls);
      if (r.error) return res.status(r.status).json({ error: r.error });
    }
    res.json({ title: cls.title, items: cls.library ?? [] });
  });

  // Add a link (e.g. Google Drive) to the library.
  app.post('/classes/:code/library/links', (req, res) => {
    const cls = store.get(req.params.code);
    if (!isTeacher(req, cls)) return res.status(403).json({ error: 'Only the teacher can add materials.' });
    const { title, url } = req.body ?? {};
    if (typeof url !== 'string' || !url.startsWith('https://')) return res.status(400).json({ error: 'The link must start with https://' });
    const name = String(title || url).slice(0, 120);
    res.status(201).json(store.addToLibrary(cls, { kind: 'link', title: name, url, size: 0 }));
  });

  // Upload a file or voice note (max 25 MB) to the library. Kept until the teacher deletes it.
  app.post('/classes/:code/library/files', express.raw({ type: '*/*', limit: MAX_FILE_BYTES }), async (req, res) => {
    const cls = store.get(req.params.code);
    if (!isTeacher(req, cls)) return res.status(403).json({ error: 'Only the teacher can add materials.' });
    try {
      const name = decodeURIComponent(req.get('X-File-Name') || 'file');
      const f = await files.save(cls.code, name, req.body, { permanent: true });
      const title = decodeURIComponent(req.get('X-Title') || '') || f.name;
      res.status(201).json(store.addToLibrary(cls, { kind: kindOf(f.name), title: title.slice(0, 120), url: f.url, fileId: f.id, size: f.size }));
    } catch (e) {
      res.status(400).json({ error: e.message });
    }
  });

  app.delete('/classes/:code/library/:id', async (req, res) => {
    const cls = store.get(req.params.code);
    if (!isTeacher(req, cls)) return res.status(403).json({ error: 'Only the teacher can delete materials.' });
    const item = store.removeFromLibrary(cls, req.params.id);
    if (item?.fileId) await files.remove(item.fileId);
    res.sendStatus(204);
  });

  app.get('/files/:id/:name', async (req, res) => {
    const f = await files.get(req.params.id);
    if (!f) return res.status(404).json({ error: 'This file has expired or does not exist.' });
    res.set('Content-Type', f.type);
    const inline = /^(image|audio)\/|pdf$/.test(f.type);
    res.set('Content-Disposition', `${inline ? 'inline' : 'attachment'}; filename="${encodeURIComponent(f.name)}"`);
    res.sendFile(f.path);
  });

  app.use((err, req, res, next) => {
    if (err.type === 'entity.too.large') return res.status(413).json({ error: req.path.includes('/homework/') ? 'Homework files must be 10 MB or smaller.' : 'Files must be 25 MB or smaller.' });
    next(err);
  });

  return app;
}

// Checks a backup file and returns its class, or null. Only known fields are kept.
function readBackup(b) {
  const c = b?.kinoraBackup === 1 ? b.class : null;
  const list = (x, ok) => Array.isArray(x) ? x.filter((i) => i && typeof i === 'object' && ok(i)) : [];
  const text = (x) => typeof x === 'string';
  const file = (f) => text(f?.id) && text(f.name) && /^\/files\/[a-f0-9]{24}\//.test(f.url);
  if (!c || !/^\d{9}$/.test(c.code) || !/^[a-f0-9]{32}$/.test(c.teacherKey) || !text(c.title)) return null;
  return {
    code: c.code,
    title: c.title.slice(0, 80),
    teacherKey: c.teacherKey,
    createdAt: String(c.createdAt ?? ''),
    waitingRoom: c.waitingRoom === true,
    nextStudentNo: Number.isInteger(c.nextStudentNo) ? c.nextStudentNo : 1001,
    students: list(c.students, (s) => /^\d{1,9}$/.test(s.id) && text(s.name) && text(s.salt) && /^[a-f0-9]{64}$/.test(s.hash)),
    attendance: list(c.attendance, (a) => text(a.studentId) && !Number.isNaN(Date.parse(a.at))),
    schedule: list(c.schedule, (x) => !parseEntry(x).error && text(x.id)),
    library: list(c.library, (i) => text(i.id) && text(i.title) && (file({ ...i, id: i.fileId, name: i.title }) || /^https:\/\//.test(i.url))),
    homework: list(c.homework, (h) => text(h.id) && text(h.title) && h.work && typeof h.work === 'object')
      .map((h) => ({
        ...h,
        files: list(h.files, file),
        work: Object.fromEntries(Object.entries(h.work).filter(([id, w]) => /^\d{1,9}$/.test(id) && w && typeof w === 'object')
          .map(([id, w]) => [id, { ...w, files: list(w.files, file) }])),
      })),
  };
}
