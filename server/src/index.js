import { createApp } from './app.js';
import { ClassStore } from './classes.js';
import { FileStore } from './files.js';
import { TeacherStore } from './teachers.js';
import { backupJson } from './safe-json.js';

const { LIVEKIT_API_KEY, LIVEKIT_API_SECRET, LIVEKIT_URL, PORT = 3000 } = process.env;
if (!LIVEKIT_API_KEY || !LIVEKIT_API_SECRET || !LIVEKIT_URL) {
  console.error('Set LIVEKIT_API_KEY, LIVEKIT_API_SECRET and LIVEKIT_URL.');
  process.exit(1);
}
const files = new FileStore();
const store = new ClassStore();
const teachers = new TeacherStore();

// Once a day, and right after every start or update.
const backup = () => {
  for (const f of [store.file, teachers.file]) {
    try { if (f) backupJson(f); } catch (e) { console.error('Backup failed:', e.message); }
  }
};
backup();
setInterval(() => {
  backup();
  files.cleanup().catch(console.error);
}, 3600e3);

// An update stops the server: save what is still waiting first.
for (const sig of ['SIGTERM', 'SIGINT']) {
  process.on(sig, () => {
    if (store.timer) store.persist();
    process.exit(0);
  });
}

createApp({ apiKey: LIVEKIT_API_KEY, apiSecret: LIVEKIT_API_SECRET, livekitUrl: LIVEKIT_URL, store, files, teachers })
  .listen(PORT, () => console.log(`Kinora server on :${PORT}`));
