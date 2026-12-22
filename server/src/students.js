// Student accounts per class: teacher-created ID + password.
import { randomBytes, randomInt, scryptSync, timingSafeEqual } from 'node:crypto';

const hash = (password, salt) => scryptSync(password, salt, 32).toString('hex');

export function newPassword() {
  return String(randomInt(100000, 1000000)); // 6 digits, easy to type on a phone
}

export function addStudent(cls, name) {
  cls.students ??= [];
  cls.nextStudentNo ??= 1001;
  const id = String(cls.nextStudentNo++);
  const password = newPassword();
  const salt = randomBytes(8).toString('hex');
  const s = { id, name: String(name).trim().slice(0, 60), salt, hash: hash(password, salt), blocked: false, createdAt: new Date().toISOString() };
  cls.students.push(s);
  return { ...publicStudent(s), password };
}

export function resetPassword(cls, id) {
  const s = findStudent(cls, id);
  if (!s) return null;
  const password = newPassword();
  s.salt = randomBytes(8).toString('hex');
  s.hash = hash(password, s.salt);
  return { ...publicStudent(s), password };
}

export function findStudent(cls, id) {
  return (cls.students ?? []).find((s) => s.id === String(id).trim());
}

export function checkLogin(cls, id, password) {
  const s = findStudent(cls, id);
  if (!s) return { error: 'Wrong student ID or password.' };
  const a = Buffer.from(hash(String(password ?? '').trim(), s.salt), 'hex');
  if (!timingSafeEqual(a, Buffer.from(s.hash, 'hex'))) return { error: 'Wrong student ID or password.' };
  if (s.blocked) return { error: 'Your account is blocked. Please contact your teacher.' };
  return { student: s };
}

export const publicStudent = (s) => ({ id: s.id, name: s.name, blocked: s.blocked, coTeacher: Boolean(s.coTeacher), createdAt: s.createdAt });

export function logAttendance(cls, s) {
  cls.attendance ??= [];
  cls.attendance.push({ studentId: s.id, name: s.name, at: new Date().toISOString() });
  if (cls.attendance.length > 50000) cls.attendance.splice(0, cls.attendance.length - 50000);
}

// Attendance for one day (YYYY-MM-DD, server time zone UTC unless tzOffsetMin given).
export function attendanceForDay(cls, day, tzOffsetMin = 0) {
  const firstJoin = new Map();
  for (const a of cls.attendance ?? []) {
    const local = new Date(new Date(a.at).getTime() + tzOffsetMin * 60000).toISOString();
    if (local.slice(0, 10) !== day) continue;
    if (!firstJoin.has(a.studentId)) firstJoin.set(a.studentId, a.at);
  }
  return (cls.students ?? []).map((s) => ({ id: s.id, name: s.name, present: firstJoin.has(s.id), firstJoin: firstJoin.get(s.id) ?? null }));
}
