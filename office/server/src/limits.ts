// Rate limits. The hot path is in memory; the state is kept in SQLite so a
// restart does not reset it: window counters (password tries, failed joins,
// document creation) are written through on every hit, token buckets
// (messages, bytes, HTTP) are saved every maintenance run and on shutdown.

export interface LimitPersistence {
  put(name: string, key: string, a: number, b: number): void;
  del(name: string, key: string): void;
  all(name: string): { key: string; a: number; b: number }[];
  replace(name: string, rows: Iterable<[string, number, number]>): void;
}

export class TokenBucket {
  private buckets = new Map<string, { tokens: number; at: number }>();
  constructor(
    private rate: number,
    private burst: number,
    private persist?: { store: LimitPersistence; name: string },
  ) {
    if (persist) for (const r of persist.store.all(persist.name)) this.buckets.set(r.key, { tokens: r.a, at: r.b });
  }

  /** Takes `cost` tokens for `key`. False = over the limit (nothing taken). */
  take(key: string, cost = 1, now = Date.now()): boolean {
    let b = this.buckets.get(key);
    if (!b) {
      b = { tokens: this.burst, at: now };
      this.buckets.set(key, b);
    }
    b.tokens = Math.min(this.burst, b.tokens + (Math.max(0, now - b.at) / 1000) * this.rate);
    b.at = now;
    if (b.tokens < cost) return false;
    b.tokens -= cost;
    return true;
  }

  sweep(now = Date.now()) {
    for (const [k, b] of this.buckets) {
      if (b.tokens + ((now - b.at) / 1000) * this.rate >= this.burst) this.buckets.delete(k);
    }
  }

  /** Saves all buckets that are not full (a full bucket is the default state). */
  flush(now = Date.now()) {
    if (!this.persist) return;
    this.sweep(now);
    const rows: [string, number, number][] = [];
    for (const [k, b] of this.buckets) rows.push([k, b.tokens, b.at]);
    this.persist.store.replace(this.persist.name, rows);
  }
}

/** Counts events per key in a fixed window. */
export class WindowCounter {
  private m = new Map<string, { n: number; start: number }>();
  constructor(
    private windowMs: number,
    private persist?: { store: LimitPersistence; name: string },
  ) {
    if (persist) {
      const now = Date.now();
      for (const r of persist.store.all(persist.name)) {
        if (now - r.b < windowMs) this.m.set(r.key, { n: r.a, start: r.b });
        else persist.store.del(persist.name, r.key);
      }
    }
  }

  count(key: string, now = Date.now()): number {
    const e = this.m.get(key);
    if (!e || now - e.start >= this.windowMs) return 0;
    return e.n;
  }

  hit(key: string, now = Date.now()): number {
    let e = this.m.get(key);
    if (!e || now - e.start >= this.windowMs) {
      e = { n: 0, start: now };
      this.m.set(key, e);
    }
    e.n++;
    this.persist?.store.put(this.persist.name, key, e.n, e.start);
    return e.n;
  }

  /** Milliseconds until the window of `key` ends. */
  retryAfter(key: string, now = Date.now()): number {
    const e = this.m.get(key);
    return e ? Math.max(0, this.windowMs - (now - e.start)) : 0;
  }

  reset(key: string) {
    if (this.m.delete(key)) this.persist?.store.del(this.persist.name, key);
  }

  sweep(now = Date.now()) {
    for (const [k, e] of this.m) {
      if (now - e.start >= this.windowMs) {
        this.m.delete(k);
        this.persist?.store.del(this.persist.name, k);
      }
    }
  }
}
