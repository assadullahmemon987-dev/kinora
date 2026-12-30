// JSON files that survive a crash or a full disk: each save goes to a new file that then
// replaces the old one, and one dated copy a day is kept in the backups folder.
import { copyFileSync, existsSync, mkdirSync, openSync, closeSync, fsyncSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';

export const KEEP_BACKUPS = 14;

const backupDir = (file) => path.join(path.dirname(file), 'backups');
const prefix = (file) => `${path.basename(file, '.json')}-`;
const backupsOf = (file) => {
  try {
    return readdirSync(backupDir(file)).filter((n) => n.startsWith(prefix(file)) && n.endsWith('.json')).sort().reverse();
  } catch { return []; }
};

// Returns the saved data, or [] on the very first run. A damaged file is set aside, never
// overwritten, and the newest good backup is used instead.
export function loadJson(file) {
  const damaged = [];
  if (existsSync(file)) {
    try { return JSON.parse(readFileSync(file, 'utf8')); } catch (e) {
      if (!(e instanceof SyntaxError)) throw e; // Cannot be read right now: stop rather than start empty.
      const aside = `${file}.damaged-${Date.now()}`;
      copyFileSync(file, aside);
      damaged.push(aside);
    }
  }
  for (const n of backupsOf(file)) {
    try {
      const data = JSON.parse(readFileSync(path.join(backupDir(file), n), 'utf8'));
      console.error(`${path.basename(file)} was missing or damaged; restored from backup ${n}.`);
      return data;
    } catch { /* try the one before */ }
  }
  if (damaged.length) console.error(`${path.basename(file)} is damaged and there is no backup. Kept as ${damaged[0]}.`);
  return [];
}

export function saveJson(file, data) {
  mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.tmp`;
  const fd = openSync(tmp, 'w', 0o600);
  try {
    writeFileSync(fd, JSON.stringify(data));
    fsyncSync(fd);
  } finally { closeSync(fd); }
  renameSync(tmp, file);
}

// Makes today's backup if there is none yet, and drops the oldest ones.
export function backupJson(file, now = new Date()) {
  if (!existsSync(file)) return false;
  const name = `${prefix(file)}${now.toISOString().slice(0, 10)}.json`;
  const dest = path.join(backupDir(file), name);
  if (existsSync(dest)) return false;
  mkdirSync(backupDir(file), { recursive: true });
  JSON.parse(readFileSync(file, 'utf8')); // Never keep a damaged copy.
  copyFileSync(file, `${dest}.tmp`);
  renameSync(`${dest}.tmp`, dest);
  for (const old of backupsOf(file).slice(KEEP_BACKUPS)) rmSync(path.join(backupDir(file), old), { force: true });
  return true;
}
