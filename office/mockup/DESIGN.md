# Office mockup: design contract

Plane: CHAT-413. Spec: `docs/notes/proposed/2026-12-22-proposal-office-docs.md`.

Two mockups show the same screens:

- `office/mockup/web`: Vite, React, TypeScript, Tailwind v4, shadcn/ui,
  lucide-react.
- `office/mockup/flutter`: Flutter, package `shadcn_ui` (its `Shad*` widgets
  and its `LucideIcons`). No Material look: no `ElevatedButton`, no ripple,
  no Material app bar.

Both must look the same, pixel for pixel where possible. This file is the
contract. If a detail is not here, the web mockup decides, and the Flutter
mockup copies it.

Mockup only: static fake data, no real editing, no backend. Clicks that
change the visible screen (tabs, dialogs, panels, screen switch, theme)
must work.

## Style

- Look: modern shadcn ("new-york" style, neutral/zinc base). Calm, flat,
  1px borders, small radius. Not Material, not Office 2010 skeuomorphic.
- Layout: the controls are at the same places as in Microsoft Office 365
  (Word, Excel, PowerPoint): title bar, ribbon tabs, ribbon with groups and
  group labels, document area, side pane on the right (like Copilot),
  status bar with views and zoom at the bottom right.
- Font: Geist Sans for UI and content, Geist Mono for cell references,
  formulas and tool-call names.
- Icons: lucide only, as vector icons, centered in their box with flex
  `items-center justify-center`. Never use text glyphs as icons
  (no `✓ → + × ›`).
- Forbidden: glow, colored shadows, gradients, emoji, purple "AI" colors,
  pulsing elements, uppercase tracked labels.
- Shadows: only the neutral shadcn `shadow-sm` on the document page, the
  slide and on popovers/dialogs.
- Language of all UI text: German.

## Tokens (light / dark)

| Token | Light | Dark |
|---|---|---|
| background | #ffffff | #09090b |
| foreground | #09090b | #fafafa |
| muted | #f4f4f5 | #27272a |
| muted-foreground | #71717a | #a1a1aa |
| border / input | #e4e4e7 | #27272a |
| primary | #18181b | #fafafa |
| primary-foreground | #fafafa | #18181b |
| accent (hover) | #f4f4f5 | #27272a |
| canvas (behind page) | #f4f4f5 | #18181b |
| page / slide / cell | #ffffff | #ffffff (the document stays white in dark mode, like Office) |
| ring | #a1a1aa | #52525b |

Type accents, used only for: the app tile, the active ribbon tab
underline, the selected cell/slide/style border.

- Docs: #2563eb
- Sheets: #16a34a
- Slides: #ea580c

AI has no own color. It uses foreground plus the `Sparkles` icon.

Radius: 8px for buttons, inputs, cards. 6px for the app tile and small
icon buttons. 12px for dialogs.

Type scale: UI 13px, ribbon small labels 12px, group labels 11px
(muted-foreground), status bar 12px, document body 15px, document H1 28px
semibold, H2 19px semibold.

## Window

Reference size 1440 x 900. All screenshots at this size.

From top to bottom:

1. Title bar, 48px
2. Ribbon tabs, 36px
3. Ribbon body, 92px
4. Work area (fills the rest)
5. Status bar, 28px

Each bar has a 1px bottom border (top border for the status bar).

### 1. Title bar (48px, padding 0 12px)

Left, gap 8px:

- App tile 28x28, radius 6, type accent background, white icon 16px:
  Docs `FileText`, Sheets `Sheet`, Slides `Presentation`. A click opens a
  dropdown: "Dokument", "Tabelle", "Präsentation". It switches the screen.
- Quick access, ghost icon buttons 28x28, icon 16px: `Save`, `Undo2`,
  `Redo2`.
- Vertical separator 20px high.
- Document name 13px medium (`Angebot Q1 2027`, `Budget 2027`,
  `Roadmap 2027`), then the extension in muted-foreground
  (`.docx`, `.xlsx`, `.pptx`).
- Badge (outline, 11px): `Lock` 12px + "Ende-zu-Ende".
- Muted 12px: `CloudCheck` 14px + "Gespeichert".

Center (absolutely centered): search input 320x32, `Search` icon at left,
placeholder "Suchen (Strg+F)", a kbd "Strg F" at right.

Right, gap 8px:

