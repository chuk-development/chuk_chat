/**
 * The grid: a canvas for the cells (drawn by render.ts), a transparent
 * scroll box on top for native scrolling and mouse input, a textarea that
 * takes the keyboard (and becomes the cell editor), the chart layer and
 * popups.
 */
import { useCallback, useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { normRange, type RangePos } from '../model/a1';
import type { SheetsController } from './controller';
import { drawGrid, HEAD_H, labelTimer, readTheme, type Theme } from './render';
import { FormulaText } from './FormulaText';
import { ChartLayer } from './Charts';
import { CompletionPopup } from './Completion';
import { ContextMenu, FilterMenu, ValidationMenu } from './Menus';

type Hit =
  | { kind: 'corner' }
  | { kind: 'col'; col: number }
  | { kind: 'row'; row: number }
  | { kind: 'colResize'; col: number }
  | { kind: 'rowResize'; row: number }
  | { kind: 'cell'; row: number; col: number }
  | { kind: 'fill' }
  | { kind: 'filterBtn'; col: number }
  | { kind: 'dvArrow' };

type Drag =
  | { kind: 'cells' }
  | { kind: 'cols'; anchor: number }
  | { kind: 'rows'; anchor: number }
  | { kind: 'colResize'; col: number; start: number; size: number }
  | { kind: 'rowResize'; row: number; start: number; size: number }
  | { kind: 'fill'; target: RangePos | null }
  | { kind: 'point'; anchor: { row: number; col: number } };

export function Grid({ ctl }: { ctl: SheetsController }) {
  const version = useSyncExternalStore(ctl.subscribe, ctl.getVersion);
  const wrapRef = useRef<HTMLDivElement>(null);
  const scrollRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const inputRef = useRef<HTMLTextAreaElement>(null);
  const themeRef = useRef<Theme | null>(null);
  const rafRef = useRef(0);
  const labelTimeout = useRef<ReturnType<typeof setTimeout>>(undefined);
  const dragRef = useRef<Drag | null>(null);
  const lastMouse = useRef({ x: 0, y: 0 });
  const autoScroll = useRef<ReturnType<typeof setInterval> | null>(null);
  const [size, setSize] = useState({ w: 800, h: 600 });
  const [scrollTick, setScrollTick] = useState(0);
  const [fillPreview, setFillPreview] = useState<RangePos | null>(null);
  const [resizeGuide, setResizeGuide] = useState<{ kind: 'col' | 'row'; pos: number } | null>(null);
  const [cursor, setCursor] = useState('cell');
  const composing = useRef(false);

  const scrollPos = () => ({ x: scrollRef.current?.scrollLeft ?? 0, y: scrollRef.current?.scrollTop ?? 0 });

  const draw = useCallback(() => {
    const canvas = canvasRef.current, wrap = wrapRef.current;
    if (!canvas || !wrap) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    themeRef.current ??= readTheme(wrap);
    const dpr = window.devicePixelRatio || 1;
    const w = wrap.clientWidth, h = wrap.clientHeight;
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
      canvas.style.width = w + 'px';
      canvas.style.height = h + 'px';
    }
    const s = scrollPos();
    const ms = drawGrid(ctx, ctl, { w, h, dpr, scrollX: s.x, scrollY: s.y, theme: themeRef.current, fillPreview: dragRef.current?.kind === 'fill' ? dragRef.current.target : fillPreview, resizeGuide });
    (window as unknown as { __sheetsDrawMs?: number[] }).__sheetsDrawMs?.push(ms);
    if (labelTimer.next !== Infinity) {
      clearTimeout(labelTimeout.current);
      labelTimeout.current = setTimeout(() => schedule(), labelTimer.next + 50);
    }
  }, [ctl, fillPreview, resizeGuide]);

  // eslint-disable-next-line prefer-const
  let schedule: () => void;
  schedule = useCallback(() => {
    if (rafRef.current) return;
    rafRef.current = requestAnimationFrame(() => { rafRef.current = 0; draw(); });
  }, [draw]);

  useEffect(() => { schedule(); }, [version, size, schedule]);
  useEffect(() => () => { cancelAnimationFrame(rafRef.current); rafRef.current = 0; }, []);
  useEffect(() => {
    // Redraw when the web font arrives.
    document.fonts?.ready.then(() => schedule());
  }, [schedule]);

  useLayoutEffect(() => {
    const wrap = wrapRef.current;
    if (!wrap) return;
    const ro = new ResizeObserver(() => {
      setSize({ w: wrap.clientWidth, h: wrap.clientHeight });
      ctl.viewport = { w: wrap.clientWidth, h: wrap.clientHeight };
    });
    ro.observe(wrap);
    return () => ro.disconnect();
  }, [ctl]);

  // Theme changes (dark mode class on an ancestor) → re-read tokens.
  useEffect(() => {
    const mo = new MutationObserver(() => { themeRef.current = null; schedule(); });
    mo.observe(document.documentElement, { attributes: true, attributeFilter: ['class', 'style'] });
    return () => mo.disconnect();
  }, [schedule]);

  // Apply scroll requests from the controller (keyboard navigation) and sheet switches.
  const lastSid = useRef(ctl.sid);
  useLayoutEffect(() => {
    const el = scrollRef.current;
    if (!el) return;
    if (lastSid.current !== ctl.sid) {
      lastSid.current = ctl.sid;
      const s = ctl.scroll.get(ctl.sid) ?? { x: 0, y: 0 };
      el.scrollLeft = s.x; el.scrollTop = s.y;
    }
    if (ctl.scrollRequest) {
      if (ctl.scrollRequest.x !== undefined) el.scrollLeft = ctl.scrollRequest.x;
      if (ctl.scrollRequest.y !== undefined) el.scrollTop = ctl.scrollRequest.y;
      ctl.scrollRequest = null;
    }
  });

  // Focus the keyboard sink when asked.
  useEffect(() => {
    const el = inputRef.current;
    if (!el) return;
    const active = document.activeElement;
    const insideOther = active && active !== el && active !== document.body && wrapRef.current?.closest('[data-sheets-editor]')?.contains(active) && active.tagName !== 'CANVAS';
    if (!insideOther || ctl.focusRequest) el.focus({ preventScroll: true });
  }, [ctl.focusRequest, ctl]);
  useEffect(() => { inputRef.current?.focus({ preventScroll: true }); }, []);

  // Keep the caret where the controller says (after pointing or completion).
  useLayoutEffect(() => {
    const el = inputRef.current;
    const e = ctl.edit;
    if (!el || !e || document.activeElement !== el) return;
    if (el.selectionStart !== e.caret || el.selectionEnd !== e.caret) el.setSelectionRange(e.caret, e.caret);
  });

  const chartLayerRef = useRef<HTMLDivElement>(null);
  const onScroll = () => {
    const s = scrollPos();
    ctl.scroll.set(ctl.sid, s);
    schedule();
    // No React render per scroll frame: move the chart layer directly,
    // re-render only when the cell editor or a menu must follow.
    if (chartLayerRef.current) chartLayerRef.current.style.transform = `translate(${-s.x}px, ${-s.y}px)`;
    if (ctl.edit || ctl.menu) setScrollTick((t) => t + 1);
  };

  // ---- geometry ---------------------------------------------------------------
  const geo = () => {
    const { rows, cols } = ctl.layout();
    const fz = ctl.frozen();
    const headW = ctl.headerWidth();
    const s = scrollPos();
    const fw = cols.pos(fz.cols), fh = rows.pos(fz.rows);
    const colAt = (x: number) => (fz.cols && x < headW + fw ? cols.indexAt(x - headW) : cols.indexAt(x - headW + s.x));
    const rowAt = (y: number) => (fz.rows && y < HEAD_H + fh ? rows.indexAt(y - HEAD_H) : rows.indexAt(y - HEAD_H + s.y));
    const X = (c: number) => headW + cols.pos(c) - (c < fz.cols ? 0 : s.x);
    const Y = (r: number) => HEAD_H + rows.pos(r) - (r < fz.rows ? 0 : s.y);
    return { rows, cols, fz, headW, s, colAt, rowAt, X, Y };
  };

  const hitTest = (x: number, y: number): Hit => {
    const g = geo();
    if (y < HEAD_H && x < g.headW) return { kind: 'corner' };
    if (y < HEAD_H) {
      const c = g.colAt(x);
      const right = g.X(c) + g.cols.size(c);
      if (Math.abs(x - right) <= 4) return { kind: 'colResize', col: c };
      if (Math.abs(x - g.X(c)) <= 3 && c > 0) return { kind: 'colResize', col: g.cols.step(c, -1) };
      return { kind: 'col', col: c };
    }
    if (x < g.headW) {
      const r = g.rowAt(y);
      const bottom = g.Y(r) + g.rows.size(r);
      if (Math.abs(y - bottom) <= 3) return { kind: 'rowResize', row: r };
      if (Math.abs(y - g.Y(r)) <= 2 && r > 0) return { kind: 'rowResize', row: g.rows.step(r, -1) };
      return { kind: 'row', row: r };
    }
    // fill handle
    if (!ctl.edit && ctl.sel.ranges.length === 1) {
      const r = ctl.range;
      const hx = g.X(r.c1 + 1) - 1, hy = g.Y(r.r1 + 1) - 1;
      if (Math.abs(x - hx) <= 5 && Math.abs(y - hy) <= 5) return { kind: 'fill' };
    }
    const row = g.rowAt(y), col = g.colAt(x);
    // filter button
    const filt = ctl.ops.filterRange(ctl.sid);
    if (filt && row === filt.r0 && col >= filt.c0 && col <= filt.c1) {
      const bx = g.X(col + 1) - 20;
      if (x >= bx && x <= bx + 16) return { kind: 'filterBtn', col };
    }
    const a = ctl.sel.active;
    const dv = ctl.ops.validationAt(ctl.sid, a.row, a.col);
    if (dv?.kind === 'list' && !ctl.edit) {
      const ax = g.X(a.col + 1) + 2;
      if (x >= ax && x <= ax + 17 && y >= g.Y(a.row) && y <= g.Y(a.row + 1)) return { kind: 'dvArrow' };
    }
    return { kind: 'cell', row, col };
  };

  const localXY = (e: { clientX: number; clientY: number }) => {
    const r = wrapRef.current!.getBoundingClientRect();
    return { x: e.clientX - r.left, y: e.clientY - r.top };
  };

  // ---- mouse ------------------------------------------------------------------
  const onMouseDown = (e: React.MouseEvent) => {
    if (e.button !== 0) return;
    const { x, y } = localXY(e);
    // clicks on the scrollbar
    const el = scrollRef.current!;
    if (x > el.clientWidth || y > el.clientHeight) return;
    const hit = hitTest(x, y);
    ctl.menu = null;
    lastMouse.current = { x, y };
    if (ctl.edit && hit.kind === 'cell' && ctl.canPoint()) {
      e.preventDefault();
      ctl.pointAt({ row: hit.row, col: hit.col }, { row: hit.row, col: hit.col });
      dragRef.current = { kind: 'point', anchor: { row: hit.row, col: hit.col } };
      startDrag();
      return;
    }
    if (ctl.edit) {
      if (!ctl.commitEdit('none')) { e.preventDefault(); return; }
    }
    e.preventDefault();
    inputRef.current?.focus({ preventScroll: true });
    switch (hit.kind) {
      case 'corner': ctl.selectAll(); break;
      case 'col': ctl.selectCols(hit.col, hit.col, { add: e.ctrlKey || e.metaKey, extend: e.shiftKey }); dragRef.current = { kind: 'cols', anchor: e.shiftKey ? ctl.sel.anchor.col : hit.col }; break;
      case 'row': ctl.selectRows(hit.row, hit.row, { add: e.ctrlKey || e.metaKey, extend: e.shiftKey }); dragRef.current = { kind: 'rows', anchor: e.shiftKey ? ctl.sel.anchor.row : hit.row }; break;
      case 'colResize': { const g = geo(); dragRef.current = { kind: 'colResize', col: hit.col, start: x, size: g.cols.size(hit.col) }; setResizeGuide({ kind: 'col', pos: x }); break; }
      case 'rowResize': { const g = geo(); dragRef.current = { kind: 'rowResize', row: hit.row, start: y, size: g.rows.size(hit.row) }; setResizeGuide({ kind: 'row', pos: y }); break; }
      case 'fill': dragRef.current = { kind: 'fill', target: null }; break;
      case 'filterBtn': ctl.menu = { kind: 'filter', x: x - 200, y: HEAD_H + 4 + (geo().Y(ctl.ops.filterRange(ctl.sid)!.r0 + 1) - HEAD_H), col: hit.col }; ctl.emit(); return;
      case 'dvArrow': openValidation(); return;
      case 'cell':
        ctl.selectCell(hit.row, hit.col, { extend: e.shiftKey, add: e.ctrlKey || e.metaKey });
        dragRef.current = { kind: 'cells' };
        break;
    }
    startDrag();
  };

  const openValidation = () => {
    const g = geo();
    const a = ctl.sel.active;
    ctl.menu = { kind: 'validation', x: g.X(a.col), y: g.Y(a.row + 1), row: a.row, col: a.col };
    ctl.emit();
  };

  const startDrag = () => {
    window.addEventListener('mousemove', onDragMove);
    window.addEventListener('mouseup', onDragEnd, { once: true });
    autoScroll.current = setInterval(() => {
      const el = scrollRef.current;
      const d = dragRef.current;
      if (!el || !d || d.kind === 'colResize' || d.kind === 'rowResize') return;
      const { x, y } = lastMouse.current;
      let dx = 0, dy = 0;
      if (x > el.clientWidth - 8) dx = 30; else if (x < ctl.headerWidth() && d.kind !== 'rows') dx = -30;
      if (y > el.clientHeight - 8) dy = 30; else if (y < HEAD_H && d.kind !== 'cols') dy = -30;
      if (dx || dy) { el.scrollLeft += dx; el.scrollTop += dy; dragTo(x, y); }
    }, 50);
  };

  const dragTo = (x: number, y: number) => {
    const d = dragRef.current;
    if (!d) return;
    const g = geo();
    const row = g.rowAt(Math.max(HEAD_H, y)), col = g.colAt(Math.max(g.headW, x));
    switch (d.kind) {
      case 'cells': ctl.selectCell(row, col, { extend: true }); break;
      case 'cols': ctl.selectCols(d.anchor, col); ctl.sel.anchor = { row: 0, col: d.anchor }; break;
      case 'rows': ctl.selectRows(d.anchor, row); ctl.sel.anchor = { row: d.anchor, col: 0 }; break;
      case 'point': ctl.pointAt(d.anchor, { row, col }); break;
      case 'colResize': setResizeGuide({ kind: 'col', pos: Math.max(x, d.start - d.size + 8) }); break;
      case 'rowResize': setResizeGuide({ kind: 'row', pos: Math.max(y, d.start - d.size + 8) }); break;
      case 'fill': {
        const r = ctl.range;
        let t: RangePos | null = null;
        const below = row > r.r1 ? row - r.r1 : row < r.r0 ? r.r0 - row : 0;
        const beside = col > r.c1 ? col - r.c1 : col < r.c0 ? r.c0 - col : 0;
        if (below >= beside && below > 0) t = row > r.r1 ? { ...r, r1: row } : { ...r, r0: row };
        else if (beside > 0) t = col > r.c1 ? { ...r, c1: col } : { ...r, c0: col };
        d.target = t ? normRange(t) : null;
        setFillPreview(d.target);
        schedule();
        break;
      }
    }
  };

  const onDragMove = (e: MouseEvent) => {
    const { x, y } = localXY(e);
    lastMouse.current = { x, y };
    dragTo(x, y);
  };

  const onDragEnd = () => {
    window.removeEventListener('mousemove', onDragMove);
    if (autoScroll.current) clearInterval(autoScroll.current);
    const d = dragRef.current;
    dragRef.current = null;
    if (!d) return;
    if (d.kind === 'colResize') {
      const pos = resizeGuideRef.current?.pos ?? d.start;
      const w = Math.max(8, d.size + pos - d.start);
      const r = ctl.range;
      const whole = r.r0 === 0 && r.r1 === ctl.wb.rowCount(ctl.sid) - 1 && d.col >= r.c0 && d.col <= r.c1;
      ctl.ops.setSize(ctl.sid, 'col', whole ? r.c0 : d.col, whole ? r.c1 : d.col, w, ctl.origin);
      setResizeGuide(null);
    } else if (d.kind === 'rowResize') {
      const pos = resizeGuideRef.current?.pos ?? d.start;
      const h = Math.max(8, d.size + pos - d.start);
      const r = ctl.range;
      const whole = r.c0 === 0 && r.c1 === ctl.wb.colCount(ctl.sid) - 1 && d.row >= r.r0 && d.row <= r.r1;
      ctl.ops.setSize(ctl.sid, 'row', whole ? r.r0 : d.row, whole ? r.r1 : d.row, h, ctl.origin);
      setResizeGuide(null);
    } else if (d.kind === 'fill') {
      if (d.target) ctl.fillTo(d.target);
      setFillPreview(null);
    }
    if (d.kind !== 'point') inputRef.current?.focus({ preventScroll: true });
  };

  const resizeGuideRef = useRef(resizeGuide);
  resizeGuideRef.current = resizeGuide;

  const onMouseMove = (e: React.MouseEvent) => {
    if (dragRef.current) return;
    const { x, y } = localXY(e);
    const hit = hitTest(x, y);
    const c = hit.kind === 'colResize' ? 'col-resize' : hit.kind === 'rowResize' ? 'row-resize' : hit.kind === 'fill' ? 'crosshair'
      : hit.kind === 'col' ? 's-resize' : hit.kind === 'row' ? 'e-resize' : hit.kind === 'filterBtn' || hit.kind === 'dvArrow' ? 'pointer' : 'cell';
    if (c !== cursor) setCursor(c);
  };

  const onDoubleClick = (e: React.MouseEvent) => {
    const { x, y } = localXY(e);
    const hit = hitTest(x, y);
    if (hit.kind === 'colResize') { ctl.autofit(hit.col, hit.col); return; }
    if (hit.kind === 'cell' && !ctl.readOnly) {
      ctl.beginEdit('edit');
      requestAnimationFrame(() => inputRef.current?.focus({ preventScroll: true }));
    }
  };

  const onContextMenu = (e: React.MouseEvent) => {
    e.preventDefault();
    const { x, y } = localXY(e);
    const hit = hitTest(x, y);
    if (ctl.edit) ctl.commitEdit('none');
    const inSel = (row: number, col: number) => ctl.sel.ranges.some((r) => row >= r.r0 && row <= r.r1 && col >= r.c0 && col <= r.c1);
    let target: 'cell' | 'row' | 'col' = 'cell';
    if (hit.kind === 'cell' && !inSel(hit.row, hit.col)) ctl.selectCell(hit.row, hit.col);
    if (hit.kind === 'col') { target = 'col'; if (!inSel(0, hit.col) || ctl.range.r1 - ctl.range.r0 < ctl.wb.rowCount(ctl.sid) - 1) ctl.selectCols(hit.col, hit.col); }
    if (hit.kind === 'row') { target = 'row'; if (!inSel(hit.row, 0) || ctl.range.c1 - ctl.range.c0 < ctl.wb.colCount(ctl.sid) - 1) ctl.selectRows(hit.row, hit.row); }
    ctl.menu = { kind: 'context', x, y, target };
    ctl.emit();
  };

  // ---- keyboard ---------------------------------------------------------------
  const onKeyDown = (e: React.KeyboardEvent<HTMLTextAreaElement>) => {
    if (composing.current || e.nativeEvent.isComposing) return;
    const mod = e.ctrlKey || e.metaKey;
    const k = e.key;
    const edit = ctl.edit;
    if (edit) {
      const comp = ctl.completion;
      if (comp?.kind === 'list') {
        if (k === 'ArrowDown') { e.preventDefault(); ctl.completionMove(1); return; }
        if (k === 'ArrowUp') { e.preventDefault(); ctl.completionMove(-1); return; }
        if (k === 'Tab' || (k === 'Enter' && !e.altKey)) { e.preventDefault(); ctl.acceptCompletion(); return; }
        if (k === 'Escape') { e.preventDefault(); ctl.completion = null; ctl.emit(); return; }
      }
      if (k === 'Enter' && e.altKey) {
        e.preventDefault();
        const el = e.currentTarget;
        const s = el.selectionStart, t = edit.text;
        ctl.setEditText(t.slice(0, s) + '\n' + t.slice(el.selectionEnd), s + 1);
        return;
      }
      if (k === 'Enter') { e.preventDefault(); ctl.commitEdit(e.shiftKey ? 'up' : 'down', { all: mod }); return; }
      if (k === 'Tab') { e.preventDefault(); ctl.commitEdit(e.shiftKey ? 'left' : 'right'); return; }
      if (k === 'Escape') { e.preventDefault(); ctl.cancelEdit(); return; }
      if (k === 'F2') { e.preventDefault(); ctl.edit = { ...edit, mode: edit.mode === 'enter' ? 'edit' : 'enter' }; ctl.emit(); return; }
      if (k === 'F4' && edit.text.startsWith('=')) {
        e.preventDefault();
        try {
          const [text, a] = ctl.engine.model.cycleReference(edit.text, e.currentTarget.selectionStart, e.currentTarget.selectionEnd);
          ctl.setEditText(text, a);
        } catch { /* not on a reference */ }
        return;
      }
      if (edit.mode === 'enter' && k.startsWith('Arrow')) {
        const [dr, dc] = k === 'ArrowDown' ? [1, 0] : k === 'ArrowUp' ? [-1, 0] : k === 'ArrowLeft' ? [0, -1] : [0, 1];
        e.preventDefault();
        if (ctl.pointMove(dr, dc, e.shiftKey)) return;
        ctl.commitEdit('none');
        ctl.move(dr, dc);
        return;
      }
      return; // normal text editing
    }
    // ---- not editing ----
    if (mod && !e.altKey) {
      const lower = k.toLowerCase();
      const cmd: Record<string, string> = { z: 'undo', y: 'redo', b: 'bold', i: 'italic', u: 'underline', a: 'selectAll', f: 'find', h: 'replace', d: 'fillDown', r: 'fillRight', '5': 'strike' };
      if (lower === 'z' && e.shiftKey) { e.preventDefault(); safeRun('redo'); return; }
      if (cmd[lower]) { e.preventDefault(); safeRun(cmd[lower]); return; }
      if (k === ' ') { e.preventDefault(); ctl.selectCols(ctl.range.c0, ctl.range.c1); return; }
      if (k === 'Home') { e.preventDefault(); ctl.selectCell(0, 0); ctl.ensureVisible(0, 0); return; }
      if (k === 'End') {
        e.preventDefault();
        const u = ctl.wb.usedRange(ctl.sid);
        if (u) { ctl.selectCell(u.r1, u.c1); ctl.ensureVisible(u.r1, u.c1); }
        return;
      }
    }
    if (k === ' ' && e.shiftKey) { e.preventDefault(); ctl.selectRows(ctl.range.r0, ctl.range.r1); return; }
    switch (k) {
      case 'ArrowDown': case 'ArrowUp': case 'ArrowLeft': case 'ArrowRight': {
        e.preventDefault();
        if (k === 'ArrowDown' && e.altKey) { openValidation(); return; }
        const [dr, dc] = k === 'ArrowDown' ? [1, 0] : k === 'ArrowUp' ? [-1, 0] : k === 'ArrowLeft' ? [0, -1] : [0, 1];
        ctl.move(dr, dc, { extend: e.shiftKey, jump: mod });
        return;
      }
      case 'Tab': e.preventDefault(); ctl.advance(0, e.shiftKey ? -1 : 1); return;
      case 'Enter': e.preventDefault(); ctl.advance(e.shiftKey ? -1 : 1, 0); return;
      case 'Home': e.preventDefault(); ctl.selectCell(ctl.sel.active.row, 0); ctl.ensureVisible(ctl.sel.active.row, 0); return;
      case 'PageDown': case 'PageUp': {
        e.preventDefault();
        const n = Math.max(1, Math.floor((ctl.viewport.h - HEAD_H) / 24) - 1);
        ctl.move(k === 'PageDown' ? n : -n, 0, { extend: e.shiftKey });
        return;
      }
      case 'F2': e.preventDefault(); ctl.beginEdit('edit'); return;
      case 'Delete': e.preventDefault(); if (ctl.selectedChart) safeRun('deleteChart'); else safeRun('clear'); return;
      case 'Backspace': e.preventDefault(); if (!ctl.readOnly) ctl.beginEdit('enter', ''); return;
      case 'Escape': e.preventDefault(); safeRun('escape'); return;
    }
  };

  const safeRun = (c: string, a?: unknown) => {
    try { ctl.run(c, a); } catch (err) { ctl.flash((err as Error).message, 'error'); }
  };

  const onInput = (e: React.ChangeEvent<HTMLTextAreaElement>) => {
    const el = e.currentTarget;
    if (!ctl.edit) {
      // A stray Enter from another field (rename, name box) is not input.
      if (ctl.readOnly || el.value === '\n' || el.value === '\r\n') { el.value = ''; return; }
      ctl.beginEdit('enter', el.value);
    } else ctl.setEditText(el.value, el.selectionStart, 'cell');
  };

  const onSelect = (e: React.SyntheticEvent<HTMLTextAreaElement>) => {
    const el = e.currentTarget;
    if (ctl.edit && el.selectionStart !== ctl.edit.caret && document.activeElement === el) ctl.setEditCaret(el.selectionStart);
  };

  const onCopy = (e: React.ClipboardEvent) => {
    if (ctl.edit) return;
    e.preventDefault();
    const { text, html } = ctl.copySelection(false);
    e.clipboardData.setData('text/plain', text);
    e.clipboardData.setData('text/html', html);
  };
  const onCut = (e: React.ClipboardEvent) => {
    if (ctl.edit) return;
    e.preventDefault();
    if (ctl.readOnly) return;
    const { text, html } = ctl.copySelection(true);
    e.clipboardData.setData('text/plain', text);
    e.clipboardData.setData('text/html', html);
  };
  const onPaste = (e: React.ClipboardEvent) => {
    if (ctl.edit) return;
    e.preventDefault();
    try { ctl.pasteData(e.clipboardData.getData('text/plain'), e.clipboardData.getData('text/html') || undefined); }
    catch (err) { ctl.flash((err as Error).message, 'error'); }
  };

  // ---- editor geometry --------------------------------------------------------
  void scrollTick;
  const g = geo();
  const edit = ctl.edit;
  let editorBox: { x: number; y: number; w: number; h: number } | null = null;
  const a = edit ? { row: edit.row, col: edit.col } : ctl.sel.active;
  {
    const m = ctl.mergeAt(a.row, a.col, edit?.sid ?? ctl.sid) ?? { r0: a.row, c0: a.col, r1: a.row, c1: a.col };
    editorBox = { x: g.X(m.c0) - 1, y: g.Y(m.r0) - 1, w: g.cols.pos(m.c1 + 1) - g.cols.pos(m.c0) + 1, h: g.rows.pos(m.r1 + 1) - g.rows.pos(m.r0) + 1 };
  }
  const showEditor = !!edit && edit.sid === ctl.sid;
  const editStyle = showEditor ? ctl.wb.getStyle(ctl.sid, a.row, a.col) : {};
  const fontPx = Math.round(((editStyle.font?.sz ?? 11) * 13) / 11);
  const lines = edit ? edit.text.split('\n').length : 1;
  const textW = edit ? measureText(edit.text, fontPx) + 24 : 0;
  const maxW = Math.max(120, size.w - (editorBox?.x ?? 0) - 16);
  const edW = Math.min(maxW, Math.max(editorBox!.w, textW));
  const edH = Math.max(editorBox!.h, lines * Math.round(fontPx * 1.4) + 6);

  const { totalW, totalH } = { totalW: g.headW + g.cols.total, totalH: HEAD_H + g.rows.total };

  return (
    <div ref={wrapRef} className="relative min-h-0 flex-1 overflow-hidden bg-page select-none" data-grid="">
      <canvas ref={canvasRef} className="absolute top-0 left-0" data-grid-canvas="" />
      <div
        ref={scrollRef}
        className="absolute inset-0 overflow-auto"
        style={{ cursor }}
        onScroll={onScroll}
        onMouseDown={onMouseDown}
        onMouseMove={onMouseMove}
        onDoubleClick={onDoubleClick}
        onContextMenu={onContextMenu}
        data-grid-scroller=""
      >
        <div style={{ width: totalW, height: totalH }} />
      </div>
      <ChartLayer ctl={ctl} geo={g} innerRef={chartLayerRef} />
      <div
        className={showEditor ? 'absolute z-20 border-2 border-type bg-page shadow-sm' : 'pointer-events-none absolute z-0 opacity-0'}
        style={showEditor ? { left: editorBox!.x, top: editorBox!.y, width: edW, height: edH } : { left: editorBox!.x, top: editorBox!.y, width: 2, height: 2 }}
        data-cell-editor={showEditor ? '' : undefined}
      >
        {showEditor && (
          <div
            aria-hidden
            className="pointer-events-none absolute inset-0 overflow-hidden px-[5px] py-[2px] whitespace-pre-wrap text-page-foreground"
            style={{ fontSize: fontPx, lineHeight: `${Math.max(edH - 6, Math.round(fontPx * 1.4)) / lines}px`, fontWeight: editStyle.font?.b ? 600 : 400, fontFamily: 'var(--font-sans)' }}
          >
            <FormulaText text={edit!.text} />
          </div>
        )}
        <textarea
          ref={inputRef}
          aria-label="Zelle bearbeiten"
          data-grid-input=""
          spellCheck={false}
          autoComplete="off"
          value={edit && edit.sid === ctl.sid ? edit.text : ''}
          onChange={onInput}
          onKeyDown={onKeyDown}
          onSelect={onSelect}
          onCopy={onCopy}
          onCut={onCut}
          onPaste={onPaste}
          onCompositionStart={() => { composing.current = true; if (!ctl.edit && !ctl.readOnly) ctl.beginEdit('enter', ''); }}
          onCompositionEnd={(e) => { composing.current = false; ctl.setEditText(e.currentTarget.value, e.currentTarget.selectionStart, 'cell'); }}
          onFocus={() => { if (ctl.edit && ctl.edit.source !== 'cell') { ctl.edit = { ...ctl.edit, source: 'cell' }; } }}
          className="absolute inset-0 resize-none overflow-hidden border-0 bg-transparent px-[5px] py-[2px] text-transparent outline-none whitespace-pre-wrap"
          style={{ fontSize: fontPx, lineHeight: `${Math.max(edH - 6, Math.round(fontPx * 1.4)) / lines}px`, caretColor: '#09090b', fontWeight: editStyle.font?.b ? 600 : 400, fontFamily: 'var(--font-sans)' }}
        />
        {showEditor && ctl.completion && <CompletionPopup ctl={ctl} />}
      </div>
      {ctl.menu?.kind === 'context' && <ContextMenu ctl={ctl} x={ctl.menu.x} y={ctl.menu.y} target={ctl.menu.target} size={size} />}
      {ctl.menu?.kind === 'filter' && <FilterMenu ctl={ctl} x={Math.max(4, ctl.menu.x)} y={ctl.menu.y} col={ctl.menu.col} />}
      {ctl.menu?.kind === 'validation' && <ValidationMenu ctl={ctl} x={ctl.menu.x} y={ctl.menu.y} row={ctl.menu.row} col={ctl.menu.col} />}
    </div>
  );
}

let measureCtx: CanvasRenderingContext2D | null = null;
function measureText(t: string, px: number): number {
  measureCtx ??= document.createElement('canvas').getContext('2d');
  if (!measureCtx) return t.length * px * 0.6;
  measureCtx.font = `${px}px "Geist Variable", sans-serif`;
  return Math.max(...t.split('\n').map((l) => measureCtx!.measureText(l).width));
}
