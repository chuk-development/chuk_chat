/*
 * Ribbon layout per app and tab. Every control names a command id from
 * ./maps.ts; the renderer reads label, icon and state from the map.
 * Tab "Datei" opens the backstage view instead of a ribbon.
 */
import {
  AlignCenter,
  AlignJustify,
  AlignLeft,
  AlignRight,
  BookOpen,
  FileText,
  Layers,
  LayoutGrid,
  Move,
  Sparkles,
  Square,
  Table,
  Wand2,
  ZoomIn,
  type LucideIcon,
} from 'lucide-react'

import type { AppId } from '@/integration/types'

export type RItem =
  | { k: 'large'; cmd: string; label?: string; args?: unknown; icon?: LucideIcon }
  | { k: 'icon'; cmd: string; label?: string; args?: unknown; icon?: LucideIcon }
  | { k: 'compact'; cmd: string; label?: string; args?: unknown; icon?: LucideIcon }
  | { k: 'labeled'; cmd: string; label?: string; args?: unknown; icon?: LucideIcon; compact?: boolean; chevron?: boolean }
  | { k: 'select'; cmd: string; label?: string; options: { value: string | number; label: string }[]; width: number }
  | { k: 'color'; cmd: string; color: string; label?: string }
  | { k: 'align'; cmd: string; options: { value: string; label: string; icon: LucideIcon }[] }
  | { k: 'styles'; cmd: string; styles: { value: string; name: string; sample: 'normal' | 'h1' | 'h2' | 'title' }[]; more?: string }

export type RLayout = RItem | { k: 'rows'; rows: RItem[][] } | { k: 'stack'; items: RItem[] }

export interface RGroup {
  label: string
  items: RLayout[]
}

export type RibbonSpec = Record<string, RGroup[]>

const opts = (values: (string | number)[]) => values.map((v) => ({ value: v, label: String(v) }))
const FONTS = opts(['Geist', 'Inter', 'Source Serif', 'Arial', 'Times New Roman', 'Georgia', 'Courier New'])

const L = (cmd: string, label?: string, args?: unknown, icon?: LucideIcon): RItem => ({ k: 'large', cmd, label, args, icon })
const I = (cmd: string, args?: unknown, label?: string, icon?: LucideIcon): RItem => ({ k: 'icon', cmd, args, label, icon })
const C = (cmd: string, args?: unknown, label?: string): RItem => ({ k: 'compact', cmd, args, label })
const T = (cmd: string, label?: string, chevron = false, args?: unknown, icon?: LucideIcon): RItem => ({ k: 'labeled', cmd, label, compact: true, chevron, args, icon })
const T28 = (cmd: string, label?: string, chevron = false): RItem => ({ k: 'labeled', cmd, label, chevron })
const stack = (...items: RItem[]): RLayout => ({ k: 'stack', items })
const rows = (...r: RItem[][]): RLayout => ({ k: 'rows', rows: r })
const g = (label: string, ...items: RLayout[]): RGroup => ({ label, items })

const ALIGN4 = [
  { value: 'left', label: 'Linksbündig', icon: AlignLeft },
  { value: 'center', label: 'Zentriert', icon: AlignCenter },
  { value: 'right', label: 'Rechtsbündig', icon: AlignRight },
  { value: 'justify', label: 'Blocksatz', icon: AlignJustify },
]
const ALIGN3 = ALIGN4.slice(0, 3)

const clipboard = g('Zwischenablage', L('clipboard.paste'), stack(C('clipboard.cut'), C('clipboard.copy'), C('format.painter')))
const editGroup = g('Bearbeiten', stack(T('edit.find'), T('edit.replace'), T('edit.select', undefined, true)))
const aiGroup = g('KI', L('ai.edit', 'Mit KI\nbearbeiten'))
const commentsGroup = g('Kommentare', L('insert.comment', 'Neuer\nKommentar'), stack(T('review.prevComment', 'Vorheriger'), T('review.nextComment', 'Nächster')))

/* Docs */

