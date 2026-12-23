import { describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { stateDigest } from '../../src/digest';
import { collectBlobRefs } from '../../src/blobs';

const hex = (b: Uint8Array) => Buffer.from(b).toString('hex');

function build(order?: number[]) {
  const src = new Y.Doc();
  const t = src.getText('t');
  const ups: Uint8Array[] = [];
  src.on('update', (u: Uint8Array) => ups.push(u));
  t.insert(0, 'Hallo Welt');
  t.format(0, 5, { bold: true });
  src.getMap('m').set('k', { a: [1, 2, { b: 'c' }] });
  const x = new Y.XmlElement('p');
  x.setAttribute('class', 'lead');
  x.insert(0, [new Y.XmlText('Absatz')]);
  src.getXmlFragment('x').insert(0, [x]);
  t.delete(5, 1);
  const d = new Y.Doc();
  for (const i of order ?? ups.map((_, k) => k)) Y.applyUpdate(d, ups[i]);
  return { src, d, ups };
}

describe('state digest', () => {
  it('is the same for the same operations, whatever the order, merging or GC', () => {
    const { src, ups } = build([0]);
    const ref = hex(stateDigest(src));
    expect(hex(stateDigest(Y.encodeStateAsUpdate(src)))).toBe(ref);
    expect(hex(stateDigest(Y.mergeUpdates(ups)))).toBe(ref);
    const rev = new Y.Doc();
    for (const u of [...ups].reverse()) Y.applyUpdate(rev, u);
    expect(hex(stateDigest(rev))).toBe(ref);
    const nogc = new Y.Doc({ gc: false });
    Y.applyUpdate(nogc, Y.mergeUpdates(ups));
    expect(hex(stateDigest(nogc))).toBe(ref);
    // a live doc that defined extra empty roots has the same digest
    src.getArray('empty');
    expect(hex(stateDigest(src))).toBe(ref);
  });

  it('changes with any visible change: text, deletion, formatting, attribute, map value', () => {
    const base = () => build().d;
    const ref = hex(stateDigest(base()));
    const muts: ((d: Y.Doc) => void)[] = [
      (d) => d.getText('t').insert(0, 'x'),
      (d) => d.getText('t').delete(0, 1),
      (d) => d.getText('t').format(6, 2, { italic: true }),
      (d) => (d.getXmlFragment('x').get(0) as Y.XmlElement).setAttribute('class', 'other'),
      (d) => d.getMap('m').set('k', 1),
    ];
    for (const f of muts) {
      const d = base();
      f(d);
      expect(hex(stateDigest(d))).not.toBe(ref);
    }
    // a deletion alone (no new operation id) also changes it
    const d = base();
    const sv = hex(Y.encodeStateVector(d));
    d.getText('t').delete(0, 3);
    expect(hex(Y.encodeStateVector(d))).toBe(sv);
    expect(hex(stateDigest(d))).not.toBe(ref);
  });

  it('collectBlobRefs finds refs in text, attributes and map values', () => {
    const r1 = 'office-blob:1:' + 'A'.repeat(43) + '.' + 'B'.repeat(43) + '.12.image%2Fpng';
    const r2 = 'office-blob:1:' + 'C'.repeat(43) + '.' + 'D'.repeat(43) + '.99.image%2Fjpeg';
    const r3 = 'office-blob:1:' + 'E'.repeat(43) + '.' + 'F'.repeat(43) + '.5.application%2Fpdf';
    const d = new Y.Doc();
    d.getText('t').insert(0, `see ${r1} here`);
    const el = new Y.XmlElement('img');
    el.setAttribute('src', r2);
    d.getXmlFragment('x').insert(0, [el]);
    d.getMap('m').set('att', { list: [r3] });
    expect([...collectBlobRefs(d)].sort()).toEqual([r1, r2, r3].sort());
    d.getText('t').delete(0, d.getText('t').length);
    expect(collectBlobRefs(d).has(r1)).toBe(false);
  });
});
