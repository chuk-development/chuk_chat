import type * as Y from 'yjs';
import type { Awareness } from 'y-protocols/awareness';

// ---- Contract from office/ARCHITECTURE.md -------------------------------

export interface OfficeUser { id: string; name: string; color: string }

export interface EditorProps {
  doc: Y.Doc;
  awareness: Awareness;
  user: OfficeUser;
  readOnly?: boolean;
  /**
   * edit: everything. suggest: comment-only (Sheets has no suggestion mode,
   * like Google Sheets: a "Kommentator" can comment but not change cells).
   * view: read only, no comments.
   */
  mode?: 'edit' | 'suggest' | 'view';
  onReady?: (api: EditorApi) => void;
  /**
   * Encrypted blob store (from @office/sync `opened.putBlob/blobUrl/getBlob`).
   * Images go there; without it they are stored as data URLs (demo, tests).
   */
  blobs?: BlobStore;
}

/** Contract extension: images and attachments through the encrypted blob store. */
export interface BlobStore {
  put(bytes: Uint8Array | ArrayBuffer | Blob, mime: string): Promise<string>;
  url(ref: string): Promise<string>;
  get(ref: string): Promise<Uint8Array>;
}

export interface EditorApi {
  run(command: string, args?: unknown): void;
  getState(): Record<string, unknown>;
  subscribe(listener: () => void): () => void;
  importFile(data: ArrayBuffer, format: string): Promise<void>;
  exportFile(format: string): Promise<Blob>;
  ai: OfficeToolset;
  getStatus(): Record<string, string | number>;
  /** Contract extension: cell comments for the app's comments pane (same shape as the app's CommentsApi). */
  comments?: SheetCommentsApi;
}

export interface CommentAuthor { id: string; name: string; color: string; ai?: boolean }

/** A thread as the comments pane sees it (same shape as office/app CommentThread). */
export interface PaneThread {
  id: string;
  /** "Blatt!B3" at the current position (follows inserts and sorts), "#BEZUG!" when the cell is gone. */
  anchor: string;
  author: CommentAuthor;
  text: string;
  createdAt: number;
  resolved: boolean;
  replies: { id: string; author: CommentAuthor; text: string; createdAt: number }[];
}

export interface SheetCommentsApi {
  list(): PaneThread[];
  subscribe(cb: () => void): () => void;
  /** New thread on the active cell (anchor "Blatt!B3" picks another cell). Returns the id. */
  add(anchor: string, text: string, author: CommentAuthor, createdAt?: number): string;
  reply(id: string, text: string, author: CommentAuthor): void;
  setResolved(id: string, resolved: boolean): void;
  remove(id: string): void;
  focus?(id: string): void;
}

export interface ToolDef { name: string; description: string; parameters: object }
export interface ToolResult { ok: boolean; result: string; image?: string }

export interface OfficeToolset {
  app: 'docs' | 'sheets' | 'slides';
  tools: ToolDef[];
  readView(options?: { range?: string; slide?: number }): string;
  /** `ctx`: contract extension (@office/ai), the AI run and call id. */
  execute(name: string, args: unknown, ctx?: { runId: string; toolCallId: string }): Promise<ToolResult>;
}

// ---- Sheets data ---------------------------------------------------------

/**
 * A stored cell. Literal strings are always text (never parsed again).
 * Formulas are English with id-encoded references (see formula.ts).
 */
export type CellValue = number | string | boolean | { f: string } | { e: string };

export type BorderStyle = 'thin' | 'medium' | 'thick' | 'dashed' | 'dotted' | 'double';
export interface BorderSide { style: BorderStyle; color?: string }

export interface CellStyle {
  numFmt?: string;
  font?: { b?: boolean; i?: boolean; u?: boolean; s?: boolean; sz?: number; color?: string; name?: string };
  fill?: string;
  align?: { h?: 'left' | 'center' | 'right'; v?: 'top' | 'middle' | 'bottom'; wrap?: boolean; indent?: number };
  border?: { t?: BorderSide; r?: BorderSide; b?: BorderSide; l?: BorderSide };
  /** Cell protection (Excel "Format > Schutz"): unlocked cells stay editable on a protected sheet. */
  protection?: { locked?: boolean; hidden?: boolean };
  /** Text rotation in degrees (-90..90). */
  rotate?: number;
}

/** A rectangle by stable ids (corners). */
export interface IdRange { r0: string; c0: string; r1: string; c1: string }

export type CfRule =
  | { id: string; range: IdRange; kind: 'scale'; min: string; mid?: string; max: string; priority: number }
  | { id: string; range: IdRange; kind: 'cellIs'; op: 'gt' | 'lt' | 'ge' | 'le' | 'eq' | 'ne' | 'between' | 'notBetween'; a: number; b?: number; style: CellStyle; priority: number }
  | { id: string; range: IdRange; kind: 'text'; op: 'contains' | 'notContains' | 'begins' | 'ends'; value: string; style: CellStyle; priority: number }
  | { id: string; range: IdRange; kind: 'dataBar'; color: string; priority: number };

export type ValidationKind = 'list' | 'number' | 'whole' | 'date' | 'textLength' | 'checkbox' | 'custom';
export type CompareOp = 'between' | 'notBetween' | 'eq' | 'ne' | 'gt' | 'lt' | 'ge' | 'le';

