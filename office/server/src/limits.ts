// In-memory rate limits. They reset when the server restarts; that is fine
// because an attacker cannot make the server restart.

export class TokenBucket {
  private buckets = new Map<string, { tokens: number; at: number }>();
  constructor(
    private rate: number,
    private burst: number,
  ) {}

  /** Takes `cost` tokens for `key`. False = over the limit (nothing taken). */
  take(key: string, cost = 1, now = Date.now()): boolean {
    let b = this.buckets.get(key);
    if (!b) {
      b = { tokens: this.burst, at: now };
      this.buckets.set(key, b);
    }
    b.tokens = Math.min(this.burst, b.tokens + ((now - b.at) / 1000) * this.rate);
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
}

/** Counts events per key in a fixed window. */
export class WindowCounter {
  private m = new Map<string, { n: number; start: number }>();
  constructor(private windowMs: number) {}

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
    return ++e.n;
  }

  /** Milliseconds until the window of `key` ends. */
  retryAfter(key: string, now = Date.now()): number {
    const e = this.m.get(key);
    return e ? Math.max(0, this.windowMs - (now - e.start)) : 0;
  }

  reset(key: string) {
    this.m.delete(key);
  }

  sweep(now = Date.now()) {
    for (const [k, e] of this.m) if (now - e.start >= this.windowMs) this.m.delete(k);
  }
}
