/** Colored formula text (references in the colors of their grid boxes). */
import { findRefs } from '../model/formula';
import { REF_COLORS } from './controller';

export function FormulaText({ text }: { text: string }) {
  if (!text.startsWith('=')) return <>{text + '\u200b'}</>;
  const refs = findRefs(text, 'de');
  const parts: JSX.Element[] = [];
  let pos = 0;
  refs.forEach((r, i) => {
    if (r.start > pos) parts.push(<span key={'t' + i}>{text.slice(pos, r.start)}</span>);
    parts.push(<span key={'r' + i} style={{ color: REF_COLORS[i % REF_COLORS.length] }}>{text.slice(r.start, r.end)}</span>);
    pos = r.end;
  });
  parts.push(<span key="end">{text.slice(pos) + '\u200b'}</span>);
  return <>{parts}</>;
}

import type { JSX } from 'react';
