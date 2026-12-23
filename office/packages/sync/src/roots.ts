// Which top-level shared types ("roots") a Yjs change touches. Used for the
// comment role: an update signed by a commenter may only change the comment
// maps. Every client checks this the same way, by applying the update to a
// scratch copy of its document and looking at the changed types.

import * as Y from 'yjs';

/**
 * Root names that hold comments (a trailing `*` matches a prefix). Checked in
 * the package code on 2026-12-23:
 *   "comments"      Docs (@office/docs collab/comments.ts) and Slides
 *                   (@office/slides model/comments.ts) threads
 *   "officeComments" threads the app shell kept for Sheets and Slides before
 *                   (office/app src/integration/comments.ts; Slides moves them)
 *   "comments:<sheet>", "creplies:<sheet>", "cstate:<sheet>"
 *                   Sheets threads, replies and resolved state per sheet
 *                   (@office/sheets model/workbook.ts)
 * Cell notes ("notes:<sheet>") are content, not comments. Change per document
 * with `openDocument({ commentRoots })`.
 */
export const DEFAULT_COMMENT_ROOTS: readonly string[] = ['comments', 'officeComments', 'comments:*', 'creplies:*', 'cstate:*'];

/** Is `name` one of `allowed` (exact, or a `prefix*` pattern)? */
export function isCommentRoot(name: string, allowed: readonly string[]): boolean {
  for (const a of allowed) {
    if (a.endsWith('*') ? name.startsWith(a.slice(0, -1)) : name === a) return true;
  }
  return false;
}

function rootNameOf(doc: Y.Doc, names: Map<unknown, string>, t: Y.AbstractType<unknown> | null): string | null {
  let x: Y.AbstractType<unknown> | null = t;
  for (let i = 0; x && x._item && i < 10000; i++) x = x._item.parent as Y.AbstractType<unknown> | null;
  if (!x) return null;
  if (!names.size) for (const [k, v] of doc.share) names.set(v, k);
  return names.get(x) ?? null;
}

/** Root names a finished transaction changed (inserts, deletes, map sets). */
export function rootsOfTransaction(doc: Y.Doc, tr: Y.Transaction): Set<string> {
  const names = new Map<unknown, string>();
  const out = new Set<string>();
  for (const t of tr.changed.keys()) out.add(rootNameOf(doc, names, t as Y.AbstractType<unknown>) ?? '?');
  // deletions of items whose parent type was created in the same transaction are not in `changed`
  Y.iterateDeletedStructs(tr, tr.deleteSet, (s) => {
    if (s instanceof Y.Item) out.add(rootNameOf(doc, names, s.parent as Y.AbstractType<unknown>) ?? '?');
  });
  return out;
}

export interface RootCheck {
  ok: boolean;
  roots: string[];
  /** The update needs content the document does not have (it would wait, unchecked). */
  pending: boolean;
}

/**
 * Applies `update` to `scratch` and reports the roots it changed. `scratch`
 * then contains the update (also when it is not allowed: rebuild it then).
 */
export function checkRoots(scratch: Y.Doc, update: Uint8Array, allowed: readonly string[]): RootCheck {
  let roots = new Set<string>();
  const onTx = (tr: Y.Transaction) => {
    for (const r of rootsOfTransaction(scratch, tr)) roots.add(r);
  };
  scratch.on('afterTransaction', onTx);
  try {
    Y.applyUpdate(scratch, update);
  } catch {
    roots = new Set(['?']);
  } finally {
    scratch.off('afterTransaction', onTx);
  }
  const st = scratch.store as unknown as { pendingStructs: unknown; pendingDs: unknown };
  const pending = !!(st.pendingStructs || st.pendingDs);
  const list = [...roots];
  return { ok: !pending && list.every((r) => isCommentRoot(r, allowed)), roots: list, pending };
}

/** A copy of a document for checks (deleted content collected the same way). */
export function scratchCopy(doc: Y.Doc): Y.Doc {
  const d = new Y.Doc({ gc: doc.gc });
  Y.applyUpdate(d, Y.encodeStateAsUpdate(doc));
  return d;
}