export interface ValidationRule {
  id: string;
  range: IdRange;
  kind: ValidationKind;
  items?: string[];
  /** List from a range of cells (ids). */
  source?: { sheet: string; range: IdRange };
  min?: number;
  max?: number;
  strict: boolean;
  /** Comparison for number, whole, date and textLength (default between min and max). */
  op?: CompareOp;
  /** List look: arrow (Excel), chip (Google, coloured), plain. */
  display?: 'arrow' | 'chip' | 'plain';
  /** Chip colour per list item. */
  colors?: Record<string, string>;
  /** Input message shown when the cell is selected. */
  prompt?: string;
  /** Own error text (strict) or warning text. */
  errorText?: string;
  /** custom: English formula that must be TRUE, refs relative to the first cell. */
  formula?: string;
}

export interface FilterCriteria { hidden?: string[]; op?: 'gt' | 'lt' | 'eq' | 'contains'; value?: string | number }

export type ChartType = 'bar' | 'column' | 'line' | 'pie' | 'scatter' | 'area' | 'doughnut' | 'combo';
export interface ChartSpec {
  id: string;
  type: ChartType;
  title?: string;
  /** Data range including the header row (series names) and the first column (categories). */
  range: IdRange;
  /** Sheet id of the data when it is not the chart's own sheet. */
  dataSheet?: string;
  /** Value columns as offsets from the first range column (default: all after the first). */
  series?: number[];
  /** Top-left anchor cell and offset in px; size in px. */
  anchor: { row: string; col: string; dx: number; dy: number };
  w: number;
  h: number;
  /** Axis titles (not pie/doughnut). */
  axisTitles?: { x?: string; y?: string; y2?: string };
  /** combo: type per series (default: first column, rest line). */
  seriesTypes?: ('column' | 'line' | 'area')[];
  /** Series indexes drawn on a secondary value axis (right). */
  secondary?: number[];
  stacked?: boolean;
  legend?: 'bottom' | 'right' | 'top' | 'none';
}

// ---- Round 2 objects (each in its own top-level map per sheet) -------------

/** A comment thread anchored to a cell by its stable row and column ids. */
export interface CommentCore {
  id: string;
  row: string;
  col: string;
  authorId: string;
  author: string;
  color: string;
  text: string;
  mentions: string[];
  createdAt: number;
}
export interface CommentReplyData { id: string; thread: string; authorId: string; author: string; color: string; text: string; mentions: string[]; createdAt: number }
export interface CommentStateData { resolved: boolean; resolvedBy: string | null; at: number }

/** Excel-style note (one per cell, no thread). */
export interface NoteData { text: string; authorId: string; author: string; createdAt: number }

export interface ImageSpec {
  id: string;
  /** Blob ref from the encrypted store, or a data URL (fallback). */
  src: string;
  mime: string;
  alt?: string;
  anchor: { row: string; col: string; dx: number; dy: number };
  w: number;
  h: number;
  /** Shapes are drawn from SVG text (insert.shape). */
  shape?: 'rect' | 'ellipse' | 'triangle' | 'arrow' | 'line';
}

export type PivotAgg = 'sum' | 'count' | 'average' | 'min' | 'max';
export interface PivotSpec {
  id: string;
  name?: string;
  /** Source table (first row = headers). */
  source: { sheet: string; range: IdRange };
  /** Top-left output cell on the pivot's sheet. */
  anchor: { row: string; col: string };
  /** Source column ids. */
  rows: string[];
  cols: string[];
  values: { col: string; agg: PivotAgg }[];
  filters: { col: string; hidden: string[] }[];
  /** Number format for value cells (from the first value column). */
  numFmt?: string;
  totals?: boolean;
}

/** A protected range (whole sheet when range is missing). Client-side only. */
export interface ProtectionRule {
  id: string;
  range?: IdRange;
  /** User ids that may edit (the owner always may). Empty = only the owner. */
  editors: string[];
  editorNames?: Record<string, string>;
  owner: string;
  ownerName: string;
  description?: string;
  /** Only warn before editing (Google "Warnung anzeigen"). */
  warnOnly?: boolean;
}

export interface PrintSetup {
  orientation?: 'portrait' | 'landscape';
  size?: 'A4' | 'A3' | 'A5' | 'Letter' | 'Legal';
  margins?: 'normal' | 'wide' | 'narrow';
  area?: IdRange;
  /** Rows repeated on every page (ids of first and last row). */
  titleRows?: { r0: string; r1: string };
  gridlines?: boolean;
  headings?: boolean;
  /** none = 100 %, width = fit all columns on one page, page = whole area on one page. */
  fit?: 'none' | 'width' | 'page';
  scale?: number;
}

/** A row or column group (outline). */
export interface GroupSpec { id: string; kind: 'row' | 'col'; a: string; b: string; collapsed?: boolean }

/** Alternating colours on a range (Google "Abwechselnde Farben"). */
export interface BandSpec { id: string; range: IdRange; header?: string; odd: string; even: string; headerRow?: boolean }

/** A sparkline drawn in a cell, from a data range. */
export interface SparklineSpec { type: 'line' | 'column' | 'winloss'; source: { sheet: string; range: IdRange }; color?: string }

export interface SheetMeta {
  name: string;
  color?: string;
  frozenRows?: number;
  frozenCols?: number;
}