- Avatar stack, 28px avatars, overlap -6px, 2px background ring:
  "AB" (Anna Berg), "JK" (Jonas Keller), then an AI avatar (muted
  background, `Sparkles` 14px). Tooltips with the names and "KI".
- Ghost icon buttons 32x32: `MessageSquare` (Kommentare),
  `History` (Versionsverlauf, opens the history pane),
  `Moon`/`Sun` (theme).
- Primary button 32px high: `Share2` 16px + "Teilen". Opens the share
  dialog.

### 2. Ribbon tabs (36px, padding 0 8px)

Text buttons 13px, padding 0 10px. Active tab: foreground, medium weight,
2px underline in the type accent at the bottom edge. Others:
muted-foreground, hover foreground.

- Docs: Datei, Start, Einfügen, Entwurf, Layout, Referenzen, Überprüfen,
  Ansicht, KI
- Sheets: Datei, Start, Einfügen, Seitenlayout, Formeln, Daten, Überprüfen,
  Ansicht, KI
- Slides: Datei, Start, Einfügen, Entwurf, Übergänge, Animationen,
  Bildschirmpräsentation, Überprüfen, Ansicht, KI

The tab "KI" has a `Sparkles` 14px icon before the text.
Right end: ghost icon button `ChevronUp` (tooltip "Menüband reduzieren").
A click on it hides the ribbon body; `ChevronDown` shows it again.

Only the tab "Start" needs full content. Other tabs show 3 to 5 plausible
groups; they do not need to be complete.

### 3. Ribbon body (92px)

Groups in one row, padding 6px 8px. Between groups a vertical 1px border
(64px high). Each group: controls at top, group label at the bottom
(11px muted-foreground, centered).

Control sizes:

- Large button: 56 wide x 60 high, icon 20px above, label 12px below
  (max 2 lines).
- Small icon button: 28x28, icon 16px, ghost; toggled state uses accent
  background.
- Small labeled button: 28px high, icon 16px + label 12px.
- Select: 28px high, 12px text.

Docs, tab Start:

1. Zwischenablage: large "Einfügen" (`ClipboardPaste`), then a column of
   small icon buttons: `Scissors`, `Copy`, `Paintbrush`.
2. Schriftart: row 1: select "Geist" (140px), select "11" (56px),
   `AArrowUp`, `AArrowDown`. Row 2: `Bold` (on), `Italic`, `Underline`,
   `Strikethrough`, `Subscript`, `Superscript`, `Highlighter`,
   `Baseline` with a 3px color bar under it, `RemoveFormatting`.
3. Absatz: row 1: `List`, `ListOrdered`, `ListTree`, `IndentDecrease`,
   `IndentIncrease`, `Pilcrow`. Row 2: toggle group `AlignLeft` (on),
   `AlignCenter`, `AlignRight`, `AlignJustify`, then `ArrowUpDown`
   (Zeilenabstand), `PaintBucket`.
4. Formatvorlagen: 4 cards 76x56, radius 6, 1px border: "Standard"
   (active, border in type accent), "Überschrift 1", "Überschrift 2",
   "Titel". Each card shows "AaBbCc" in that style and the name 11px
   below. Then a `ChevronDown` icon button.
5. Bearbeiten: column of small labeled buttons: `Search` "Suchen",
   `Replace` "Ersetzen", `MousePointer2` "Markieren".
6. KI: large "Mit KI bearbeiten" (`Sparkles`).

Sheets, tab Start: Zwischenablage, Schriftart (shorter), Ausrichtung
(align icons, `WrapText`, `TableCellsMerge`), Zahl (select "Währung",
then `Euro`, `Percent`, decimals `ArrowLeftToLine`/`ArrowRightToLine`),
Formatvorlagen (small labeled: "Bedingte Formatierung", "Als Tabelle",
"Zellformat"), Zellen (small labeled: Einfügen, Löschen, Format),
Bearbeiten (`Sigma` "AutoSumme", `ArrowDownUp` "Sortieren und Filtern",
`Search` "Suchen"), KI.

Slides, tab Start: Zwischenablage, Folien (large "Neue Folie" `SquarePlus`,
small labeled: `LayoutTemplate` "Layout", `RotateCcw` "Zurücksetzen",
`Rows3` "Abschnitt"), Schriftart, Absatz, Zeichnen (grid of shape icon
buttons: `Square`, `Circle`, `Triangle`, `ArrowRight`, `Minus`, `Type`),
Anordnen (small labeled: "Anordnen", "Schnellformat"), Bearbeiten, KI.

