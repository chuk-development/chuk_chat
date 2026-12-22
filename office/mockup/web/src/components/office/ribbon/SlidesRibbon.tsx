import {
  AlignCenter,
  AlignLeft,
  AlignRight,
  ArrowRight,
  Baseline,
  Bold,
  Circle,
  Clapperboard,
  Image,
  Italic,
  Layers,
  LayoutTemplate,
  List,
  ListOrdered,
  MessageSquarePlus,
  Minus,
  MonitorPlay,
  Move,
  Palette,
  PanelBottom,
  Play,
  Presentation,
  RectangleHorizontal,
  RotateCcw,
  Rows3,
  Shapes,
  SpellCheck,
  Square,
  SquarePlus,
  Table,
  Timer,
  Triangle,
  Type,
  Underline,
  Wand2,
  ZoomIn,
} from 'lucide-react'
import type { ReactNode } from 'react'

import { LabeledGroup, LargeGroup } from './DocsRibbon'
import { ColorIcon, LargeButton, RibbonGroup, RibbonSelect, Row, Rows, SmallIcon, SmallLabeled, Stack3 } from './primitives'
import { AiGroup, ClipboardGroup, EditGroup } from './shared'

function SlidesGroup() {
  return (
    <RibbonGroup label="Folien">
      <LargeButton icon={SquarePlus} label={'Neue\nFolie'} tooltip="Neue Folie" />
      <Stack3 className="items-start">
        <SmallLabeled compact icon={LayoutTemplate} label="Layout" chevron />
        <SmallLabeled compact icon={RotateCcw} label="Zurücksetzen" />
        <SmallLabeled compact icon={Rows3} label="Abschnitt" chevron />
      </Stack3>
    </RibbonGroup>
  )
}

function SlideFontGroup() {
  return (
    <RibbonGroup label="Schriftart">
      <Rows>
        <Row>
          <RibbonSelect label="Schriftart" value="Geist" options={['Geist', 'Inter', 'Arial']} width={112} />
          <span className="w-1" />
          <RibbonSelect label="Schriftgrad" value="40" options={['18', '24', '28', '32', '40', '54']} width={56} />
        </Row>
        <Row>
          <SmallIcon icon={Bold} label="Fett (Strg+B)" active />
          <SmallIcon icon={Italic} label="Kursiv (Strg+I)" />
          <SmallIcon icon={Underline} label="Unterstrichen (Strg+U)" />
          <ColorIcon icon={Baseline} label="Schriftfarbe" color="#ea580c" />
        </Row>
      </Rows>
    </RibbonGroup>
  )
}

function SlideParagraphGroup() {
  return (
    <RibbonGroup label="Absatz">
      <Rows>
        <Row>
          <SmallIcon icon={List} label="Aufzählungszeichen" />
          <SmallIcon icon={ListOrdered} label="Nummerierung" />
        </Row>
        <Row>
          <SmallIcon icon={AlignLeft} label="Linksbündig" active />
          <SmallIcon icon={AlignCenter} label="Zentriert" />
          <SmallIcon icon={AlignRight} label="Rechtsbündig" />
        </Row>
      </Rows>
    </RibbonGroup>
  )
}

function DrawGroup() {
  return (
    <RibbonGroup label="Zeichnen">
      <Rows>
        <Row>
          <SmallIcon icon={Square} label="Rechteck" />
          <SmallIcon icon={Circle} label="Ellipse" />
          <SmallIcon icon={Triangle} label="Dreieck" />
        </Row>
        <Row>
          <SmallIcon icon={ArrowRight} label="Pfeil" />
          <SmallIcon icon={Minus} label="Linie" />
          <SmallIcon icon={Type} label="Textfeld" />
        </Row>
      </Rows>
    </RibbonGroup>
  )
}

function ArrangeGroup() {
  return (
    <RibbonGroup label="Anordnen">
      <Rows className="items-start">
        <SmallLabeled icon={Layers} label="Anordnen" chevron />
        <SmallLabeled icon={Palette} label="Schnellformat" chevron />
      </Rows>
    </RibbonGroup>
  )
}

export function SlidesStartRibbon(): ReactNode[] {
  return [
    <ClipboardGroup />,
    <SlidesGroup />,
    <SlideFontGroup />,
    <SlideParagraphGroup />,
    <DrawGroup />,
    <ArrangeGroup />,
    <EditGroup />,
    <AiGroup />,
  ]
}

export function SlidesOtherRibbon(tab: string): ReactNode[] {
  switch (tab) {
    case 'Einfügen':
      return [
        <LargeGroup label="Folien" items={[[SquarePlus, 'Neue\nFolie']]} />,
        <LargeGroup label="Tabellen" items={[[Table, 'Tabelle']]} />,
        <LargeGroup
          label="Bilder"
          items={[
            [Image, 'Bilder'],
            [Shapes, 'Formen'],
          ]}
        />,
        <LargeGroup
          label="Text"
          items={[
            [Type, 'Textfeld'],
            [PanelBottom, 'Fußzeile'],
          ]}
        />,
        <AiGroup />,
      ]
    case 'Entwurf':
      return [
        <LargeGroup
          label="Designs"
          items={[
            [Palette, 'Designs'],
            [Wand2, 'Varianten'],
          ]}
        />,
        <LargeGroup
          label="Anpassen"
          items={[
            [RectangleHorizontal, 'Folien-\ngröße'],
            [Image, 'Hinter-\ngrund'],
          ]}
        />,
        <AiGroup />,
      ]
    case 'Übergänge':
      return [
        <LargeGroup label="Vorschau" items={[[Play, 'Vorschau']]} />,
        <LargeGroup
          label="Übergang"
          items={[
            [Square, 'Ohne'],
            [Layers, 'Verblassen'],
            [Move, 'Schieben'],
          ]}
        />,
        <LabeledGroup
          label="Anzeigedauer"
          items={[
            [Timer, 'Dauer'],
            [Play, 'Bei Mausklick'],
            [RotateCcw, 'Für alle'],
          ]}
        />,
      ]
    case 'Animationen':
      return [
        <LargeGroup label="Vorschau" items={[[Play, 'Vorschau']]} />,
        <LargeGroup
          label="Animation"
          items={[
            [Wand2, 'Erscheinen'],
            [Layers, 'Verblassen'],
            [Move, 'Einfliegen'],
          ]}
        />,
        <LabeledGroup
          label="Anzeigedauer"
          items={[
            [Timer, 'Dauer'],
            [Play, 'Start'],
            [Clapperboard, 'Verzögerung'],
          ]}
        />,
      ]
    case 'Bildschirmpräsentation':
      return [
        <LargeGroup
          label="Starten"
          items={[
            [Play, 'Von\nAnfang an'],
            [MonitorPlay, 'Ab aktueller\nFolie'],
          ]}
        />,
        <LargeGroup
          label="Einrichten"
          items={[
            [Presentation, 'Ein-\nrichten'],
            [Timer, 'Probe-\nlauf'],
          ]}
        />,
      ]
    case 'Überprüfen':
      return [
        <LargeGroup label="Dokumentprüfung" items={[[SpellCheck, 'Recht-\nschreibung']]} />,
        <LargeGroup label="Kommentare" items={[[MessageSquarePlus, 'Neuer\nKommentar']]} />,
      ]
    case 'Ansicht':
      return [
        <LargeGroup
          label="Präsentationsansichten"
          items={[
            [RectangleHorizontal, 'Normal'],
            [Rows3, 'Foliensortierung'],
          ]}
        />,
        <LargeGroup label="Zoom" items={[[ZoomIn, 'Zoom']]} />,
      ]
    default:
      return []
  }
}
