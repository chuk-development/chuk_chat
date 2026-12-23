import { describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { revertToVersionUpdate } from '../../src/restore';

const json = (d: Y.Doc) => ({
  text: d.getText('text').toString(),
  map: d.getMap('map').toJSON(),
  arr: d.getArray('arr').toJSON(),
  xml: d.getXmlFragment('xml').toString(),
});

describe('version restore (revert as a new change)', () => {
  it('brings every kind of root type back to the old state', () => {
    const d = new Y.Doc();
    d.getText('text').insert(0, 'Hallo Welt');
    d.getMap('map').set('a', 1);
    d.getMap('map').set('nested', new Y.Map([['x', 'y']]));
    d.getArray('arr').push([1, 2, 3]);
    const p = new Y.XmlElement('p');
    p.insert(0, [new Y.XmlText('Absatz')]);
    d.getXmlFragment('xml').insert(0, [p]);
    const version = Y.encodeStateAsUpdate(d);
    const before = json(d);

    d.getText('text').delete(0, 6);
    d.getText('text').insert(0, 'Neu: ');
    d.getMap('map').set('a', 2);
    d.getMap('map').set('b', 3);
    (d.getMap('map').get('nested') as Y.Map<string>).set('x', 'z');
    d.getArray('arr').delete(0, 2);
    d.getArray('arr').push([9]);
    d.getXmlFragment('xml').delete(0, 1);
    d.getMap('later').set('k', 'v'); // root created after the version
    expect(json(d)).not.toEqual(before);

    const other = new Y.Doc();
    Y.applyUpdate(other, Y.encodeStateAsUpdate(d));

    const revert = revertToVersionUpdate(d, version);
    Y.applyUpdate(d, revert, 'restore');
    expect(json(d)).toEqual(before);
    expect(d.getMap('later').toJSON()).toEqual({});

    // a second client that receives only the revert update converges
    Y.applyUpdate(other, revert);
    expect(json(other)).toEqual(before);
  });

  it('can restore a version, then restore the newer state again (history stays)', () => {
    const d = new Y.Doc();
    d.getText('text').insert(0, 'v1');
    const v1 = Y.encodeStateAsUpdate(d);
    d.getText('text').insert(2, ' and v2');
    const v2 = Y.encodeStateAsUpdate(d);
    Y.applyUpdate(d, revertToVersionUpdate(d, v1));
    expect(d.getText('text').toString()).toBe('v1');
    Y.applyUpdate(d, revertToVersionUpdate(d, v2));
    expect(d.getText('text').toString()).toBe('v1 and v2');
  });

  it('is a no-op on an unchanged document', () => {
    const d = new Y.Doc();
    d.getText('text').insert(0, 'same');
    const v = Y.encodeStateAsUpdate(d);
    Y.applyUpdate(d, revertToVersionUpdate(d, v));
    expect(d.getText('text').toString()).toBe('same');
  });
});
