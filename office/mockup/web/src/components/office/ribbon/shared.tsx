import { ClipboardPaste, Copy, Paintbrush, Replace, Scissors, Search, MousePointer2, Sparkles } from 'lucide-react'

import { LargeButton, RibbonGroup, SmallIcon, SmallLabeled, Stack3 } from './primitives'

export function ClipboardGroup() {
  return (
    <RibbonGroup label="Zwischenablage">
      <LargeButton icon={ClipboardPaste} label="Einfügen" />
      <Stack3>
        <SmallIcon compact icon={Scissors} label="Ausschneiden (Strg+X)" />
        <SmallIcon compact icon={Copy} label="Kopieren (Strg+C)" />
        <SmallIcon compact icon={Paintbrush} label="Format übertragen" />
      </Stack3>
    </RibbonGroup>
  )
}

export function EditGroup() {
  return (
    <RibbonGroup label="Bearbeiten">
      <Stack3 className="items-start">
        <SmallLabeled compact icon={Search} label="Suchen" />
        <SmallLabeled compact icon={Replace} label="Ersetzen" />
        <SmallLabeled compact icon={MousePointer2} label="Markieren" />
      </Stack3>
    </RibbonGroup>
  )
}

export function AiGroup() {
  return (
    <RibbonGroup label="KI">
      <LargeButton icon={Sparkles} label={'Mit KI\nbearbeiten'} tooltip="Mit KI bearbeiten" />
    </RibbonGroup>
  )
}
