import {
  AlignCenter,
  AlignLeft,
  AlignRight,
  ArrowDownUp,
  ArrowLeftToLine,
  ArrowRightToLine,
  Baseline,
  Bold,
  ChartColumn,
  ChartLine,
  ChartPie,
  Columns3,
  Database,
  Euro,
  FileText,
  Filter,
  FunctionSquare,
  Grid2x2,
  Image,
  Italic,
  Lock,
  MessageSquarePlus,
  PaintBucket,
  Paintbrush,
  Percent,
  Plus,
  RefreshCw,
  Rows3,
  Ruler,
  Search,
  Settings2,
  Sigma,
  SpellCheck,
  Table,
  TableCellsMerge,
  Trash2,
  Underline,
  WrapText,
  ZoomIn,
} from 'lucide-react'
import type { ReactNode } from 'react'

import { LabeledGroup, LargeGroup } from './DocsRibbon'
import { ColorIcon, RibbonGroup, RibbonSelect, Row, Rows, SmallIcon, SmallLabeled, Stack3 } from './primitives'
import { AiGroup, ClipboardGroup } from './shared'

function SheetFontGroup() {
  return (
    <RibbonGroup label="Schriftart">
      <Rows>
        <Row>
          <RibbonSelect label="Schriftart" value="Geist" options={['Geist', 'Inter', 'Arial']} width={112} />
          <span className="w-1" />
          <RibbonSelect label="Schriftgrad" value="11" options={['9', '10', '11', '12', '14']} width={56} />
        </Row>
        <Row>
          <SmallIcon icon={Bold} label="Fett (Strg+B)" active />
          <SmallIcon icon={Italic} label="Kursiv (Strg+I)" />
          <SmallIcon icon={Underline} label="Unterstrichen (Strg+U)" />
          <SmallIcon icon={Grid2x2} label="Rahmenlinien" />
          <ColorIcon icon={PaintBucket} label="Füllfarbe" color="#facc15" />
          <ColorIcon icon={Baseline} label="Schriftfarbe" color="#dc2626" />
        </Row>
      </Rows>
    </RibbonGroup>
  )
}

function AlignmentGroup() {
  return (
    <RibbonGroup label="Ausrichtung">
      <Rows>
        <Row>
          <SmallIcon icon={AlignLeft} label="Linksbündig" />
          <SmallIcon icon={AlignCenter} label="Zentriert" />
          <SmallIcon icon={AlignRight} label="Rechtsbündig" active />
        </Row>
        <Row>
          <SmallLabeled icon={WrapText} label="Umbrechen" />
          <SmallLabeled icon={TableCellsMerge} label="Verbinden" />
        </Row>
      </Rows>
    </RibbonGroup>
  )
}

function NumberGroup() {
  return (
    <RibbonGroup label="Zahl">
      <Rows>
        <Row>
          <RibbonSelect label="Zahlenformat" value="Währung" options={['Standard', 'Zahl', 'Währung', 'Prozent', 'Datum']} width={120} />
        </Row>
        <Row>
          <SmallIcon icon={Euro} label="Buchhaltungszahlenformat" active />
          <SmallIcon icon={Percent} label="Prozentformat" />
          <SmallIcon icon={ArrowLeftToLine} label="Dezimalstelle entfernen" />
          <SmallIcon icon={ArrowRightToLine} label="Dezimalstelle hinzufügen" />
        </Row>
      </Rows>
    </RibbonGroup>
  )
}

function SheetStylesGroup() {
  return (
    <RibbonGroup label="Formatvorlagen">
      <Stack3 className="items-start">
        <SmallLabeled compact icon={ChartColumn} label="Bedingte Formatierung" chevron />
        <SmallLabeled compact icon={Table} label="Als Tabelle" chevron />
        <SmallLabeled compact icon={Paintbrush} label="Zellformat" chevron />
      </Stack3>
    </RibbonGroup>
  )
}

function CellsGroup() {
  return (
    <RibbonGroup label="Zellen">
      <Stack3 className="items-start">
        <SmallLabeled compact icon={Plus} label="Einfügen" chevron />
        <SmallLabeled compact icon={Trash2} label="Löschen" chevron />
        <SmallLabeled compact icon={Settings2} label="Format" chevron />
      </Stack3>
    </RibbonGroup>
  )
}