const DOCS: RibbonSpec = {
  Start: [
    clipboard,
    g(
      'Schriftart',
      rows(
        [
          { k: 'select', cmd: 'format.fontFamily', options: FONTS, width: 140 },
          { k: 'select', cmd: 'format.fontSize', options: opts([8, 9, 10, 11, 12, 14, 16, 18, 24, 28, 36, 48, 72]), width: 56 },
          I('format.fontGrow'),
          I('format.fontShrink'),
        ],
        [
          I('format.bold'),
          I('format.italic'),
          I('format.underline'),
          I('format.strike'),
          I('format.subscript'),
          I('format.superscript'),
          { k: 'color', cmd: 'format.highlight', color: '#facc15' },
          { k: 'color', cmd: 'format.color', color: '#dc2626' },
          I('format.clear'),
        ],
      ),
    ),
    g(
      'Absatz',
      rows(
        [I('paragraph.bulletList'), I('paragraph.orderedList'), I('paragraph.multilevelList'), I('paragraph.outdent'), I('paragraph.indent'), I('paragraph.showMarks')],
        [{ k: 'align', cmd: 'paragraph.align', options: ALIGN4 }, I('paragraph.lineSpacing', { value: 1.5 }), I('paragraph.shading', { value: '#f4f4f5' })],
      ),
    ),
    g('Formatvorlagen', {
      k: 'styles',
      cmd: 'style.apply',
      styles: [
        { value: 'normal', name: 'Standard', sample: 'normal' },
        { value: 'heading1', name: 'Überschrift 1', sample: 'h1' },
        { value: 'heading2', name: 'Überschrift 2', sample: 'h2' },
        { value: 'title', name: 'Titel', sample: 'title' },
      ],
      more: 'style.more',
    }),
    editGroup,
    aiGroup,
  ],
  Einfügen: [
    g('Seiten', L('insert.coverPage'), L('insert.blankPage', 'Leere\nSeite'), L('insert.pageBreak', 'Seiten-\numbruch')),
    g('Tabellen', L('insert.table', undefined, { rows: 3, cols: 3 })),
    g('Illustrationen', L('insert.image'), L('insert.shape', undefined, { shape: 'rect' }), L('insert.icon')),
    g('Links', L('insert.link')),
    g('Kommentare', L('insert.comment', 'Kommentar')),
    g('Kopf- und Fußzeile', stack(T('insert.header', undefined, true), T('insert.footer', undefined, true), T('insert.pageNumber', undefined, true))),
    g('Text', L('insert.textbox'), stack(T('insert.date'), T('insert.symbol', undefined, true))),
    aiGroup,
  ],
  Entwurf: [
    g('Dokumentformatierung', L('design.theme', undefined, { value: 'standard' }), L('design.fonts', 'Schrift-\narten')),
    g('Seitenhintergrund', L('design.watermark', 'Wasser-\nzeichen'), L('design.pageColor', 'Seiten-\nfarbe', { value: '#fafaf9' }), L('design.pageBorders', 'Seiten-\nränder')),
    aiGroup,
  ],
  Layout: [
    g(
      'Seite einrichten',
      L('layout.margins', 'Seiten-\nränder', { value: 'normal' }),
      L('layout.orientation', 'Ausrich-\ntung', { value: 'landscape' }),
      L('layout.size', undefined, { value: 'A4' }),
      L('layout.columns', undefined, { value: 2 }),
      stack(T('layout.breaks', undefined, true), T('layout.lineNumbers', undefined, true)),
    ),
    g('Absatz', stack(T('paragraph.indent', 'Einzug vergrößern'), T('paragraph.outdent', 'Einzug verkleinern'), T('paragraph.lineSpacing', 'Abstand', true, { value: 1.15 }))),
    g('Anordnen', L('layout.position'), L('layout.wrap', 'Text-\numbruch'), stack(T('layout.bringForward', undefined, true), T('layout.group', undefined, true))),
  ],
  Referenzen: [
    g('Inhaltsverzeichnis', L('references.toc', 'Inhalts-\nverzeichnis'), stack(T('references.updateToc'))),
    g('Fußnoten', L('references.footnote', 'Fußnote\neinfügen'), stack(T('references.endnote'))),
    g('Zitate und Literatur', L('references.citation', 'Zitat\neinfügen'), stack(T('references.bibliography', undefined, true))),
    g('Beschriftungen', L('references.caption', 'Beschrif-\ntung')),
  ],
  Überprüfen: [
    g('Dokumentprüfung', L('review.spelling', 'Recht-\nschreibung'), L('review.wordCount', 'Wörter\nzählen')),
    g('Sprache', L('review.translate', 'Über-\nsetzen')),
    g('Kommentare', L('insert.comment', 'Neuer\nKommentar'), stack(T('review.deleteComment', 'Löschen'), T('review.prevComment', 'Vorheriger'), T('review.nextComment', 'Nächster'))),
    g('Nachverfolgung', L('review.trackChanges', 'Änderungen\nverfolgen')),
    g('Änderungen', L('review.accept'), L('review.reject')),
    g('Schützen', L('review.protect', 'Bearbeitung\neinschränken')),
    aiGroup,
  ],
  Ansicht: [
    g(
      'Ansichten',
      L('view.mode', 'Lese-\nmodus', { value: 'read' }, BookOpen),
      L('view.mode', 'Druck-\nlayout', { value: 'print' }, FileText),
      L('view.mode', 'Web-\nlayout', { value: 'web' }, LayoutGrid),
      L('view.focus', 'Fokus'),
    ),
    g('Anzeigen', stack(T('view.ruler'), T('view.gridlines'), T('view.navigation'))),
    g('Zoom', L('view.zoom100', 'Zoom', undefined, ZoomIn), stack(T('view.zoomIn'), T('view.zoomOut'), T('view.zoom100'))),
    g('Bereiche', L('pane.comments'), L('pane.history', 'Versions-\nverlauf'), L('pane.info', 'Dokument-\ninfo')),
  ],
}

