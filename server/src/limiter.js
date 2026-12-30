// Slows down password guessing. Wrong tries are counted for one person from one internet
// address, so a classmate guessing from their own phone does not lock the real student out.
export const TRIES = 8;            // per account and address
export const TRIES_ACCOUNT = 60;   // per account, from everywhere
export const TRIES_ADDRESS = 150;  // per address (a whole school can share one)
const WINDOW_MS = 15 * 60_000;

export class LoginLimiter {
  constructor() { this.wrong = new Map(); } // key -> { n, until }

  #keys(address, account) {
    return [[`${address}|${account}`, TRIES], [`*|${account}`, TRIES_ACCOUNT], [`${address}|*`, TRIES_ADDRESS]];
  }

  // Minutes to wait, or 0 if this try is allowed.
  wait(address, account, now = Date.now()) {
    let ms = 0;
    for (const [k, max] of this.#keys(address, account)) {
      const w = this.wrong.get(k);
      if (w && w.until > now && w.n >= max) ms = Math.max(ms, w.until - now);
    }
    return Math.ceil(ms / 60_000);
  }

  failed(address, account, now = Date.now()) {
    if (this.wrong.size > 20_000) for (const [k, w] of this.wrong) if (w.until <= now) this.wrong.delete(k);
    for (const [k] of this.#keys(address, account)) {
      const w = this.wrong.get(k);
      if (!w || w.until <= now) this.wrong.set(k, { n: 1, until: now + WINDOW_MS });
      else w.n++;
    }
  }

  passed(address, account) { this.wrong.delete(`${address}|${account}`); }

  // The teacher gave the student a new password.
  reset(account) { for (const k of this.wrong.keys()) if (k.endsWith(`|${account}`)) this.wrong.delete(k); }
}
