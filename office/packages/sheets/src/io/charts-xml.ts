/**
 * Charts in xlsx files (DrawingML). ExcelJS reads and writes no charts, so
 * this module adds them to the zip after ExcelJS wrote the workbook, and
 * reads them from a file before import.
 */
import type JSZipType from 'jszip';
import { colName, parseRange, quoteSheet, type RangePos } from '../model/a1';
import type { ChartType } from '../model/types';

export interface FileChart {
  /** Sheet the chart sits on. */
  sheet: string;
  /** Sheet the data comes from (default: sheet). */
  dataSheet?: string;
  /** Value columns as offsets from range.c0 (default: every column after the first). */
  series?: number[];
  type: ChartType;
  title?: string;
  range: RangePos;
  from: { row: number; col: number };
  to: { row: number; col: number };
}

/** A picture over the cells (xl/media + a drawing anchor). */
export interface FileImage { sheet: string; from: { row: number; col: number }; w: number; h: number; bytes: Uint8Array; ext: 'png' | 'jpeg' | 'gif'; alt?: string }

const EMU = 9525;
const REL_IMAGE = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/image';
const MIME: Record<string, string> = { png: 'image/png', jpeg: 'image/jpeg', jpg: 'image/jpeg', gif: 'image/gif' };

function picXml(im: FileImage, rid: string, id: number): string {
  return `<xdr:oneCellAnchor><xdr:from><xdr:col>${im.from.col}</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>${im.from.row}</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:ext cx="${Math.round(im.w * EMU)}" cy="${Math.round(im.h * EMU)}"/><xdr:pic><xdr:nvPicPr><xdr:cNvPr id="${id}" name="Bild ${id}" descr="${esc(im.alt ?? '')}"/><xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr></xdr:nvPicPr><xdr:blipFill><a:blip r:embed="${rid}"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill><xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="${Math.round(im.w * EMU)}" cy="${Math.round(im.h * EMU)}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic><xdr:clientData/></xdr:oneCellAnchor>`;
}

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const unesc = (s: string) => s.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&');

function absRef(sheet: string, r0: number, c0: number, r1: number, c1: number): string {
  return `${quoteSheet(sheet)}!$${colName(c0)}$${r0 + 1}:$${colName(c1)}$${r1 + 1}`;
}