/* Sheets */

const SHEETS: RibbonSpec = {
  Start: [
    clipboard,
    g(
      'Schriftart',
      rows(
        [
          { k: 'select', cmd: 'format.fontFamily', options: FONTS, width: 112 },
          { k: 'select', cmd: 'format.fontSize', options: opts([8, 9, 10, 11, 12, 14, 16, 18, 24]), width: 56 },
        ],
        [
          I('format.bold'),
          I('format.italic'),
          I('format.underline'),
          I('cell.borders', { value: 'all' }),
          { k: 'color', cmd: 'cell.fill', color: '#facc15' },
          { k: 'color', cmd: 'format.color', color: '#dc2626' },
        ],
      ),
    ),
    g('Ausrichtung', rows([{ k: 'align', cmd: 'cell.align', options: ALIGN3 }], [T28('cell.wrap', 'Umbrechen'), T28('cell.merge', 'Verbinden')])),
    g(
      'Zahl',
      rows(
        [
          {
            k: 'select',
            cmd: 'number.format',
            width: 120,
            options: [
              { value: 'general', label: 'Standard' },
              { value: 'number', label: 'Zahl' },
              { value: 'currency', label: 'Währung' },
              { value: 'accounting', label: 'Buchhaltung' },
              { value: 'percent', label: 'Prozent' },
              { value: 'date', label: 'Datum' },
              { value: 'time', label: 'Uhrzeit' },
              { value: 'text', label: 'Text' },
            ],
          },
        ],
        [I('number.currency'), I('number.percent'), I('number.decimalsDecrease'), I('number.decimalsIncrease')],
      ),
    ),
    g('Formatvorlagen', stack(T('style.conditional', undefined, true), T('style.asTable', undefined, true), T('style.cell', undefined, true))),
    g('Zellen', stack(T('cells.insert', undefined, true, { what: 'cells' }), T('cells.delete', undefined, true, { what: 'cells' }), T('cells.format', undefined, true))),
    g('Bearbeiten', stack(T('edit.autoSum', undefined, true, { fn: 'SUMME' }), T('edit.sortFilter', undefined, true), T('edit.find'))),
    aiGroup,
  ],
  Einfügen: [
    g('Tabellen', L('insert.pivot'), L('style.asTable', 'Tabelle', undefined, Table)),
    g('Diagramme', L('insert.chartColumn'), L('insert.chartLine'), L('insert.chartPie')),
    g('Sparklines', L('insert.sparkline')),
    g('Illustrationen', L('insert.image'), L('insert.shape', undefined, { shape: 'rect' })),
    g('Links', L('insert.link')),
    g('Kommentare', L('insert.comment', 'Kommentar')),
    aiGroup,
  ],
  Seitenlayout: [
    g(
      'Seite einrichten',
      L('page.margins', 'Seiten-\nränder'),
      L('page.orientation', 'Ausrich-\ntung', { value: 'landscape' }),
      L('page.size'),
      L('page.printArea', 'Druck-\nbereich'),
      L('page.printTitles', 'Druck-\ntitel'),
    ),
    g('Blattoptionen', stack(T('page.gridlines'), T('page.headings'))),
  ],
  Formeln: [
    g(
      'Funktionsbibliothek',
      L('insert.function', 'Funktion\neinfügen'),
      L('edit.autoSum', undefined, { fn: 'SUMME' }),
      stack(T('formula.financial', undefined, true), T('formula.logical', undefined, true), T('formula.text', undefined, true)),
      stack(T('formula.dateTime', undefined, true), T('formula.lookup', undefined, true), T('formula.math', undefined, true)),
    ),
    g('Definierte Namen', L('formula.nameManager', 'Namens-\nManager'), stack(T('formula.defineName'))),
    g('Formelüberwachung', stack(T('formula.tracePrecedents'), T('formula.traceDependents'), T('formula.showFormulas'))),
    g('Berechnung', L('formula.calculateNow', 'Jetzt\nberechnen')),
    aiGroup,
  ],
  Daten: [
    g('Daten abrufen', L('data.get', 'Daten\nabrufen'), L('data.refreshAll', 'Alle aktua-\nlisieren')),
    g('Sortieren und Filtern', stack(C('data.sortAsc'), C('data.sortDesc')), L('data.sort'), L('data.filter')),
    g('Datentools', L('data.textToColumns', 'Text in\nSpalten'), stack(T('data.removeDuplicates'), T('data.validation', undefined, true))),
    g('Gliederung', L('data.group')),
  ],
  Überprüfen: [g('Dokumentprüfung', L('review.spelling', 'Recht-\nschreibung')), commentsGroup, g('Schützen', L('review.protectSheet', 'Blatt\nschützen'), L('review.protectWorkbook', 'Mappe\nschützen'))],
  Ansicht: [
    g('Arbeitsmappenansichten', L('view.mode', 'Normal', { value: 'normal' }, Table), L('view.mode', 'Seiten-\nlayout', { value: 'page' }, FileText)),
    g('Anzeigen', stack(T('view.gridlines'), T('view.formulaBar'), T('view.headings'))),
    g('Zoom', L('view.zoom100', 'Zoom', undefined, ZoomIn), stack(T('view.zoomIn'), T('view.zoomOut'), T('view.zoom100'))),
    g('Fenster', L('view.freeze', 'Fenster\nfixieren', { value: 'panes' })),
  ],
}

