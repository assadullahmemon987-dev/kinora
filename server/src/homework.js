// Homework: the teacher sets it, students hand in text and files, the teacher marks it.
import { randomBytes } from 'node:crypto';

export const MAX_FILES = 6;
export const MAX_HOMEWORK_FILE = 10 * 1024 * 1024;

export function parseHomework(b) {
  const title = String(b?.title ?? '').trim().slice(0, 120);
  if (!title) return { error: 'Give the homework a title.' };
  const due = b?.due == null ? null : new Date(b.due);
  if (due && Number.isNaN(due.getTime())) return { error: 'Choose a valid last date.' };
  const max = b?.maxMark == null ? null : Number(b.maxMark);
  if (max !== null && !(max > 0 && max <= 1000)) return { error: 'Full marks must be between 1 and 1000.' };
  return { fields: { title, text: String(b?.text ?? '').trim().slice(0, 4000), due: due?.toISOString() ?? null, maxMark: max } };
}

export const newHomework = (fields) => ({
  id: randomBytes(6).toString('hex'), ...fields, files: [], work: {}, createdAt: new Date().toISOString(),
});

export const newWork = (student) => ({ name: student.name, text: '', files: [], at: null, mark: null, feedback: '', markedAt: null });

export const isLate = (h, w) => Boolean(h.due && w.at && w.at > h.due);

const publicWork = (h, w) => ({ ...w, late: isLate(h, w) });

// A student only ever sees their own work.
export function homeworkFor(h, studentId) {
  const { work, ...rest } = h;
  return { ...rest, mine: work[studentId] ? publicWork(h, work[studentId]) : null };
}

export function homeworkForStaff(h, students) {
  const { work, ...rest } = h;
  const ids = new Set([...students.map((s) => s.id), ...Object.keys(work).filter((id) => work[id].at)]);
  return {
    ...rest,
    work: [...ids].map((id) => {
      const w = work[id]?.at ? publicWork(h, work[id]) : null;
      return { id, name: students.find((s) => s.id === id)?.name ?? work[id].name, ...(w ?? { at: null }) };
    }),
  };
}

export const allFiles = (h) => [...h.files, ...Object.values(h.work).flatMap((w) => w.files)];
