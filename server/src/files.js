// Stores files teachers share in class on the server's disk.
// Limits keep the free server's disk from filling up.
import { mkdir, writeFile, readFile, readdir, rm, stat, statfs } from 'node:fs/promises';
import { randomBytes } from 'node:crypto';
import path from 'node:path';
import os from 'node:os';

export const MAX_FILE_BYTES = 25 * 1024 * 1024;
export const KEEP_DAYS = 7;
const KEEP_FREE = 2 * 1024 ** 3; // a full disk would stop every class

const TYPES = {
  pdf: 'application/pdf',
  ppt: 'application/vnd.ms-powerpoint',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  doc: 'application/msword',
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xls: 'application/vnd.ms-excel',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  gif: 'image/gif',
  webp: 'image/webp',
  txt: 'text/plain',
  m4a: 'audio/mp4',
  mp3: 'audio/mpeg',
  aac: 'audio/aac',
  wav: 'audio/wav',
  ogg: 'audio/ogg',
  webm: 'audio/webm',
};

export class FileStore {
  constructor(dir = process.env.FILES_DIR || path.join(os.tmpdir(), 'kinora-files'), keepFree = KEEP_FREE) {
    this.dir = dir;
    this.keepFree = keepFree;
  }

  // permanent: library items are never auto-deleted.
  async save(classCode, name, bytes, { permanent = false } = {}) {
    const safeName = path.basename(name).replace(/[^\w.\- ()]/g, '_').slice(0, 100) || 'file';
    const ext = safeName.split('.').pop().toLowerCase();
    if (!TYPES[ext]) throw new Error('Allowed files: PDF, PowerPoint, Word, Excel, images, audio and text.');
    if (!bytes?.length) throw new Error('The file is empty.');
    await mkdir(this.dir, { recursive: true });
    const disk = await statfs(this.dir);
    if (disk.bavail * disk.bsize < this.keepFree) throw new Error('The server is full. Ask the teacher to delete old files.');
    const id = randomBytes(12).toString('hex');
    await writeFile(path.join(this.dir, id), bytes);
    await writeFile(path.join(this.dir, `${id}.json`), JSON.stringify({ classCode, name: safeName, size: bytes.length, permanent }));
    return { id, name: safeName, size: bytes.length, url: `/files/${id}/${encodeURIComponent(safeName)}` };
  }

  async get(id) {
    if (!/^[a-f0-9]{24}$/.test(id)) return null;
    try {
      const meta = JSON.parse(await readFile(path.join(this.dir, `${id}.json`), 'utf8'));
      const ext = meta.name.split('.').pop().toLowerCase();
      return { ...meta, path: path.join(this.dir, id), type: TYPES[ext] };
    } catch {
      return null;
    }
  }

  // Deletes files older than KEEP_DAYS. Called every hour.
  async cleanup(now = Date.now()) {
    let names = [];
    try { names = await readdir(this.dir); } catch { return 0; }
    let removed = 0;
    for (const n of names.filter((x) => x.endsWith('.json'))) {
      const id = n.slice(0, -5);
      const metaPath = path.join(this.dir, n);
      try {
        const meta = JSON.parse(await readFile(metaPath, 'utf8'));
        if (meta.permanent) continue;
        if (now - (await stat(metaPath)).mtimeMs > KEEP_DAYS * 864e5) {
          await rm(path.join(this.dir, id), { force: true });
          await rm(metaPath, { force: true });
          removed++;
        }
      } catch { /* skip unreadable */ }
    }
    return removed;
  }

  async remove(id) {
    if (!/^[a-f0-9]{24}$/.test(id)) return;
    await rm(path.join(this.dir, id), { force: true });
    await rm(path.join(this.dir, `${id}.json`), { force: true });
  }
}