### 4. Work area

Left: document area, flex 1, background canvas.
Right: side pane 360px, background, 1px left border. It shows the
AI pane by default, or the version history.

#### Docs

- Horizontal ruler 24px over the page width (ticks every cm, numbers every
  2 cm, muted-foreground 10px, light grey margin zones).
- A4 page 794 wide, centered, 24px from the ruler, white, 1px border,
  shadow-sm, padding 96px. Vertical scroll.
- Content (German, text color #09090b):
  - H1 "Angebot: Website-Relaunch"
  - Meta line muted 13px: "Für Muster GmbH · Stand 22.12.2026 · Version 3"
  - H2 "1. Ausgangslage", one paragraph.
  - H2 "2. Leistungen", a bullet list with 4 items.
  - H2 "3. Preise", a table (Leistung | Aufwand | Preis), 4 rows plus a
    sum row in semibold, 1px borders, header row muted background.
  - One paragraph with an AI suggestion: a deleted part with red
    (#dc2626) strikethrough and light red background, an inserted part
    with green (#16a34a) underline and light green background.
  - A comment marker in the right margin: small avatar "AB" + 1 line
    text in a card.

#### Sheets

- Formula bar 36px over the grid: name box 88px (mono "C7"), separator,
  icon buttons `X`, `Check`, then "fx" in italic serif-free mono, then the
  input with mono text "=SUMME(C2:C6)".
- Grid: column header row 24px (A to M, muted background, 12px centered),
  row header column 44px (1 to 30). Cells 100x24, 13px, 1px border
  #e4e4e7. Numbers right aligned.
- Data from A1: header row bold "Monat, Umsatz, Kosten, Gewinn, Marge";
  rows Jan to Dez with euro values like "34.500 €" and margins like
  "18,4 %". Row 14: "Summe" bold.
- Selected cell C7: 2px border in the type accent, small 6px square fill
  handle at bottom right. Column header C and row header 7 get the
  accent tint (accent at 12% opacity) and the accent text color.
- Sheet tab bar 32px at the bottom of the grid: `Plus` icon button,
  tabs "Budget 2027" (active: background, border, bottom accent line),
  "Kosten", "Diagramme". Right side, muted 12px:
  "Mittelwert: 34.358 € · Anzahl: 12 · Summe: 412.300 €".

#### Slides

- Left rail 200px, background, 1px right border, vertical scroll: 6
  thumbnails 16:9 (168 wide), number at left in muted 12px. Active
  thumbnail (slide 2): 2px ring in type accent.
- Center: the slide 16:9, as large as fits with 32px margin, white,
  shadow-sm. Slide 2 content: title "Roadmap 2027", 3 columns with a
  quarter label ("Q1", "Q2", "Q3/Q4") and 2 to 3 short lines each, simple
  flat shapes (thin lines, small filled circles in the type accent).
  The title text box is selected: 1px accent border with 8 square
  handles 8x8 (white fill, accent border).
- Under the slide: notes box 96px high, 1px border, radius 8, placeholder
  "Klicken Sie, um Notizen hinzuzufügen".

#### AI pane (360px)

- Header 44px: `Sparkles` + "KI-Assistent" 13px semibold, right:
  ghost icon buttons `Ellipsis`, `X`.
- Messages (scroll), padding 16px, gap 12px:
  - User bubble (muted background, radius 12, right aligned, max 85%).
  - AI answer as plain text with a small `Sparkles` avatar.
  - A "change card" (1px border, radius 8): header "3 Änderungen
    vorgeschlagen", list of changes as tool-call rows: `Check` 14px in
    #16a34a + mono 12px tool name (`doc_replace_block`) + muted target
    (`b12`). Footer: primary button "Alle übernehmen", outline button
    "Ablehnen".
- Composer at the bottom, padding 12px: a box with 1px border, radius 12:
  textarea 2 lines, placeholder "Frag die KI oder beschreibe eine
  Änderung …". Bottom row: ghost icon `Paperclip`, a small select
  "GLM 5.3 Flash", and at the right a primary icon button 28x28 `ArrowUp`.

Texts per screen:

- Docs: user "Kürze den Preisteil und füge eine Zahlungsbedingung hinzu."
  Tools: `doc_replace_block b12`, `doc_insert_after b14`,
  `doc_replace_block b15`.
- Sheets: user "Füge eine Spalte mit der Marge in Prozent hinzu."
  Tools: `sheet_set_cells E1:E13`, `sheet_format E2:E13`,
  `sheet_set_cells E14`.
- Slides: user "Mach aus Folie 2 eine Roadmap mit drei Spalten."
  Tools: `slide_set_element title`, `slide_add_element col-1..3`,
  `slide_render 2` (this last one shows a 120px wide thumbnail image of
  the slide in the card).

#### Version history pane (replaces the AI pane)

- Header 44px: `History` + "Versionsverlauf", `X` right.
- Groups "Heute" and "Gestern" (11px muted label).
- Entries 56px: avatar 24px, name 13px medium, time muted 12px, one
  summary line muted 12px. AI entries have the AI avatar and a small
  outline badge "KI".
  - KI · 18:42 · "Preisteil gekürzt (3 Änderungen)" (selected: accent
    background)
  - Du · 18:30 · "Abschnitt Leistungen ergänzt"
  - Anna Berg · 16:05 · "Kommentar zu den Preisen"
  - Gestern: Jonas Keller · 14:12 · "Dokument aus Word importiert"
- Footer: primary "Diese Version wiederherstellen", outline "Vergleichen".

### 5. Status bar (28px, padding 0 12px, 12px muted-foreground)

Left, separated by 16px:

- Docs: "Seite 1 von 3", "412 Wörter", "Deutsch (Deutschland)"
- Sheets: "Bereit", "Deutsch (Deutschland)"
- Slides: "Folie 2 von 6", "Deutsch (Deutschland)"
- Then for all: `Lock` 12px "Ende-zu-Ende verschlüsselt",
  `CloudCheck` 12px "Offline verfügbar".

Right:

- View icon buttons 24x24 (active one has accent background):
  Docs `BookOpen`, `FileText` (on), `Globe`; Sheets `Table` (on),
  `FileText`; Slides `RectangleHorizontal` (on), `LayoutGrid`,
  `Presentation`.
- Separator, then zoom: `Minus`, slider 120px, `Plus`, "100 %"
  (40px, right aligned).

## Share dialog

Modal 480px wide, radius 12, padding 24, shadcn dialog with overlay.

- Title 16px semibold: "„Angebot Q1 2027" teilen"
- Description muted 13px: "Nur Personen mit dem Link und dem Schlüssel
  können das Dokument öffnen. Unser Server sieht den Inhalt nie."
- Input "Namen oder E-Mail hinzufügen" with button "Einladen".
- "Personen mit Zugriff" label 12px muted, then 2 rows: avatar, name +
  email muted, select at right: "Du" row shows "Besitzer" text;
  "Anna Berg" shows select "Kann bearbeiten".
- Separator.
- "Link" label. Row: read-only input mono 12px
  "docs.chuk.chat/d/8f3k2q#k=••••••" + outline button `Copy` "Kopieren".
- Row: "Jeder mit dem Link" + select "Kann lesen" (options: Kann lesen,
  Kann kommentieren, Kann bearbeiten).
- Row: label "Passwort verlangen" + description muted "Der Schlüssel wird
  mit dem Passwort geschützt." + switch ON. Under it: password input with
  dots and an `Eye` icon button inside at the right.
- Row: "Ablaufdatum" + switch OFF.
- Footer: left muted 12px `Lock` "Ende-zu-Ende verschlüsselt", right
  primary button "Fertig".

## Start state and deep links (for screenshots)

Both mockups accept the same three settings:

- app: `docs` | `sheets` | `slides` (default `docs`)
- overlay: `none` | `share` | `history` (default `none`)
- theme: `light` | `dark` (default `light`)

Web: URL query, for example `/?app=sheets&overlay=share&theme=dark`.
Flutter: `--dart-define=APP=sheets --dart-define=OVERLAY=share
--dart-define=THEME=dark`.

## Screenshots (required)

Size 1440x900. Headless only, never on the owner's screen:
web with headless Playwright, Flutter with a private Xvfb display
(`Xvfb :77 -screen 0 1440x900x24`, the window full size, capture of
that display only).

Save to `_scratch/office-mockup/<web|flutter>/`:

- `1_docs.png` (app=docs)
- `2_sheets.png` (app=sheets)
- `3_slides.png` (app=slides)
- `4_share.png` (app=docs, overlay=share)
- `5_history.png` (app=docs, overlay=history)
- `6_docs_dark.png` (app=docs, theme=dark)