/* Slides */

const SLIDES: RibbonSpec = {
  Start: [
    clipboard,
    g('Folien', L('slide.new', 'Neue\nFolie'), stack(T('slide.layout', undefined, true, { value: 'titleContent' }), T('slide.reset'), T('slide.section', undefined, true))),
    g(
      'Schriftart',
      rows(
        [
          { k: 'select', cmd: 'format.fontFamily', options: FONTS, width: 112 },
          { k: 'select', cmd: 'format.fontSize', options: opts([14, 18, 20, 24, 28, 32, 40, 54, 66]), width: 56 },
        ],
        [I('format.bold'), I('format.italic'), I('format.underline'), { k: 'color', cmd: 'format.color', color: '#ea580c' }],
      ),
    ),
    g('Absatz', rows([I('paragraph.bulletList'), I('paragraph.orderedList')], [{ k: 'align', cmd: 'paragraph.align', options: ALIGN3 }])),
    g('Zeichnen', rows([I('draw.rect'), I('draw.ellipse'), I('draw.triangle')], [I('draw.arrow'), I('draw.line'), I('insert.textbox')])),
    g('Anordnen', rows([T28('arrange.order', undefined, true)], [T28('arrange.quickStyle', undefined, true)])),
    editGroup,
    aiGroup,
  ],
  Einfügen: [
    g('Folien', L('slide.new', 'Neue\nFolie')),
    g('Tabellen', L('insert.table', undefined, { rows: 3, cols: 3 })),
    g('Bilder', L('insert.image'), L('insert.shape', undefined, { shape: 'rect' }), L('insert.icon')),
    g('Text', L('insert.textbox'), stack(T('insert.footer'), T('insert.slideNumber'))),
    g('Medien', L('insert.video')),
    g('Kommentare', L('insert.comment', 'Kommentar')),
    aiGroup,
  ],
  Entwurf: [
    g('Designs', L('design.theme', undefined, { value: 'standard' }), L('design.variant')),
    g('Anpassen', L('design.slideSize', 'Folien-\ngröße', { value: '16:9' }), L('design.background', 'Hinter-\ngrund')),
    aiGroup,
  ],
  Übergänge: [
    g('Vorschau', L('transition.preview')),
    g(
      'Übergang',
      L('transition.set', 'Ohne', { value: 'none' }, Square),
      L('transition.set', 'Verblassen', { value: 'fade' }, Layers),
      L('transition.set', 'Schieben', { value: 'push' }, Move),
      L('transition.set', 'Zoom', { value: 'zoom' }, ZoomIn),
    ),
    g('Anzeigedauer', stack(T('transition.duration', undefined, false, { value: 1 }), T('transition.onClick'), T('transition.applyAll'))),
  ],
  Animationen: [
    g('Vorschau', L('animation.preview')),
    g(
      'Animation',
      L('animation.set', 'Ohne', { value: 'none' }, Square),
      L('animation.set', 'Erscheinen', { value: 'appear' }, Wand2),
      L('animation.set', 'Verblassen', { value: 'fade' }, Layers),
      L('animation.set', 'Einfliegen', { value: 'flyIn' }, Move),
    ),
    g('Erweiterte Animation', L('animation.pane', 'Animations-\nbereich')),
    g('Anzeigedauer', stack(T('animation.start', undefined, true, { value: 'onClick' }), T('animation.duration'), T('animation.delay'))),
  ],
  Bildschirmpräsentation: [
    g('Starten', L('show.fromStart', 'Von\nAnfang an'), L('show.fromCurrent', 'Ab aktueller\nFolie')),
    g('Einrichten', L('show.setup', 'Ein-\nrichten'), L('show.rehearse', 'Probe-\nlauf')),
    g('Monitore', L('show.presenterView', 'Referenten-\nansicht')),
  ],
  Überprüfen: [g('Dokumentprüfung', L('review.spelling', 'Recht-\nschreibung')), commentsGroup],
  Ansicht: [
    g('Präsentationsansichten', L('view.mode', 'Normal', { value: 'normal' }), L('view.mode', 'Folien-\nsortierung', { value: 'sorter' }, LayoutGrid)),
    g('Anzeigen', stack(T('view.ruler'), T('view.gridlines'), T('view.notes'))),
    g('Zoom', L('view.zoom100', 'Zoom', undefined, ZoomIn), stack(T('view.zoomIn'), T('view.zoomOut'), T('view.zoom100'))),
  ],
}

