import express from 'express';
import { AccessToken } from 'livekit-server-sdk';
import { ClassStore } from './classes.js';
import { FileStore, MAX_FILE_BYTES } from './files.js';

export const MAX_STUDENTS = 100;

export function createApp({ apiKey, apiSecret, livekitUrl, store = new ClassStore(), files = new FileStore() }) {
  const app = express();
  app.use(express.json({ limit: '10kb' }));
  app.use((req, res, next) => {
    res.set('Access-Control-Allow-Origin', '*');
    res.set('Access-Control-Allow-Methods', 'GET, POST, DELETE, OPTIONS');
    res.set('Access-Control-Allow-Headers', 'Content-Type, X-Teacher-Key, X-File-Name, X-Title');
    if (req.method === 'OPTIONS') return res.sendStatus(204);
    next();
  });

  app.get('/health', (req, res) => res.json({ ok: true }));

  // Teacher creates a class and receives the code plus a private teacher key.
  app.post('/classes', (req, res) => {
    const cls = store.create(req.body?.title);
    res.status(201).json({ code: cls.code, title: cls.title, teacherKey: cls.teacherKey });
  });

  // Anyone joins with a code and a name. Passing the right teacherKey joins as teacher.
  app.post('/join', async (req, res) => {
    const { code, name, teacherKey } = req.body ?? {};
    const displayName = String(name ?? '').trim().slice(0, 40);
    if (!displayName) return res.status(400).json({ error: 'Please enter your name.' });
    const cls = code && store.get(code);
    if (!cls) return res.status(404).json({ error: 'No class found with that code.' });

    const isTeacher = Boolean(teacherKey) && teacherKey === cls.teacherKey;
    const identity = `${isTeacher ? 't' : 's'}-${Math.random().toString(36).slice(2, 10)}`;
    const at = new AccessToken(apiKey, apiSecret, {
      identity,
      name: displayName,
      ttl: '4h',
      metadata: JSON.stringify({ role: isTeacher ? 'teacher' : 'student' }),
    });
    at.addGrant({
      room: cls.code,
      roomJoin: true,
      canSubscribe: true,
      canPublishData: true,
      // Students may only publish after the teacher invites them (see app);
      // the server allows mic/camera so an invited student can speak.
      canPublish: true,
      roomAdmin: isTeacher,
    });
    res.json({
      token: await at.toJwt(),
      url: livekitUrl,
      room: cls.code,
      title: cls.title,
      role: isTeacher ? 'teacher' : 'student',
      identity,
    });
  });

  // Teacher uploads a file (PPT, PDF, Word, image) for a class. Raw bytes in the body.
  app.post('/classes/:code/files', express.raw({ type: '*/*', limit: MAX_FILE_BYTES }), async (req, res) => {
    const cls = store.get(req.params.code);
    if (!cls || req.get('X-Teacher-Key') !== cls.teacherKey) {
      return res.status(403).json({ error: 'Only the teacher can share files.' });
    }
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
    if (['m4a', 'mp3', 'aac', 'wav', 'ogg'].includes(ext)) return 'audio';
    if (['png', 'jpg', 'jpeg', 'gif', 'webp'].includes(ext)) return 'image';
    if (ext === 'pdf') return 'pdf';
    if (['ppt', 'pptx'].includes(ext)) return 'slides';
    return 'document';
  };

  app.get('/classes/:code/library', (req, res) => {
    const cls = store.get(req.params.code);
    if (!cls) return res.status(404).json({ error: 'No class found with that code.' });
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
