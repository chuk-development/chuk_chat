import type * as Y from 'yjs';
import type { Awareness } from 'y-protocols/awareness';

// ---- Contract from office/ARCHITECTURE.md -------------------------------

export interface OfficeUser { id: string; name: string; color: string }

export interface EditorProps {
  doc: Y.Doc;
  awareness: Awareness;
  user: OfficeUser;
  readOnly?: boolean;
  mode?: 'edit' | 'suggest' | 'view';
  onReady?: (api: EditorApi) => void;
}

export interface EditorApi {
  run(command: string, args?: unknown): void;
  getState(): Record<string, unknown>;
  subscribe(listener: () => void): () => void;
  importFile(data: ArrayBuffer, format: string): Promise<void>;
  exportFile(format: string): Promise<Blob>;
  ai: OfficeToolset;
  getStatus(): Record<string, string | number>;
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
}

/** A rectangle by stable ids (corners). */
export interface IdRange { r0: string; c0: string; r1: string; c1: string }

export type CfRule =
  | { id: string; range: IdRange; kind: 'scale'; min: string; mid?: string; max: string; priority: number }
  | { id: string; range: IdRange; kind: 'cellIs'; op: 'gt' | 'lt' | 'ge' | 'le' | 'eq' | 'ne' | 'between' | 'notBetween'; a: number; b?: number; style: CellStyle; priority: number }
  | { id: string; range: IdRange; kind: 'text'; op: 'contains' | 'notContains' | 'begins' | 'ends'; value: string; style: CellStyle; priority: number }
  | { id: string; range: IdRange; kind: 'dataBar'; color: string; priority: number };

export interface ValidationRule {
  id: string;
  range: IdRange;
  kind: 'list' | 'number';
  items?: string[];
  /** List from a range of cells (ids). */
  source?: { sheet: string; range: IdRange };
  min?: number;
  max?: number;
  strict: boolean;
}

export interface FilterCriteria { hidden?: string[]; op?: 'gt' | 'lt' | 'eq' | 'contains'; value?: string | number }

export type ChartType = 'bar' | 'column' | 'line' | 'pie' | 'scatter';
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
}

export interface SheetMeta {
  name: string;
  color?: string;
  frozenRows?: number;
  frozenCols?: number;
}
