// In-memory store of classes. A class has a 9-digit code, a title,
// and a secret teacher key that only the creator receives.
import { randomInt, randomBytes } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';

export class ClassStore {
  // file: optional JSON file so classes survive server restarts.
  constructor(file = process.env.CLASSES_FILE) {
    this.file = file;
    this.byCode = new Map();
    if (file) {
      try {
        for (const c of JSON.parse(readFileSync(file, 'utf8'))) this.byCode.set(c.code, c);
      } catch { /* first run */ }
    }
  }

  persist() {
    if (this.file) writeFileSync(this.file, JSON.stringify([...this.byCode.values()]));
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

  get(code) {
    return this.byCode.get(String(code).replace(/\D/g, ''));
  }
}
