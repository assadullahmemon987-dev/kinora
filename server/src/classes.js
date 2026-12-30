// In-memory store of classes. A class has a 9-digit code, a title,
// and a secret teacher key that only the creator receives.
import { randomInt, randomBytes } from 'node:crypto';
import { loadJson, saveJson } from './safe-json.js';

export class ClassStore {
  // file: optional JSON file so classes survive server restarts.
  constructor(file = process.env.CLASSES_FILE) {
    this.file = file;
    this.byCode = new Map();
    if (file) {
      for (const c of loadJson(file)) this.byCode.set(c.code, c);
    }
  }

  persist() {
    clearTimeout(this.timer);
    this.timer = null;
    if (this.file) saveJson(this.file, [...this.byCode.values()]);
  }

  // For small, frequent changes such as 100 students joining at once: one save per second.
  persistSoon() {
    if (!this.file || this.timer) return;
    this.timer = setTimeout(() => {
      try { this.persist(); } catch (e) { console.error('Could not save classes:', e.message); }
    }, 1000);
  }

  // Puts a class from a teacher's backup file back. Returns the class, or null if the code is
  // in use by a class with another teacher key.
  restore(data) {
    const old = this.byCode.get(data.code);
    if (old && old.teacherKey !== data.teacherKey) return null;
    this.byCode.set(data.code, data);
    this.persist();
    return data;
  }

  create(title) {
    let code;
    do {
      code = String(randomInt(100_000_000, 1_000_000_000));
    } while (this.byCode.has(code));
    const cls = {
      code,
      title: (title || 'Class').slice(0, 80),
      teacherKey: randomBytes(16).toString('hex'),
      createdAt: new Date().toISOString(),
    };
    this.byCode.set(code, cls);
    this.persist();
    return cls;
  }

  addToLibrary(cls, item) {
    cls.library ??= [];
    const entry = { id: randomBytes(8).toString('hex'), addedAt: new Date().toISOString(), ...item };
    cls.library.unshift(entry);
    this.persist();
    return entry;
  }

  removeFromLibrary(cls, id) {
    const item = (cls.library ?? []).find((i) => i.id === id);
    cls.library = (cls.library ?? []).filter((i) => i.id !== id);
    this.persist();
    return item;
  }

  all() {
    return [...this.byCode.values()];
  }

  get(code) {
    return this.byCode.get(String(code).replace(/\D/g, ''));
  }
}
