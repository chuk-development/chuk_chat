import 'fake-indexeddb/auto';
import { describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { IndexedDbStore, MemoryStore, type LocalStore } from '../../src/store';

for (const [name, make] of [
  ['MemoryStore', () => new MemoryStore()],
  ['IndexedDbStore', () => new IndexedDbStore(indexedDB, 'test-' + Math.random())],
] as [string, () => LocalStore][]) {
  describe(name, () => {
    it('appends, loads, replaces and clears', async () => {
      const s = make();
      expect(await s.load('d')).toBeNull();
      const d = new Y.Doc();
      const ups: Uint8Array[] = [];
      d.on('update', (u: Uint8Array) => ups.push(u));
      d.getText('t').insert(0, 'abc');
      d.getText('t').insert(3, 'def');
      expect(await s.append('d', { updates: ups.slice(0, 1), lastSeq: 1, pending: null })).toBe(1);
      expect(await s.append('d', { updates: ups.slice(1), lastSeq: 2, pending: ups[1] })).toBe(2);
      const l = (await s.load('d'))!;
      expect(l.lastSeq).toBe(2);
      expect(l.pending).toEqual(ups[1]);
      const d2 = new Y.Doc();
      for (const u of l.updates) Y.applyUpdate(d2, u);
      expect(d2.getText('t').toString()).toBe('abcdef');
      await s.replace('d', { state: Y.encodeStateAsUpdate(d), lastSeq: 5, pending: null });
      const l2 = (await s.load('d'))!;
      expect(l2.updates.length).toBe(1);
      expect(l2.lastSeq).toBe(5);
      expect(await s.load('other')).toBeNull();
      await s.clear('d');
      expect(await s.load('d')).toBeNull();
    });
  });
}
