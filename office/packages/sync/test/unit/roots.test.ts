import { describe, expect, it } from 'vitest';
import * as Y from 'yjs';
import { DEFAULT_COMMENT_ROOTS, checkRoots, isCommentRoot, scratchCopy } from '../../src/roots';

const updateOf = (base: Y.Doc, change: (d: Y.Doc) => void, clientID?: number) => {
  const d = new Y.Doc();
  if (clientID) d.clientID = clientID;
  Y.applyUpdate(d, Y.encodeStateAsUpdate(base));
  const sv = Y.encodeStateVector(d);
  change(d);
  return Y.encodeStateAsUpdate(d, sv);
};

describe('comment roots', () => {
  const base = () => {
    const d = new Y.Doc();
    d.getText('t').insert(0, 'Vertrag');
    const thread = new Y.Map<unknown>();
    thread.set('replies', new Y.Array());
    d.getMap('comments').set('c1', thread);
    d.getMap('cells:s1').set('A1', 1);
    return d;
  };

  it('names: exact and prefix patterns', () => {
    expect(isCommentRoot('comments', DEFAULT_COMMENT_ROOTS)).toBe(true);
    expect(isCommentRoot('officeComments', DEFAULT_COMMENT_ROOTS)).toBe(true);
    expect(isCommentRoot('comments:sheet1', DEFAULT_COMMENT_ROOTS)).toBe(true);
    expect(isCommentRoot('cstate:abc', DEFAULT_COMMENT_ROOTS)).toBe(true);
    expect(isCommentRoot('cells:s1', DEFAULT_COMMENT_ROOTS)).toBe(false);
    expect(isCommentRoot('notes:s1', DEFAULT_COMMENT_ROOTS)).toBe(false);
    expect(isCommentRoot('default', DEFAULT_COMMENT_ROOTS)).toBe(false);
  });

  it('a new thread, a reply into a nested array and a resolve are allowed', () => {
    const b = base();
    const ok1 = checkRoots(scratchCopy(b), updateOf(b, (d) => d.getMap('comments').set('c2', new Y.Map())), DEFAULT_COMMENT_ROOTS);
    expect(ok1).toMatchObject({ ok: true, roots: ['comments'] });
    const ok2 = checkRoots(scratchCopy(b), updateOf(b, (d) => ((d.getMap('comments').get('c1') as Y.Map<unknown>).get('replies') as Y.Array<string>).push(['ja'])), DEFAULT_COMMENT_ROOTS);
    expect(ok2.ok).toBe(true);
    const ok3 = checkRoots(scratchCopy(b), updateOf(b, (d) => d.getMap('cstate:s1').set('x', { resolved: true })), DEFAULT_COMMENT_ROOTS);
    expect(ok3.ok).toBe(true);
    const del = checkRoots(scratchCopy(b), updateOf(b, (d) => d.getMap('comments').delete('c1')), DEFAULT_COMMENT_ROOTS);
    expect(del.ok).toBe(true);
  });

  it('text, cells, a new root or a mix are refused', () => {
    const b = base();
    expect(checkRoots(scratchCopy(b), updateOf(b, (d) => d.getText('t').insert(0, 'X')), DEFAULT_COMMENT_ROOTS)).toMatchObject({ ok: false, roots: ['t'] });
    expect(checkRoots(scratchCopy(b), updateOf(b, (d) => d.getText('t').delete(0, 3)), DEFAULT_COMMENT_ROOTS).ok).toBe(false);
    expect(checkRoots(scratchCopy(b), updateOf(b, (d) => d.getMap('cells:s1').set('A1', 2)), DEFAULT_COMMENT_ROOTS).ok).toBe(false);
    expect(checkRoots(scratchCopy(b), updateOf(b, (d) => d.getMap('evil').set('x', 1)), DEFAULT_COMMENT_ROOTS).ok).toBe(false);
    const mix = checkRoots(
      scratchCopy(b),
      updateOf(b, (d) =>
        d.transact(() => {
          d.getMap('comments').set('c3', new Y.Map());
          d.getText('t').insert(0, 'X');
        }),
      ),
      DEFAULT_COMMENT_ROOTS,
    );
    expect(mix.ok).toBe(false);
    expect(mix.roots.sort()).toEqual(['comments', 't']);
  });

  it('an update that needs content the checker does not have is refused (it would wait unchecked)', () => {
    const b = base();
    const ahead = new Y.Doc();
    Y.applyUpdate(ahead, Y.encodeStateAsUpdate(b));
    ahead.getText('t').insert(0, 'unknown first ');
    const dependent = updateOf(ahead, (d) => d.getText('t').insert(3, 'X'));
    const r = checkRoots(scratchCopy(b), dependent, DEFAULT_COMMENT_ROOTS);
    expect(r).toMatchObject({ ok: false, pending: true });
  });
});
