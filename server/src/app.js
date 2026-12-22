import express from 'express';
import { AccessToken, RoomServiceClient } from 'livekit-server-sdk';
import { ClassStore } from './classes.js';
import { FileStore, MAX_FILE_BYTES } from './files.js';
import { addStudent, resetPassword, findStudent, checkLogin, publicStudent, logAttendance, attendanceForDay } from './students.js';
import { LiveState, MAX_BREAKOUTS, breakoutRoom } from './live.js';

export const MAX_STUDENTS = 100;

export function createApp({ apiKey, apiSecret, livekitUrl, store = new ClassStore(), files = new FileStore(), live = new LiveState(), rooms = new RoomServiceClient(livekitUrl.replace(/^ws/, 'http'), apiKey, apiSecret) }) {
  const app = express();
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
  app.use(express.json({ limit: '10kb' }));
  app.use((req, res, next) => {
    res.set('Access-Control-Allow-Origin', '*');
    res.set('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
    res.set('Access-Control-Allow-Headers', 'Content-Type, X-Name, X-Teacher-Key, X-File-Name, X-Title, X-Student-Id, X-Password');
    if (req.method === 'OPTIONS') return res.sendStatus(204);
    next();
  });

  app.get('/health', (req, res) => res.json({ ok: true }));

  // Teacher creates a class and receives the code plus a private teacher key.
  app.post('/classes', (req, res) => {
    const cls = store.create(req.body?.title);
    res.status(201).json({ code: cls.code, title: cls.title, teacherKey: cls.teacherKey });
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
      const r = checkLogin(cls, studentId, password);
      if (r.error) return res.status(401).json({ error: r.error });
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
      logAttendance(cls, r.student);
      store.persist();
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
    const r = cls && checkLogin(cls, req.get('X-Student-Id'), req.get('X-Password'));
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

  // Teacher uploads a file (PPT, PDF, Word, image) for a class. Raw bytes in the body.
  app.post('/classes/:code/files', express.raw({ type: '*/*', limit: MAX_FILE_BYTES }), async (req, res) => {
    const cls = store.get(req.params.code);
    // The teacher, or a listed student the teacher allowed to share (allowed in the app).
    const ok = cls && (req.get('X-Teacher-Key') === cls.teacherKey
      || !checkLogin(cls, req.get('X-Student-Id'), req.get('X-Password')).error);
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
      const r = checkLogin(cls, req.get('X-Student-Id'), req.get('X-Password'));
      if (r.error) return res.status(401).json({ error: r.error });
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
    if (err.type === 'entity.too.large') return res.status(413).json({ error: 'Files must be 25 MB or smaller.' });
    next(err);
  });

  return app;
}
