// Teacher accounts: a username and password that open the teacher's classes on any device.
// Each class keeps its own secret key; an account is the list of keys the teacher owns.
import { createHash, randomBytes, scryptSync, timingSafeEqual } from 'node:crypto';
import { loadJson, saveJson } from './safe-json.js';

const hashPassword = (password, salt) => scryptSync(password, salt, 32).toString('hex');
const hashToken = (t) => createHash('sha256').update(String(t)).digest('hex');
const MAX_DEVICES = 10;
const NO_SALT = '00'.repeat(8);

export const cleanUsername = (u) => String(u ?? '').trim().toLowerCase();

export class TeacherStore {
  constructor(file = process.env.TEACHERS_FILE) {
    this.file = file;
    this.byName = new Map();
    if (file) for (const t of loadJson(file)) this.byName.set(t.username, t);
  }

  persist() {
    if (this.file) saveJson(this.file, [...this.byName.values()]);
  }

  // Returns { teacher, token } or { error }.
  signUp({ username, password, name }) {
    const u = cleanUsername(username);
    if (!/^[a-z0-9._@-]{3,60}$/.test(u)) return { error: 'Choose a username of at least 3 letters or numbers, without spaces.' };
    if (String(password ?? '').length < 8) return { error: 'Choose a password with at least 8 characters.' };
    if (this.byName.has(u)) return { error: 'That username is taken. Choose another one.' };
    const teacher = { username: u, name: String(name ?? '').trim().slice(0, 40), classes: [], devices: [], createdAt: new Date().toISOString() };
    this.#setPassword(teacher, password);
    this.byName.set(u, teacher);
    return { teacher, token: this.#newDevice(teacher) };
  }

  logIn({ username, password }) {
    const t = this.byName.get(cleanUsername(username));
    // Hash even for unknown names, so the answer time does not tell which names exist.
    const got = Buffer.from(hashPassword(String(password ?? ''), t?.salt ?? NO_SALT), 'hex');
    if (!t || !timingSafeEqual(got, Buffer.from(t.hash, 'hex'))) return { error: 'Wrong username or password.' };
    return { teacher: t, token: this.#newDevice(t) };
  }

  // The teacher signed in on this device, or null.
  byToken(token) {
    if (!token) return null;
    const h = hashToken(token);
    for (const t of this.byName.values()) if (t.devices.includes(h)) return t;
    return null;
  }

  logOut(token) {
    const t = this.byToken(token);
    if (!t) return;
    t.devices = t.devices.filter((d) => d !== hashToken(token));
    this.persist();
  }

  // A signed-in device may set a new password without the old one, so a forgotten password
  // is not a lost account. Every other device is signed out.
  changePassword(teacher, password, token) {
    if (String(password ?? '').length < 8) return { error: 'Choose a password with at least 8 characters.' };
    this.#setPassword(teacher, password);
    teacher.devices = [hashToken(token)];
    this.persist();
    return {};
  }

  addClass(teacher, code) {
    if (teacher.classes.includes(code)) return;
    teacher.classes.push(code);
    this.persist();
  }

  #setPassword(t, password) {
    t.salt = randomBytes(8).toString('hex');
    t.hash = hashPassword(String(password), t.salt);
  }

  #newDevice(t) {
    const token = randomBytes(24).toString('hex');
    t.devices = [...t.devices, hashToken(token)].slice(-MAX_DEVICES);
    this.persist();
    return token;
  }
}
