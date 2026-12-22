import {
  AArrowDown,
  AArrowUp,
  AlignCenter,
  AlignJustify,
  AlignLeft,
  AlignRight,
  ArrowUpDown,
  Baseline,
  Bold,
  BookMarked,
  ChevronDown,
  Columns2,
  FileImage,
  FileText,
  Footprints,
  Highlighter,
  Image,
  IndentDecrease,
  IndentIncrease,
  Italic,
  Languages,
  Link,
  List,
  ListOrdered,
  ListTree,
  MessageSquarePlus,
  PaintBucket,
  Palette,
  PanelTop,
  Pilcrow,
  RectangleVertical,
  RemoveFormatting,
  Ruler,
  Shapes,
  SpellCheck,
  Strikethrough,
  Subscript,
  Superscript,
  Table,
  TableOfContents,
  TextCursorInput,
  Type,
  Underline,
  ZoomIn,
  type LucideIcon,
} from 'lucide-react'
import type { ReactNode } from 'react'

import { IconButton } from '../common'
import { AiGroup, ClipboardGroup, EditGroup } from './shared'
import {
  ColorIcon,
  IconToggleGroup,
  LargeButton,
  RibbonGroup,
  RibbonSelect,
  Row,
  Rows,
  SmallIcon,
  SmallLabeled,
  Stack3,
} from './primitives'

export function FontGroup({ fonts = 'Geist', width = 140 }: { fonts?: string; width?: number }) {
  return (
    <RibbonGroup label="Schriftart">
      <Rows>
        <Row>
          <RibbonSelect label="Schriftart" value={fonts} options={['Geist', 'Inter', 'Source Serif', 'Arial']} width={width} />
          <span className="w-1" />
          <RibbonSelect label="Schriftgrad" value="11" options={['9', '10', '11', '12', '14', '18', '24']} width={56} />
          <span className="w-1" />
          <SmallIcon icon={AArrowUp} label="Schrift vergrößern" />
          <SmallIcon icon={AArrowDown} label="Schrift verkleinern" />
        </Row>
        <Row>
          <SmallIcon icon={Bold} label="Fett (Strg+B)" active />
          <SmallIcon icon={Italic} label="Kursiv (Strg+I)" />
          <SmallIcon icon={Underline} label="Unterstrichen (Strg+U)" />
          <SmallIcon icon={Strikethrough} label="Durchgestrichen" />
          <SmallIcon icon={Subscript} label="Tiefgestellt" />
          <SmallIcon icon={Superscript} label="Hochgestellt" />
          <ColorIcon icon={Highlighter} label="Texthervorhebungsfarbe" color="#facc15" />
          <ColorIcon icon={Baseline} label="Schriftfarbe" color="#dc2626" />
          <SmallIcon icon={RemoveFormatting} label="Formatierung löschen" />
        </Row>
      </Rows>
    </RibbonGroup>
  )
}

export function ParagraphGroup() {
  return (
    <RibbonGroup label="Absatz">
      <Rows>
        <Row>
          <SmallIcon icon={List} label="Aufzählungszeichen" />
          <SmallIcon icon={ListOrdered} label="Nummerierung" />
          <SmallIcon icon={ListTree} label="Liste mit mehreren Ebenen" />
          <SmallIcon icon={IndentDecrease} label="Einzug verkleinern" />
          <SmallIcon icon={IndentIncrease} label="Einzug vergrößern" />
          <SmallIcon icon={Pilcrow} label="Alle anzeigen" />
        </Row>
        <Row>
          <IconToggleGroup
            value="left"
            items={[
              { icon: AlignLeft, label: 'Linksbündig', value: 'left' },
              { icon: AlignCenter, label: 'Zentriert', value: 'center' },
              { icon: AlignRight, label: 'Rechtsbündig', value: 'right' },
              { icon: AlignJustify, label: 'Blocksatz', value: 'justify' },
            ]}
          />
          <SmallIcon icon={ArrowUpDown} label="Zeilenabstand" />
          <SmallIcon icon={PaintBucket} label="Schattierung" />
        </Row>
      </Rows>
    </RibbonGroup>
  )
}

const STYLES: { name: string; sample: ReactNode; active?: boolean }[] = [
  { name: 'Standard', sample: <span className="text-[13px]">AaBbCc</span>, active: true },
  { name: 'Überschrift 1', sample: <span className="text-[15px] font-semibold">AaBbCc</span> },
  { name: 'Überschrift 2', sample: <span className="text-[13px] font-semibold">AaBbCc</span> },
  { name: 'Titel', sample: <span className="text-[17px] font-medium tracking-tight">AaBb</span> },
]

function StylesGroup() {
  return (
    <RibbonGroup label="Formatvorlagen" className="gap-1.5">
      {STYLES.map((s) => (
        <button
          key={s.name}
          type="button"
          className={
            'flex h-14 w-[76px] flex-col items-center justify-center gap-1 rounded-sm border bg-background transition-colors hover:bg-accent ' +
            (s.active ? 'border-type ring-1 ring-type' : '')
          }
        >
          <span className="flex h-6 items-center leading-none text-foreground">{s.sample}</span>
          <span className="text-[11px] leading-none text-muted-foreground">{s.name}</span>
        </button>
      ))}
      <IconButton icon={ChevronDown} label="Weitere Formatvorlagen" size={28} />
    </RibbonGroup>
  )
}