/* KI tab, same for all apps (shell commands). */
function aiTab(app: AppId): RGroup[] {
  const what = app === 'docs' ? 'Text' : app === 'sheets' ? 'Daten' : 'Folien'
  return [
    g('Assistent', L('pane.ai', 'KI-\nAssistent', undefined, Sparkles)),
    g(what, stack(T('ai.summarize'), T('ai.rewrite'), T('ai.translate'))),
    g('Prüfen', stack(T('ai.suggestions'), T('ai.answerComments'), T('ai.cleanup'))),
  ]
}

export const RIBBONS: Record<AppId, RibbonSpec> = {
  docs: { ...DOCS, KI: aiTab('docs') },
  sheets: { ...SHEETS, KI: aiTab('sheets') },
  slides: { ...SLIDES, KI: aiTab('slides') },
}

/** Every item of a ribbon tab, flat (tests, simplified toolbar). */
export function flattenGroup(group: RGroup): RItem[] {
  const out: RItem[] = []
  for (const l of group.items) {
    if (l.k === 'rows') l.rows.forEach((r) => out.push(...r))
    else if (l.k === 'stack') out.push(...l.items)
    else out.push(l)
  }
  return out
}

/** Phone toolbar: the few edit actions per app. */
export const PHONE_TOOLBAR: Record<AppId, RItem[]> = {
  docs: [I('format.bold'), I('format.italic'), I('format.underline'), I('paragraph.bulletList'), I('paragraph.orderedList'), I('paragraph.align', { value: 'center' }, 'Zentriert', AlignCenter), I('insert.comment')],
  sheets: [I('format.bold'), I('format.italic'), I('number.currency'), I('number.percent'), I('edit.autoSum', { fn: 'SUMME' }), I('data.sortAsc'), I('insert.comment')],
  slides: [I('slide.new'), I('format.bold'), I('format.italic'), I('insert.textbox'), I('draw.rect'), I('insert.image'), I('insert.comment')],
}
