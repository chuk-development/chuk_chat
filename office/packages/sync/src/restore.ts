import * as Y from 'yjs';

/**
 * Returns a Yjs update that, applied to `current`, makes its content equal to
 * `versionState` again. It is a normal forward change: the history stays, and
 * other clients receive the restore like any edit.
 *
 * Method: rebuild the old state in a scratch doc, apply everything that came
 * after it with a tracked origin, then undo exactly that with an UndoManager.
 */
export function revertToVersionUpdate(current: Y.Doc, versionState: Uint8Array): Uint8Array {
  const scratch = new Y.Doc();
  // Define the root types with the same constructors the live doc uses, so the
  // undo scope also covers roots created after the version.
  for (const [name, type] of current.share) {
    const ctor = type.constructor as typeof Y.AbstractType;
    scratch.get(name, ctor === Y.AbstractType ? undefined : (ctor as never));
  }
  Y.applyUpdate(scratch, versionState);
  const origin = Symbol('after-version');
  const scope = [...scratch.share.values()];
  const um = new Y.UndoManager(scope, { trackedOrigins: new Set([origin]), captureTimeout: 0 });
  const after = Y.encodeStateAsUpdate(current, Y.encodeStateVector(scratch));
  Y.applyUpdate(scratch, after, origin);
  um.undo();
  const revert = Y.encodeStateAsUpdate(scratch, Y.encodeStateVector(current));
  um.destroy();
  scratch.destroy();
  return revert;
}

/** Loads a version state into a fresh, standalone Y.Doc (for preview). */
export function docFromState(state: Uint8Array): Y.Doc {
  const d = new Y.Doc();
  Y.applyUpdate(d, state);
  return d;
}