export function DocsStartRibbon(): ReactNode[] {
  return [<ClipboardGroup />, <FontGroup />, <ParagraphGroup />, <StylesGroup />, <EditGroup />, <AiGroup />]
}

/** Helper for plausible non-Start tabs: a group of large buttons. */
export function LargeGroup({ label, items }: { label: string; items: [LucideIcon, string][] }) {
  return (
    <RibbonGroup label={label}>
      {items.map(([icon, l]) => (
        <LargeButton key={l} icon={icon} label={l} />
      ))}
    </RibbonGroup>
  )
}

export function LabeledGroup({ label, items }: { label: string; items: [LucideIcon, string][] }) {
  return (
    <RibbonGroup label={label}>
      <Stack3 className="items-start">
        {items.map(([icon, l]) => (
          <SmallLabeled key={l} compact icon={icon} label={l} chevron />
        ))}
      </Stack3>
    </RibbonGroup>
  )
}

export function DocsOtherRibbon(tab: string): ReactNode[] {
  switch (tab) {
    case 'Einfügen':
      return [
        <LargeGroup
          label="Seiten"
          items={[
            [FileText, 'Deckblatt'],
            [RectangleVertical, 'Leere\nSeite'],
          ]}
        />,
        <LargeGroup label="Tabellen" items={[[Table, 'Tabelle']]} />,
        <LargeGroup
          label="Illustrationen"
          items={[
            [Image, 'Bilder'],
            [Shapes, 'Formen'],
            [FileImage, 'Symbole'],
          ]}
        />,
        <LargeGroup
          label="Links"
          items={[
            [Link, 'Link'],
            [MessageSquarePlus, 'Kommentar'],
          ]}
        />,
        <LabeledGroup
          label="Kopf- und Fußzeile"
          items={[
            [PanelTop, 'Kopfzeile'],
            [Footprints, 'Fußzeile'],
            [Type, 'Seitenzahl'],
          ]}
        />,
        <AiGroup />,
      ]
    case 'Entwurf':
      return [
        <LargeGroup
          label="Dokumentformatierung"
          items={[
            [Palette, 'Designs'],
            [Type, 'Schriftarten'],
          ]}
        />,
        <LargeGroup
          label="Seitenhintergrund"
          items={[
            [PaintBucket, 'Seiten-\nfarbe'],
            [RectangleVertical, 'Seiten-\nränder'],
          ]}
        />,
        <AiGroup />,
      ]
    case 'Layout':
      return [
        <LargeGroup
          label="Seite einrichten"
          items={[
            [Ruler, 'Seiten-\nränder'],
            [RectangleVertical, 'Ausrich-\ntung'],
            [Columns2, 'Spalten'],
          ]}
        />,
        <LabeledGroup
          label="Absatz"
          items={[
            [IndentIncrease, 'Einzug'],
            [ArrowUpDown, 'Abstand'],
            [AlignLeft, 'Ausrichtung'],
          ]}
        />,
        <LargeGroup
          label="Anordnen"
          items={[
            [Image, 'Position'],
            [Shapes, 'Gruppieren'],
          ]}
        />,
      ]
    case 'Referenzen':
      return [
        <LargeGroup label="Inhaltsverzeichnis" items={[[TableOfContents, 'Inhalts-\nverzeichnis']]} />,
        <LargeGroup label="Fußnoten" items={[[Footprints, 'Fußnote']]} />,
        <LargeGroup
          label="Zitate"
          items={[
            [BookMarked, 'Zitat'],
            [ListOrdered, 'Literatur'],
          ]}
        />,
      ]
    case 'Überprüfen':
      return [
        <LargeGroup
          label="Dokumentprüfung"
          items={[
            [SpellCheck, 'Recht-\nschreibung'],
            [TextCursorInput, 'Wörter'],
          ]}
        />,
        <LargeGroup label="Sprache" items={[[Languages, 'Über-\nsetzen']]} />,
        <LargeGroup label="Kommentare" items={[[MessageSquarePlus, 'Neuer\nKommentar']]} />,
        <AiGroup />,
      ]
    case 'Ansicht':
      return [
        <LargeGroup
          label="Ansichten"
          items={[
            [FileText, 'Seiten-\nlayout'],
            [BookMarked, 'Lese-\nmodus'],
          ]}
        />,
        <LabeledGroup
          label="Anzeigen"
          items={[
            [Ruler, 'Lineal'],
            [Table, 'Gitternetz'],
            [PanelTop, 'Navigation'],
          ]}
        />,
        <LargeGroup
          label="Zoom"
          items={[
            [ZoomIn, 'Zoom'],
            [FileText, '100 %'],
          ]}
        />,
      ]
    default:
      return []
  }
}
