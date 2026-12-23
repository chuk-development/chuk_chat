/** @office/sheets: spreadsheet editor for Chuk Office. */
export { SheetsEditor, type SheetsEditorProps } from './ui/SheetsEditor';
export { SheetsController, UserOrigin } from './ui/controller';
export { Workbook } from './model/workbook';
export { SheetOps } from './model/ops';
export { CalcEngine } from './engine/engine';
export { initEngine } from './engine/init';
export { createSheetsToolset, AiOrigin, SHEET_TOOLS, NUMBER_FORMATS } from './ai/toolset';
export { importXlsx, exportXlsx } from './io/xlsx';
export { importCsv, toCsv, importOds, exportOds } from './io/csv-ods';
export { loadWorkbookData, collectWorkbookData } from './io/data';
export * from './model/types';
export * from './model/a1';
export { translate, findRefs, FUNCTIONS } from './model/formula';

// ---- round 2 ----
export { SheetOps as Ops, parseMentions, CELL_STYLES, normalizeUrl, splitText, type SheetComment } from './model/ops';
export { computePivot, AGG_LABEL } from './model/pivot';
export { FUNCTIONS_DE, CATEGORY_DE, CATEGORY_COMMANDS, germanHelp } from './engine/functions-de';
export { formatCodeToEn, formatCodeToDe } from './model/formula';
export { decodeCsv, detectSeparator } from './io/csv-ods';
export { printHtml, printLayout } from './ui/print';
export { PROBE_SHEET, type SpillInfo, type VirtualCell } from './engine/engine';
import * as Y from 'yjs';
import { Workbook as WB } from './model/workbook';
import { SheetOps as SO, type SheetComment as SC } from './model/ops';
/** All comment threads of a Sheets document (like listComments of @office/docs), without an editor. */
export function listComments(doc: Y.Doc): SC[] {
  const wb = new WB(doc);
  try { return new SO(wb, null as never).listComments(); } finally { wb.destroy(); }
}
export { runImport } from './io/importRunner';
export { guardCsvField } from './io/csv-ods';
export { isDangerousFormula } from './io/guard';
export { ImportLimitError, DEFAULT_LIMITS, safeLinkUrl, sanitizeSvg } from './security';