function chartXml(c: FileChart): string {
  const r = c.range;
  const sheet = c.dataSheet ?? c.sheet;
  const series: string[] = [];
  const firstData = r.r0 + 1;
  const cat = absRef(sheet, firstData, r.c0, r.r1, r.c0);
  const cols = c.series ? c.series.map((o) => r.c0 + o) : Array.from({ length: r.c1 - r.c0 }, (_, k) => r.c0 + 1 + k);
  for (let i = 0; i < cols.length; i++) {
    const col = cols[i];
    const tx = `<c:tx><c:strRef><c:f>${esc(absRef(sheet, r.r0, col, r.r0, col).replace(/:.*$/, ''))}</c:f></c:strRef></c:tx>`;
    const val = absRef(sheet, firstData, col, r.r1, col);
    if (c.type === 'scatter') {
      series.push(`<c:ser><c:idx val="${i}"/><c:order val="${i}"/>${tx}<c:spPr><a:ln w="19050"><a:noFill/></a:ln></c:spPr><c:xVal><c:numRef><c:f>${esc(cat)}</c:f></c:numRef></c:xVal><c:yVal><c:numRef><c:f>${esc(val)}</c:f></c:numRef></c:yVal><c:smooth val="0"/></c:ser>`);
    } else {
      series.push(`<c:ser><c:idx val="${i}"/><c:order val="${i}"/>${tx}<c:cat><c:strRef><c:f>${esc(cat)}</c:f></c:strRef></c:cat><c:val><c:numRef><c:f>${esc(val)}</c:f></c:numRef></c:val>${c.type === 'line' ? '<c:smooth val="0"/>' : ''}</c:ser>`);
    }
  }
  const axes = '<c:axId val="111111111"/><c:axId val="222222222"/>';
  let plot = '';
  if (c.type === 'bar' || c.type === 'column') {
    plot = `<c:barChart><c:barDir val="${c.type === 'bar' ? 'bar' : 'col'}"/><c:grouping val="clustered"/><c:varyColors val="0"/>${series.join('')}<c:gapWidth val="150"/>${axes}</c:barChart>`;
  } else if (c.type === 'line') {
    plot = `<c:lineChart><c:grouping val="standard"/><c:varyColors val="0"/>${series.join('')}<c:marker val="1"/>${axes}</c:lineChart>`;
  } else if (c.type === 'pie') {
    plot = `<c:pieChart><c:varyColors val="1"/>${series.join('')}<c:firstSliceAng val="0"/></c:pieChart>`;
  } else {
    plot = `<c:scatterChart><c:scatterStyle val="lineMarker"/><c:varyColors val="0"/>${series.join('')}${axes}</c:scatterChart>`;
  }
  const catAx = c.type === 'scatter'
    ? '<c:valAx><c:axId val="111111111"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:delete val="0"/><c:axPos val="b"/><c:numFmt formatCode="General" sourceLinked="1"/><c:tickLblPos val="nextTo"/><c:crossAx val="222222222"/><c:crosses val="autoZero"/><c:crossBetween val="midCat"/></c:valAx>'
    : `<c:catAx><c:axId val="111111111"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:delete val="0"/><c:axPos val="${c.type === 'bar' ? 'l' : 'b'}"/><c:tickLblPos val="nextTo"/><c:crossAx val="222222222"/><c:crosses val="autoZero"/><c:auto val="1"/><c:lblAlgn val="ctr"/><c:lblOffset val="100"/></c:catAx>`;
  const valAx = `<c:valAx><c:axId val="222222222"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:delete val="0"/><c:axPos val="${c.type === 'bar' ? 'b' : 'l'}"/><c:majorGridlines/><c:numFmt formatCode="General" sourceLinked="1"/><c:tickLblPos val="nextTo"/><c:crossAx val="111111111"/><c:crosses val="autoZero"/><c:crossBetween val="between"/></c:valAx>`;
  const title = c.title
    ? `<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>${esc(c.title)}</a:t></a:r></a:p></c:rich></c:tx><c:overlay val="0"/></c:title><c:autoTitleDeleted val="0"/>`
    : '<c:autoTitleDeleted val="1"/>';
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><c:roundedCorners val="0"/><c:chart>${title}<c:plotArea><c:layout/>${plot}${c.type === 'pie' ? '' : catAx + valAx}</c:plotArea><c:legend><c:legendPos val="${c.type === 'pie' ? 'r' : 'b'}"/><c:overlay val="0"/></c:legend><c:plotVisOnly val="1"/></c:chart></c:chartSpace>`;
}

function drawingXml(anchors: { from: FileChart['from']; to: FileChart['to']; rid: string; id: number; name: string }[], pics = ''): string {
  const body = pics + anchors.map((a) => `<xdr:twoCellAnchor editAs="oneCell"><xdr:from><xdr:col>${a.from.col}</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>${a.from.row}</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:to><xdr:col>${a.to.col}</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>${a.to.row}</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to><xdr:graphicFrame macro=""><xdr:nvGraphicFramePr><xdr:cNvPr id="${a.id}" name="${esc(a.name)}"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr><xdr:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></xdr:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart"><c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" r:id="${a.rid}"/></a:graphicData></a:graphic></xdr:graphicFrame><xdr:clientData/></xdr:twoCellAnchor>`).join('');
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">${body}</xdr:wsDr>`;
}

const REL_DRAWING = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing';
const REL_CHART = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart';

async function sheetPaths(zip: JSZipType): Promise<Map<string, string>> {
  const wbXml = await zip.file('xl/workbook.xml')!.async('string');
  const rels = await zip.file('xl/_rels/workbook.xml.rels')!.async('string');
  const relMap = new Map<string, string>();
  for (const m of rels.matchAll(/<Relationship\b[^>]*>/g)) {
    const id = /Id="([^"]+)"/.exec(m[0])?.[1];
    const target = /Target="([^"]+)"/.exec(m[0])?.[1];
    if (id && target) relMap.set(id, target.startsWith('/') ? target.slice(1) : 'xl/' + target.replace(/^\.\//, ''));
  }
  const out = new Map<string, string>();
  for (const m of wbXml.matchAll(/<sheet\b[^>]*>/g)) {
    const name = unesc(/name="([^"]*)"/.exec(m[0])?.[1] ?? '');
    const rid = /r:id="([^"]+)"/.exec(m[0])?.[1] ?? /\bid="([^"]+)"/.exec(m[0])?.[1];
    if (rid && relMap.has(rid)) out.set(name, relMap.get(rid)!);
  }
  return out;
}

function relsPath(path: string): string {
  const i = path.lastIndexOf('/');
  return path.slice(0, i) + '/_rels/' + path.slice(i + 1) + '.rels';
}

