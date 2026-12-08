// Stores files teachers share in class on the server's disk.
// Limits keep the free server's disk from filling up.
import { mkdir, writeFile, readFile, readdir, rm, stat } from 'node:fs/promises';
import { randomBytes } from 'node:crypto';
import path from 'node:path';
import os from 'node:os';

export const MAX_FILE_BYTES = 25 * 1024 * 1024;
export const KEEP_DAYS = 7;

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
};

export class FileStore {
  constructor(dir = process.env.FILES_DIR || path.join(os.tmpdir(), 'kinora-files')) {
    this.dir = dir;
  }

  async save(classCode, name, bytes) {
    const safeName = path.basename(name).replace(/[^\w.\- ()]/g, '_').slice(0, 100) || 'file';
    const ext = safeName.split('.').pop().toLowerCase();
    if (!TYPES[ext]) throw new Error('Allowed files: PDF, PowerPoint, Word, Excel, images and text.');
    if (!bytes?.length) throw new Error('The file is empty.');
    await mkdir(this.dir, { recursive: true });
    const id = randomBytes(12).toString('hex');
    await writeFile(path.join(this.dir, id), bytes);
    await writeFile(path.join(this.dir, `${id}.json`), JSON.stringify({ classCode, name: safeName, size: bytes.length }));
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
    for (const n of names) {
      const p = path.join(this.dir, n);
      if (now - (await stat(p)).mtimeMs > KEEP_DAYS * 864e5) { await rm(p, { force: true }); removed++; }
    }
    return removed;
  }
}