function SheetEditGroup() {
  return (
    <RibbonGroup label="Bearbeiten">
      <Stack3 className="items-start">
        <SmallLabeled compact icon={Sigma} label="AutoSumme" chevron />
        <SmallLabeled compact icon={ArrowDownUp} label="Sortieren und Filtern" chevron />
        <SmallLabeled compact icon={Search} label="Suchen" />
      </Stack3>
    </RibbonGroup>
  )
}

export function SheetsStartRibbon(): ReactNode[] {
  return [
    <ClipboardGroup />,
    <SheetFontGroup />,
    <AlignmentGroup />,
    <NumberGroup />,
    <SheetStylesGroup />,
    <CellsGroup />,
    <SheetEditGroup />,
    <AiGroup />,
  ]
}

export function SheetsOtherRibbon(tab: string): ReactNode[] {
  switch (tab) {
    case 'Einfügen':
      return [
        <LargeGroup
          label="Tabellen"
          items={[
            [Table, 'Tabelle'],
            [Database, 'PivotTable'],
          ]}
        />,
        <LargeGroup
          label="Diagramme"
          items={[
            [ChartColumn, 'Säule'],
            [ChartLine, 'Linie'],
            [ChartPie, 'Kreis'],
          ]}
        />,
        <LargeGroup label="Illustrationen" items={[[Image, 'Bilder']]} />,
        <LargeGroup label="Kommentare" items={[[MessageSquarePlus, 'Kommentar']]} />,
        <AiGroup />,
      ]
    case 'Seitenlayout':
      return [
        <LargeGroup
          label="Seite einrichten"
          items={[
            [Ruler, 'Seiten-\nränder'],
            [FileText, 'Ausrich-\ntung'],
            [Columns3, 'Druck-\nbereich'],
          ]}
        />,
        <LabeledGroup
          label="Blattoptionen"
          items={[
            [Grid2x2, 'Gitternetz'],
            [Rows3, 'Überschriften'],
            [FileText, 'Drucktitel'],
          ]}
        />,
      ]
    case 'Formeln':
      return [
        <LargeGroup
          label="Funktionsbibliothek"
          items={[
            [FunctionSquare, 'Funktion\neinfügen'],
            [Sigma, 'AutoSumme'],
          ]}
        />,
        <LabeledGroup
          label="Definierte Namen"
          items={[
            [Table, 'Namens-Manager'],
            [Plus, 'Namen definieren'],
            [Search, 'Spur zum Vorgänger'],
          ]}
        />,
        <LargeGroup label="Berechnung" items={[[RefreshCw, 'Jetzt\nberechnen']]} />,
        <AiGroup />,
      ]
    case 'Daten':
      return [
        <LargeGroup
          label="Daten abrufen"
          items={[
            [Database, 'Daten\nabrufen'],
            [RefreshCw, 'Alle\naktualisieren'],
          ]}
        />,
        <LargeGroup
          label="Sortieren und Filtern"
          items={[
            [ArrowDownUp, 'Sortieren'],
            [Filter, 'Filtern'],
          ]}
        />,
        <LargeGroup label="Datentools" items={[[Columns3, 'Text in\nSpalten']]} />,
      ]
    case 'Überprüfen':
      return [
        <LargeGroup label="Dokumentprüfung" items={[[SpellCheck, 'Recht-\nschreibung']]} />,
        <LargeGroup label="Kommentare" items={[[MessageSquarePlus, 'Neuer\nKommentar']]} />,
        <LargeGroup label="Schützen" items={[[Lock, 'Blatt\nschützen']]} />,
      ]
    case 'Ansicht':
      return [
        <LargeGroup
          label="Arbeitsmappenansichten"
          items={[
            [Table, 'Normal'],
            [FileText, 'Seiten-\nlayout'],
          ]}
        />,
        <LabeledGroup
          label="Anzeigen"
          items={[
            [Grid2x2, 'Gitternetzlinien'],
            [FunctionSquare, 'Bearbeitungsleiste'],
            [Rows3, 'Überschriften'],
          ]}
        />,
        <LargeGroup label="Zoom" items={[[ZoomIn, 'Zoom']]} />,
      ]
    default:
      return []
  }
}