function resolveTarget(base: string, target: string): string {
  if (target.startsWith('/')) return target.slice(1);
  const parts = base.split('/').slice(0, -1);
  for (const p of target.split('/')) {
    if (p === '..') parts.pop();
    else if (p !== '.') parts.push(p);
  }
  return parts.join('/');
}

/** Adds charts and pictures to an xlsx written by ExcelJS (one drawing part per sheet). */
export async function addChartsToXlsx(buf: ArrayBuffer | Uint8Array, charts: FileChart[], JSZip: typeof JSZipType, images: FileImage[] = []): Promise<Uint8Array> {
  const zip = await JSZip.loadAsync(buf);
  if (!charts.length && !images.length) return zip.generateAsync({ type: 'uint8array' });
  const paths = await sheetPaths(zip);
  let ct = await zip.file('[Content_Types].xml')!.async('string');
  let chartNo = 0, drawingNo = 0, mediaNo = 0;
  while (zip.file(`xl/drawings/drawing${drawingNo + 1}.xml`)) drawingNo++;
  const bySheet = new Map<string, { charts: FileChart[]; images: FileImage[] }>();
  const get = (sheet: string) => { let g = bySheet.get(sheet); if (!g) { g = { charts: [], images: [] }; bySheet.set(sheet, g); } return g; };
  for (const c of charts) get(c.sheet).charts.push(c);
  for (const im of images) get(im.sheet).images.push(im);
  for (const [sheet, { charts: list, images: pics }] of bySheet) {
    const sp = paths.get(sheet);
    if (!sp) continue;
    drawingNo++;
    const dPath = `xl/drawings/drawing${drawingNo}.xml`;
    const dRels: string[] = [];
    let relNo = 0, objNo = 1;
    const anchors = list.map((c) => {
      chartNo++;
      const cPath = `xl/charts/chart${chartNo}.xml`;
      zip.file(cPath, chartXml(c));
      ct = ct.replace('</Types>', `<Override PartName="/${cPath}" ContentType="application/vnd.openxmlformats-officedocument.drawingml.chart+xml"/></Types>`);
      relNo++;
      dRels.push(`<Relationship Id="rId${relNo}" Type="${REL_CHART}" Target="../charts/chart${chartNo}.xml"/>`);
      objNo++;
      return { from: c.from, to: c.to, rid: `rId${relNo}`, id: objNo, name: `Diagramm ${chartNo}` };
    });
    let picsXml = '';
    for (const im of pics) {
      mediaNo++;
      while (zip.file(`xl/media/image${mediaNo}.${im.ext}`)) mediaNo++;
      zip.file(`xl/media/image${mediaNo}.${im.ext}`, im.bytes);
      if (!new RegExp(`<Default Extension="${im.ext}"`, 'i').test(ct)) ct = ct.replace('<Default ', `<Default Extension="${im.ext}" ContentType="${MIME[im.ext]}"/><Default `);
      relNo++;
      dRels.push(`<Relationship Id="rId${relNo}" Type="${REL_IMAGE}" Target="../media/image${mediaNo}.${im.ext}"/>`);
      objNo++;
      picsXml += picXml(im, `rId${relNo}`, objNo);
    }
    zip.file(dPath, drawingXml(anchors, picsXml));
    zip.file(relsPath(dPath), `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${dRels.join('')}</Relationships>`);
    ct = ct.replace('</Types>', `<Override PartName="/${dPath}" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/></Types>`);
    // Link the drawing from the sheet.
    const srPath = relsPath(sp);
    let sr = zip.file(srPath) ? await zip.file(srPath)!.async('string') : '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"></Relationships>';
    const rid = 'rIdDrw' + drawingNo;
    sr = sr.replace('</Relationships>', `<Relationship Id="${rid}" Type="${REL_DRAWING}" Target="../drawings/drawing${drawingNo}.xml"/></Relationships>`);
    zip.file(srPath, sr);
    let sx = await zip.file(sp)!.async('string');
    if (!/xmlns:r=/.test(sx.slice(0, 600))) sx = sx.replace('<worksheet ', '<worksheet xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" ');
    // <drawing> goes after pageSetup/headerFooter etc. and before legacyDrawing/tableParts/extLst.
    const before = ['<legacyDrawing', '<legacyDrawingHF', '<picture', '<oleObjects', '<controls', '<webPublishItems', '<tableParts', '<extLst', '</worksheet>'];
    const idx = Math.min(...before.map((t) => { const i = sx.indexOf(t); return i < 0 ? Infinity : i; }));
    sx = sx.slice(0, idx) + `<drawing r:id="${rid}"/>` + sx.slice(idx);
    zip.file(sp, sx);
  }
  zip.file('[Content_Types].xml', ct);
  return zip.generateAsync({ type: 'uint8array', compression: 'DEFLATE' });
}

