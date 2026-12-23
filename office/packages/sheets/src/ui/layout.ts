/** Prefix sums of row heights / column widths (hidden = 0 px). */
export class AxisLayout {
  readonly count: number;
  readonly offsets: Float64Array;

  constructor(count: number, size: (i: number) => number) {
    this.count = count;
    this.offsets = new Float64Array(count + 1);
    let acc = 0;
    for (let i = 0; i < count; i++) {
      this.offsets[i] = acc;
      acc += size(i);
    }
    this.offsets[count] = acc;
  }

  get total(): number { return this.offsets[this.count]; }
  pos(i: number): number { return this.offsets[Math.max(0, Math.min(i, this.count))]; }
  size(i: number): number { return i < 0 || i >= this.count ? 0 : this.offsets[i + 1] - this.offsets[i]; }
  hidden(i: number): boolean { return this.size(i) === 0; }

  /** Index of the line at content position px (clamped). */
  indexAt(px: number): number {
    if (px <= 0) return 0;
    if (px >= this.total) return this.count - 1;
    let lo = 0, hi = this.count - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (this.offsets[mid] <= px) lo = mid; else hi = mid - 1;
    }
    // skip hidden lines (size 0) at the same offset
    while (lo < this.count - 1 && this.size(lo) === 0) lo++;
    return lo;
  }

  /** Next visible index from i in direction d (stays when none). */
  step(i: number, d: number): number {
    let j = i + d;
    while (j >= 0 && j < this.count && this.size(j) === 0) j += d;
    if (j < 0 || j >= this.count) return i;
    return j;
  }
}