/** Reads the charts of an xlsx file (bar, column, line, pie, scatter). */
export async function readChartsFromXlsx(buf: ArrayBuffer | Uint8Array, JSZip: typeof JSZipType): Promise<FileChart[]> {
  const zip = await JSZip.loadAsync(buf);
  if (!zip.file('xl/workbook.xml')) return [];
  const paths = await sheetPaths(zip);
  const out: FileChart[] = [];
  for (const [sheet, sp] of paths) {
    const srFile = zip.file(relsPath(sp));
    if (!srFile) continue;
    const sr = await srFile.async('string');
    for (const rel of sr.matchAll(/<Relationship\b[^>]*>/g)) {
      if (!rel[0].includes('/drawing"')) continue;
      const target = /Target="([^"]+)"/.exec(rel[0])?.[1];
      if (!target) continue;
      const dPath = resolveTarget(sp, target);
      const dFile = zip.file(dPath);
      if (!dFile) continue;
      const dx = stripNs(await dFile.async('string'));
      const drFile = zip.file(relsPath(dPath));
      const dr = drFile ? await drFile.async('string') : '';
      const chartTargets = new Map<string, string>();
      for (const m of dr.matchAll(/<Relationship\b[^>]*>/g)) {
        const id = /Id="([^"]+)"/.exec(m[0])?.[1];
        const t = /Target="([^"]+)"/.exec(m[0])?.[1];
        if (id && t) chartTargets.set(id, resolveTarget(dPath, t));
      }
      for (const anc of dx.matchAll(/<(?:twoCellAnchor|oneCellAnchor|absoluteAnchor)\b[\s\S]*?<\/(?:twoCellAnchor|oneCellAnchor|absoluteAnchor)>/g)) {
        const a = anc[0];
        const rid = /<chart\b[^>]*r:id="([^"]+)"/.exec(a)?.[1];
        if (!rid || !chartTargets.has(rid)) continue;
        const num = (tag: string, block: string) => parseInt(new RegExp(`<${tag}>(\\d+)<`).exec(block)?.[1] ?? '0', 10);
        const fromB = /<from>([\s\S]*?)<\/from>/.exec(a)?.[1] ?? '';
        const toB = /<to>([\s\S]*?)<\/to>/.exec(a)?.[1];
        const ext = /<ext\b[^>]*cx="(\d+)"[^>]*cy="(\d+)"/.exec(a);
        const from = { col: num('col', fromB), row: num('row', fromB) };
        // oneCellAnchor: size in EMU (9525 per px); default column 100 px, row 24 px.
        const to = toB ? { col: num('col', toB), row: num('row', toB) }
          : ext ? { col: from.col + Math.round(+ext[1] / 9525 / 100), row: from.row + Math.round(+ext[2] / 9525 / 24) } : { col: from.col + 5, row: from.row + 12 };
        const cFile = zip.file(chartTargets.get(rid)!);
        if (!cFile) continue;
        const cx = await cFile.async('string');
        const parsed = parseChartXml(cx, sheet);
        if (parsed) out.push({ ...parsed, sheet, dataSheet: parsed.sheet, from, to });
      }
    }
  }
  return out;
}

/** Removes namespace prefixes from element names (files use c:, xdr: or none). */
function stripNs(x: string): string {
  return x.replace(/<(\/?)[A-Za-z0-9]+:/g, '<$1');
}

export function parseChartXml(xml: string, sheet: string): Omit<FileChart, 'from' | 'to'> | null {
  const cx = stripNs(xml);
  let type: ChartType | null = null;
  if (/<barChart\b|<bar3DChart\b/.test(cx)) type = /<barDir val="bar"/.test(cx) ? 'bar' : 'column';
  else if (/<lineChart\b|<line3DChart\b|<areaChart\b/.test(cx)) type = 'line';
  else if (/<pieChart\b|<pie3DChart\b|<doughnutChart\b/.test(cx)) type = 'pie';
  else if (/<scatterChart\b/.test(cx)) type = 'scatter';
  if (!type) return null;
  const title = [...(/<title>([\s\S]*?)<\/title>/.exec(cx)?.[1] ?? '').matchAll(/<t>([^<]*)<\/t>/g)].map((m) => unesc(m[1])).join('') || undefined;
  const refs = [...cx.matchAll(/<f>([^<]+)<\/f>/g)].map((m) => parseRange(unesc(m[1]).replace(/\$/g, '')));
  let box: RangePos | null = null;
  let refSheet = sheet;
  for (const r of refs) {
    if (!r) continue;
    if (r.sheet) refSheet = r.sheet;
    box = box ? { r0: Math.min(box.r0, r.r0), c0: Math.min(box.c0, r.c0), r1: Math.max(box.r1, r.r1), c1: Math.max(box.c1, r.c1) } : { r0: r.r0, c0: r.c0, r1: r.r1, c1: r.c1 };
  }
  if (!box) return null;
  // Value columns; when they are not all columns after the first, keep the list.
  const valCols = [...cx.matchAll(/<(?:val|yVal)>[\s\S]*?<f>([^<]+)<\/f>/g)].map((m) => parseRange(unesc(m[1]).replace(/\$/g, ''))?.c0).filter((c): c is number => c !== undefined);
  let series: number[] | undefined;
  const all = Array.from({ length: box.c1 - box.c0 }, (_, i) => box!.c0 + 1 + i);
  if (valCols.length && (valCols.length !== all.length || valCols.some((c, i) => c !== all[i]))) series = valCols.map((c) => c - box!.c0);
  return { sheet: refSheet, type, title, range: box, series };
}

/** Reads the pictures of an xlsx file (media bytes and their top-left cell and size in px). */
export async function readImagesFromXlsx(buf: ArrayBuffer | Uint8Array, JSZip: typeof JSZipType): Promise<FileImage[]> {
  const zip = await JSZip.loadAsync(buf);
  if (!zip.file('xl/workbook.xml')) return [];
  const paths = await sheetPaths(zip);
  const out: FileImage[] = [];
  for (const [sheet, sp] of paths) {
    const srFile = zip.file(relsPath(sp));
    if (!srFile) continue;
    const sr = await srFile.async('string');
    for (const rel of sr.matchAll(/<Relationship\b[^>]*>/g)) {
      if (!rel[0].includes('/drawing"')) continue;
      const target = /Target="([^"]+)"/.exec(rel[0])?.[1];
      if (!target) continue;
      const dPath = resolveTarget(sp, target);
      const dFile = zip.file(dPath);
      if (!dFile) continue;
      const dx = stripNs(await dFile.async('string'));
      const drFile = zip.file(relsPath(dPath));
      const dr = drFile ? await drFile.async('string') : '';
      const targets = new Map<string, string>();
      for (const m of dr.matchAll(/<Relationship\b[^>]*>/g)) {
        const id = /Id="([^"]+)"/.exec(m[0])?.[1];
        const t = /Target="([^"]+)"/.exec(m[0])?.[1];
        if (id && t) targets.set(id, resolveTarget(dPath, t));
      }
      for (const anc of dx.matchAll(/<(twoCellAnchor|oneCellAnchor)\b[\s\S]*?<\/\1>/g)) {
        const a = anc[0];
        if (!/<pic>/.test(a)) continue;
        const rid = /<blip\b[^>]*embed="([^"]+)"/.exec(a)?.[1];
        const mediaPath = rid ? targets.get(rid) : undefined;
        if (!mediaPath) continue;
        const ext = (mediaPath.split('.').pop() ?? '').toLowerCase();
        if (!MIME[ext]) continue;
        const media = zip.file(mediaPath);
        if (!media) continue;
        const num = (tag: string, block: string) => parseInt(new RegExp(`<${tag}>(\\d+)<`).exec(block)?.[1] ?? '0', 10);
        const fromB = /<from>([\s\S]*?)<\/from>/.exec(a)?.[1] ?? '';
        const toB = /<to>([\s\S]*?)<\/to>/.exec(a)?.[1];
        const from = { col: num('col', fromB), row: num('row', fromB) };
        const ext2 = /<ext\b[^>]*cx="(\d+)"[^>]*cy="(\d+)"/.exec(a);
        let w = 200, h = 120;
        if (ext2 && +ext2[1] > 0) { w = Math.round(+ext2[1] / EMU); h = Math.round(+ext2[2] / EMU); }
        else if (toB) { w = Math.max(20, (num('col', toB) - from.col) * 100); h = Math.max(20, (num('row', toB) - from.row) * 24); }
        const alt = /<cNvPr\b[^>]*descr="([^"]*)"/.exec(a)?.[1];
        out.push({ sheet, from, w, h, bytes: await media.async('uint8array'), ext: (ext === 'jpg' ? 'jpeg' : ext) as 'png', alt: alt ? unesc(alt) : undefined });
      }
    }
  }
  return out;
}
