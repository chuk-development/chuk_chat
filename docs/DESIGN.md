# The design of this app

One language, everywhere. The app is Material 3 Expressive with its own icon set
and its own screen frame. Every screen that breaks a rule below is a bug, and
that includes screens that shipped before this file existed.

This is a working rulebook, not a mood board. Read it before adding UI, and run
the checklist at the end before calling a screen done.

**Official Material 3 Expressive is the reference (owner, 2026-11-10).** Every
component looks and moves the way Google specifies it on m3.material.io. Use
the skill `m3-expressive-flutter` (`~/.claude/skills/m3-expressive-flutter/`)
to read the official spec and map it to Flutter. Prefer the official Flutter
pieces in `package:material_ui` (`MaterialShapes`, `MaterialShapeBorder`,
`Springs`). Where a rule in this file contradicts the official guideline,
change this file in the same commit. Open work and its order:
`docs/M3E_AUDIT.md`.

**Which document wins.** Since 2026-09-28 the Agents build draws chuk_chat's
own components (`docs/AGENTS_UI_UNIFY.md`). Where this file and
AGENTS_UI_UNIFY.md disagree, AGENTS_UI_UNIFY.md wins, and the code it
describes is the reference. The sections below were aligned to it on
2026-10-05 (UI audit, `docs/UI_AUDIT_2026-10-05.md`, D-1).

## 1. Why this exists

Screens were built one at a time, each in its own idiom: round buttons here,
stadium buttons there, a glow on the send button, a blur across the top of the
chat, a Save action that was a green text link in the middle of a document, four
different back arrows. Each was defensible alone. Together they read as an app
assembled from parts of other apps.

## 2. The frame: `FloatingAppBar` (settings-style pages) and `ExpressiveScreen`

Settings-style pages (every settings page, the agent page, the model page,
Host & activity) use chuk_chat's frame: `FloatingPageScaffold`
(`lib/shared/layout/floating_page_scaffold.dart`) with a `FloatingAppBar`
(`lib/shared/layout/floating_app_bar.dart`) and a `SettingsListView` with the
`Expressive*` rows.

**Every page with a header uses `FloatingPageScaffold`.** It fixes the body
behind the header and the page colour, so the fade always matches. Never a
`Scaffold` with an `appBar:`, never a Material `AppBar`.
`test/repo_checks/floating_page_scaffold_test.dart` fails on both. A body
that does not extend on its own puts `floatingHeaderInset(context)` inside
its scroll view. That is what
AGENTS_UI_UNIFY.md (section 5) decided; there is one settings look for both
halves.

**One settings pattern** (CHAT-29, both halves). Every settings menu is
the same thing: a `FloatingPageScaffold` page with a `FloatingAppBar`, a
`SettingsListView` and the `Expressive*` rows and sections
(`lib/features/settings/widgets/expressive_settings.dart`). Only the container changes, and
it changes with the window, not with the half. On a phone the page is
pushed full screen. On a desktop window it opens in the settings modal,
the centred panel of the Chat settings (`SettingsModalFrame`); its own
navigator keeps the pages it opens inside the panel, and its header ends
in the close chip. Open every settings page with `openSettingsSurface`
(`lib/features/settings/widgets/settings_surface.dart`); never push a settings page with a
bare `MaterialPageRoute` and never show one in a sheet or a dialog.
**Agent settings on a desktop window are the exception: they open in the
right side pane next to the thread** (the details pane, like Grok Bot;
owner, CHAT-54). The agent pill in the thread header, "Settings" in the
"…" menu, the roster row's "Profile" and the pane's gear all land there.
The pane runs its own `SettingsSurfaceNavigator`, so a row in it (Model,
Profile, Host & activity, ...) opens its page inside the pane. The Chat
(app) settings stay in the centred modal. A phone has no room for a side
panel: there the agent settings stay a full page. Confirm dialogs
(delete?), pickers, editors of one item and viewers stay dialogs or
sheets: they are not settings menus.
Inventory and decisions: `docs/notes/implemented/SETTINGS_UNIFY_2026-11-12.md`.

**One header on every agent sub-page** (bead chuk_chat-8hz4): the agent
page, Host & activity, Permissions, Skills, connectors, Mail, Files, the
model page, Control Rooms and the pairing page all use `FloatingPageScaffold`. The back target is always the bar's round
back chip (a page that needs a different back action passes a
`FloatingHeaderButton` with the same arrow as `leading`), the title is always
the pill on the left, and the bar draws no fill. Never a second back button
in a body, never a tinted bar.

**Which screen owns what** (agent settings). Each thing has one owner; every
other screen links to it with one row, never a copy:

| Thing | Owner |
|---|---|
| Name, role, picture, brief | `AgentProfileEditPage` |
| Model | `AgentModelPage` (the `AgentModelTile` row opens it) |
| Permissions, approvals, weekly budget | `MobileAgentPermissionsPage` |
| Skills (host skills, on or off) | `AgentsSkillsSettingsPage` |
| Connected apps | `McpConnectorsPage` |
| Mail | `AgentMailboxPage` |
| Last run, tokens, cost, runtime, sandbox | `AgentHostActivityPage` (`AgentControlPanel`), a page on every form factor |
| Files | `ChatDocumentsPanel` |

The agent settings are ONE content, `AgentSettingsView`
(`lib/features/agents/screens/mobile_agents_settings_page.dart`). A phone, and a wide window
that opens the agent from the chat pill or the roster, shows it as a page
(`MobileAgentsSettingsPage`, the shared transparent header). The desktop
details pane shows the same content under the pane's floating header
("Settings"). **The default view is short (owner, CHAT-152):** the face and
the name, then one group with only what a normal user needs: profile,
permissions (what it may do on the computer), connected apps (global, one
row), schedules and automations, files and the screen. Everything else is
in the closed "Advanced" fold, in this order: the model (Auto by default),
skills, API keys, logins, make main agent, mail, the host, host and activity,
checkpoints, the conversation switches, the app's own pages (phone only:
the desktop has them in the sidebar), then hide and remove. The pane has no
Chat button: the chat is open next to it. There is no messenger channel:
Telegram is not supported.

`ExpressiveScreen` (`lib/shared/expressive/expressive_screen.dart`) stays for the
full-screen viewers it already frames (document, image, browser view, the
install page). The rules below apply to it. Never a bare
`Scaffold` with a Material `AppBar`.

```dart
ExpressiveScreen(
  title: 'Connectors',
  actions: <Widget>[FloatingHeaderButton(hugeIcon: HugeIcons.plusSign, onPressed: …)],
  builder: (BuildContext context) => ListView(
    padding: EdgeInsets.fromLTRB(
      16,
      MediaQuery.paddingOf(context).top + 8,   // already includes the bar
      16,
      MediaQuery.paddingOf(context).bottom + 24,
    ),
    children: …,
  ),
)
```

- **`builder`, not `child`.** The frame grows the media query by the height of
  its bars; a page built outside that builder would read the window's inset and
  its first row would sit under the title.
- **Back**: left, the settings header's round back chip
  (`FloatingHeaderButton`, `Icons.arrow_back_rounded`). There is no second back
  button in a body, and no page draws its own arrow. `showBack: false` only
  where there is nowhere to go back to (a tab inside the home).
- **Title**: left aligned, in the floating title pill, 15 px, weight 800 — the
  same pill as `FloatingAppBar` and the chat. One line, ellipsised in the
  MIDDLE when it is a file name, so the extension survives (`_MiddleEllipsis`
  in `chat_document_view.dart`).
- **Actions**: right, `FloatingHeaderButton`s, same chip as back.
- Content scrolls UP BEHIND the bar. That is the whole point of the veil.

### 2.1 The component library: `lib/shared/components/components.dart`

One import for the chrome. Every header, close and overlay target in the app
comes from here, so a button looks the same on every page. The settings
header is the reference.

| Case | Widget |
|---|---|
| Back, close, any header action; any target over an image, map, video, remote screen or canvas; the close of a sheet, dialog or side pane | `FloatingHeaderButton` — 42 px opaque circle in `FloatingChromeSurface.fillOf`, 22 px glyph centred, 48 px press |
| The one target on a bar that is on or ready (live call, save in an edit) | `FloatingHeaderButton(accent: true)` |
| A feature that is not ready yet but explains itself on tap | `FloatingHeaderButton(parked: true)` |
| Work in progress on the target itself (a download running) | `FloatingHeaderButton(busy: true)` — spinner in place of the glyph, tap off |
| An overflow menu in a header | `FloatingHeaderButton(icon: Icons.more_vert)` + `showAnchoredMenu`, never a `PopupMenuButton` |
| Settings-style page header | `FloatingPageScaffold` + `FloatingAppBar` (title optional: no title, no pill) |
| Full-screen viewer frame | `ExpressiveScreen` (same chips, same pill) |
| A label floating over media (model name over an image) | `FloatingChromeSurface` pill |
| The accent "new chat" button | `AccentIconButton` |
| A target inside page content (a card or row action) | `ExpressiveIconButton` (squircle) — not in headers or overlays |
| A bottom sheet, and its dialog on a wide window | `showAppSheet` + `AppSheetFrame` (§2.3) |
| A menu of actions as a sheet | `showMenuSheet` with `MenuActionRow`s |
| A search field, on any surface | `AppSearchField` (`PinnedSettingsSearchBar` under a page header) |
| A choice from a list | `showSearchablePicker`; its row is `AppPickerRow` |
| A logo from the network (a provider, a model) | `RemoteLogoTile` (`lib/shared/icons/remote_logo_tile.dart`) |

`ChromeChip` (Agents chat header) and the inbox bar chip are thin wrappers
over `FloatingHeaderButton`; do not add a fourth copy. **Never transparent**:
no bare `IconButton` glyph and no half-alpha fill in a header or over media —
a bare X over a light map or a photo disappears. In a bar, take the chip's
3 px slop out of the margins (7 px edge instead of 10, 5 px gap instead of 8)
so the painted chips keep the settings header's spacing.

### 2.2 One header, one list item (owner, 2026-11-20)

The owner found two faults on many screens. A row showed one shape on hover
and a different shape when pressed or selected. Text that scrolled under a
page header stayed legible next to the title. Two shared parts in
`lib/shared/components/` now remove both faults. Use them. Do not copy them.

**The page header.** `FloatingAppBar` is the one header row: the back chip
on the left, the title pill, the actions, and in a settings surface the
close chip on the right. Settings pages, pane pages
(`SettingsSurfaceNavigator`), full-screen viewers (`ExpressiveScreen`) and
the document reader all draw it. The title style is
`pageHeaderTitleStyle(theme)`: 15 px, weight 800, the app font.

**The header material.** `PageHeaderBackdrop`
(`lib/shared/components/page_header.dart`) is behind every header and behind
`TopVeil`. It blurs what scrolls under it (`kPageHeaderBlur`) and puts the
page colour over the blur (`kPageHeaderTint`, 0.82). With nothing under
it, it looks like the page. With text under it, the text is a soft shadow
and you cannot read it. It takes the taps on its area.

**The list item.** `StateSurface`
(`lib/shared/components/state_surface.dart`) is the interactive surface of a
row: sidebar items, settings rows (`ExpressiveTile`), menu rows
(`MenuActionRow`), the settings rail, the phone menu tiles. It has one
`borderRadius`. Rest, hover, focus, press and selection all paint in that
shape. The state layer is `listItemStateLayer(theme)`: `onSurface` at 8 %
for hover, 10 % for focus and press. A press can shrink the row a little
(`squeeze`). A press never changes the corners.

**Shape tokens.** A group of rows uses `listItemRadius(index:, length:)`:
outer corners `kListItemRadius` (20, `kRadiusXl`), joints
`kListItemJointRadius` (6), gap `kListItemGap` (3). The settings group and
the sidebar block use the same numbers.

**The check.** `test/repo_checks/ui_library_test.dart` fails on a
`SliverAppBar` or a `BackdropFilter` outside the library. It also counts
`InkWell`, `InkResponse` and `ListTile` per file against
`test/repo_checks/ui_library_baseline.json`. A count may only go down. When
you move a row to `StateSurface`, lower the baseline
(`UI_LIBRARY_WRITE=1 flutter test test/repo_checks/ui_library_test.dart`).

### 2.3 Sheets, pickers, search (owner, CHAT-446)

Two pickers did the same job and looked like two apps. Now each part exists
once, in `lib/shared/components/`. Do not build a second one.

**The sheet.** Open every sheet with `showAppSheet`. The fill is
`surfaceContainerLow`. The top corner is `kMenuSheetRadius` (36). The handle
is `MenuSheetHandle`. The sheet is at most 80 % of the window high, and it
stays above the keyboard. On a wide window the same content is a centred
dialog (480 px, corner `kRadiusDialog`) with a close chip.

- **`AppSheetFrame`** draws the inside: the title, an optional pinned header
  (the search field), the content, and an optional pinned footer (the
  buttons of a form). The content scrolls under a soft fade. No row is cut
  hard.
- **The title** has one style: `sheetTitleStyle` (18 px, weight 700). The
  title of an `AlertDialog` gets the same style from the dialog theme.
- **One left edge.** The title, a form and the leading slot of every row
  start at 24 (`kAppSheetGutter`). The search field and the selection of a
  row start at 12.
- **Text fields** on a sheet get the fill `surfaceContainerHigh` from the
  sheet. Do not set it again.
- **No Cancel button** on a picker, a menu or a form. The user swipes down,
  taps outside, or uses the close chip. A question ("Delete?") keeps its two
  answers.

**The search field.** `AppSearchField` is a pill, 44 px high. Its fill is one
visible step off the surface behind it, on a page, a sheet and a dialog.
Do not give it a fill. Pass `surface` only when a plain coloured box is
behind it.

**The picker row.** `AppPickerRow` is at least 52 px high on touch (44 with a
mouse). It has a leading slot of 24, a label (16 px, weight 500) and a quiet
subtitle. The chosen row has the fill `m3.selection` and a check at the end.
Its label keeps the full text colour: a grey label on a grey pill looks
switched off. An action is not a choice: use `MenuActionRow` for it.

**The picker.** `showSearchablePicker` puts the three together. On a phone it
is a sheet. On a wide window it is a panel at the control that opened it, or
a centred dialog with `anchored: false`.

**Logos.** `RemoteLogoTile` gives all logos one size. An app icon fills the
tile. A bare mark is trimmed, scaled to one size and put on a light fill, or
on a dark fill when the mark is almost white.

**Dialogs** take shape, fill and title style from the dialog theme. Do not
pass `shape` or `backgroundColor` to an `AlertDialog`. The main button is a
`FilledButton`. The colour of a destructive button is `colorScheme.error`.

`test/repo_checks/ui_library_test.dart` fails on a `showModalBottomSheet`
outside the component and on a text field with a search glyph outside
`AppSearchField`.

## 3. The veil, top and bottom

`lib/shared/expressive/top_veil.dart`. Since 2026-11-20 the top veil stands on
the header material (`PageHeaderBackdrop`, §2.2) with a short fade under
it. The gradient below is only the bottom veil and `topVeilDecoration`.

- Top: `surface` at alpha 0.78 → 0.58 → 0.26 → 0, stops 0 / 0.36 / 0.74 / 1.
  Heaviest behind the status bar, gone below the row.
- Bottom (`BottomVeil`): the mirror, for the floating navigation.
- Use `topVeilDecoration(scheme)` directly when a surface places its own bar (a
  pinned `SliverAppBar`, for example).
- The only other translucency in the chrome is the agent pill in the chat
  header: `surface` at 0.72 with an `outlineVariant` border.

## 4. Navigation

Phone (owner's design, 2026-11-05): no drawer and no bottom navigation bar.
`lib/app/shell/mobile/mobile_top_bar.dart` is the one top bar of both
halves: the menu chip, the Home | Chats | Sidekicks switch and the add
button. No half has a second row (Chats: owner, 2026-12-19; Sidekicks:
owner, 2026-12-28, CHAT-447). The transcript starts under the one row.
A horizontal swipe (`swipe_chat_pager.dart`) moves to the previous or next
place. The composer is always at the bottom.

**The composer names the Sidekick** (CHAT-447). In a Sidekick thread and in a
group, the pill of the action row shows the face and the name
(`sidekick_composer_pill.dart`). In a chat, the same pill shows the model. A
tap on the Sidekick pill opens a panel above the composer: the Sidekick with
"Settings" on top, then its schedules, files and screen, then the other
Sidekicks to switch to. A long press opens the settings directly.

The menu chip opens the sidebar for the active half of the app.

The filter control above a list (`ConnectedGroup`) is one pill, the selected
segment a filled capsule in `primary` with `onPrimary`.

## 5. Icons

**One set: HugeIcons (free, MIT).** The SVGs live in
`assets/icons/hugeicons/`, are registered in `pubspec.yaml` and ship inside
the build. Nothing is fetched at run time and no icon package is a dependency.
The licence sits next to the assets.

Adding an icon:

1. Put its name in `WANTED` in `tool/generate_hugeicons.py`.
2. Run `python3 tool/generate_hugeicons.py <unpacked @hugeicons/core-free-icons>`.
   The script rewrites every listed SVG; keep only the new files if a newer
   package version changes existing ones.
3. Add the constant to `lib/shared/icons/huge_icon.dart` (the name is the
   file stem). `lib/shared/icons/huge_icon.dart` only re-exports it.

Using one:

- `HugeIcon(HugeIcons.sheet, size: 20, color: …)` — behaves like `Icon`.
- `ExpressiveIconButton(hugeIcon: HugeIcons.share01, …)` for a target.
- `AppIcon(Icons.download)` where a call site already holds an `IconData`: it
  looks the glyph up in `lib/shared/icons/icon_map.dart` and draws the app icon,
  falling back to Material when the table has no entry. **New code should not add
  Material glyphs** — extend the table or name the HugeIcon directly.

The table deliberately collapses synonyms: every "close" is one icon, every
"edit" is one icon, `chevron_right` and `arrow_forward` are the same arrow. Two
screens must not pick different glyphs for the same idea.

A lab logo is a brand mark, not an icon, so it does not break the one-set rule.
The model menu shows one in front of each model (`ModelLogo` in
`lib/shared/icons/model_logo.dart`): the same SVGs as the website, bundled in
`assets/model_logos/`, drawn 14 px in the 18 px icon column as a one-colour
silhouette in the colour of the row's name. A lab with no logo keeps the empty
slot, so the names stay in line. The lab comes from the model id prefix
(`moonshotai/…`); add a lab in `kModelLogoByLab`.

File kinds get their own glyph and their own colour, read from the extension
first and the mime type second (`FileKind` and `FileKindTile` in
`lib/shared/expressive/file_kind.dart`, used by the file message and the files
list). The colour is a fixed hue per kind on a quiet tonal tile (PDF red,
sheet green, document blue, slides orange, code purple, archive amber,
image pink, video violet, audio cyan), flat, no glow. The glyphs: sheet for tables, text for markdown,
braces for JSON, source-code for markup and code, terminal for shell, pdf,
presentation, zip, database, image, video, book.

## 6. Shape and radius

| Element | Shape |
|---|---|
| Header / overlay icon action (back, close, share, save, screen, files) | `FloatingHeaderButton`, 42 px circle, 48 px press (§2.1) |
| Icon action inside page content | `ExpressiveIconButton`, 48 px, corner ≈ size × 0.34 |
| Labelled action | `ExpressiveButton`, same corner family |
| Navigation pill / filter pill | `PillGeometry` — outer 30, segment capsule 22, inset 8, segment height 44, whole pill 60. Both controls read those numbers from `lib/shared/expressive/pill_geometry.dart`; the outer radius is half the outer height, so the curves are concentric and the end segments follow the shell. A segment takes 4 of the ring above and below as tap slop, so what a finger hits is 52 even though the capsule paints 44. A pill segment SELECTS ON POINTER DOWN (`MorphTap(instant: true)`) — a recognised tap is lost to the list the pill sits over — so a press springs and fills at once and never draws an outline for a selection that has not happened. |
| Card, attachment row, panel | 14–18 |
| Bottom sheet | top corners 36, `kMenuSheetRadius` (§2.3) |
| File message row | 18, full lane width |
| Dropdown, overflow menu, long-press action sheet | `MenuTileGroup` (`shared/widgets/menu_tile_group.dart`) — the official M3 Expressive vertical menu: each group is ONE container (`surfaceContainerLow`, corner 20, a small neutral shadow in the light theme and a translucent hairline in the dark one, 4 inset top and bottom), groups split by a 4 gap instead of a divider line (the spec allows one or two gaps per menu), no outline. Row ink and the selected pill sit 4 in from the container edge with corner 16. The chosen row is the vibrant selection: `tertiaryContainer` pill, `onTertiaryContainer` content, emphasized label, a check leading it (or after the label when the row has a logo). The menu expands from its anchor on the spatial default spring. The anchored dropdown and the message menu share this surface. |
| Dialog | `kRadiusDialog` |
| Chat bubble | chuk_chat's bubble (`lib/features/chat/messages/bubble/layout.dart`): user bubble 16, the tail corner 5 on the last bubble of a run. The AI answer has no bubble in chuk_chat and a bubble of the same shape in an Agents thread (§9). `shared/expressive/bubble_shape.dart` (22 / 7) is no longer drawn by the thread. |
| Agent face | the expressive silhouette family (`shared/expressive/shapes.dart`) |

Never a bare `IconButton`, `IconButton.filledTonal` or `CircleAvatar` in a new
surface: they are the old idiom and they do not match what sits next to them.

### 6.1 Radius by height

The table above wins for the shapes it names. For every other surface, take
the corner from the scale in `lib/shared/theme/constants.dart`. Do not write a new literal
such as 6, 7, 9, 10 or 18.

| Height of the element | Corner | Constant |
|---|---|---|
| Below 20 (key cap, inline code, small badge) | 4 | `kRadiusXs` |
| 20 to 28 (compact chip, small button) | 8 | `kRadiusSm` |
| 32 to 40 (button, field, one-line row) | 12 | `kRadiusMd` |
| Code block, diff, grouped content | 16 | `kRadiusLg` |
| Independent card | 20 | `kRadiusXl` |
| Main surface (dialog, panel, composer) | 28 | `kRadiusXxl` |

- `radiusForHeight(h)` gives the corner for a height. Use the height that
  the design gives the element. A card that grows with its content stays a
  card.
- **Inner = outer − inset.** A surface inside another surface, with the same
  centre, gets `innerRadius(outer, inset)` = max(0, outer − inset). Example:
  outer 16, inset 4, inner 12. A header inside a 1 px border of a corner 8
  gets 7. A separate card inside a surface takes its own step of the scale;
  do not subtract the padding of the parent.
- A fill or a hover that touches the edge of its container uses the corner
  of the container (clip it), not a second corner.
- Where a border and a shadow only separate a surface from the page, use one
  hairline (0.5 to 1 px, `outlineVariant`) and no shadow.
- Circles and pills keep their shape (`kRadiusPill`, `BoxShape.circle`).

## 7. Colour

- The app theme owns surfaces and text. A screen never tints a surface.
- One accent for the whole app: the user's. There is no per-agent accent
  inside a thread (`AgentTheme` was deleted, AGENTS_UI_UNIFY.md, Result A).
- An agent's own colour is for its face only. It comes from `agentAccent`:
  the one the user picked, else a hue from `kAgentAccents`. Never a raw
  hash-to-hue — that put two agents in the same teal.
- Fixed saturation and lightness, so a white monogram always has contrast.
- **On an accent fill** (selected pill, filled button, switch thumb, user
  bubble) the text and glyph colour is `colorScheme.onPrimary`, or
  `readableOnFill(fill, iconFg)` for a fill that is not exactly `primary`
  (`lib/shared/theme/theme_extensions.dart`). Rule: the user's icon colour stays
  unless it is below 2.5 : 1 on the fill; then black or white, whichever reads
  better. White on an orange accent stays white; the near-white default on the
  pastel blue default becomes black.
- **The accent as a text or icon colour** on a surface (a selected name, a
  sidebar glyph, an accent time stamp, a text button) is
  `Theme.of(context).accentForegroundOn(surface)`: the accent itself when it
  reaches 3 : 1 there, else the same hue moved towards black (light mode) or
  white (dark mode). Fills keep `primary`.

## 8. Effects

- **No glow.** No coloured `BoxShadow`, ever — not under the send button, not
  under a presence dot, not under a chip. A shadow is neutral and small, or it is
  not there.
- **No gradient on a control.** Buttons are flat fills.
- Translucency only where content has to stay readable underneath: the veils and
  the agent pill. Nothing decorative.
- Motion is the official M3 Expressive spring scheme (`shared/expressive/motion.dart`,
  values from `material_ui` `Springs`): spatial fast for a press or a thumb,
  spatial default for menus and sheets, spatial slow for full-screen moves,
  effects springs (no overshoot) for colour and opacity. `SpringCurve` turns a
  spring into a curve where an API only takes a curve. Nothing pulses
  forever: an animation says something is happening and then stops. The one
  exception is the loading indicator while it is on screen.

## 9. Messages and files

### Bubbles: a run is one group

Every messenger draws a run of consecutive messages from one sender as ONE
group. The thread does the same. The bubble itself is chuk_chat's
(AGENTS_UI_UNIFY.md, Result B).

- **Corners.** In chuk_chat the user bubble is 16 on every corner; the last
  bubble of a run gets a 5 tail corner at the bottom on the sender's side
  (`message_bubble/layout.dart`), and the AI answer is plain text with no
  bubble. **An Agents thread (CHAT-256, owner 2026-12-11):** every answer
  bubble has the same shape, 22 on all four corners, and the same gap above
  it (`_kAgentsAnswerGap`, 6), whatever stands before it. The run grouping
  (CHAT-152) counted rows that draw nothing, so two answers in a row came
  out with different corners and gaps. Only the blocks of ONE message (an
  answer and the files under it) still join, 7 where they touch. A group
  (CHAT-286) draws the same uniform bubbles; a run of one member is named
  once by a small sender row above its first answer (face 18 + name in
  `labelMedium`, `onSurfaceVariant`; the member colour only in the face).
- **Groups open like a Sidekick (CHAT-286).** No route of their own: on a
  phone the group takes the thread's place (its pill in the
  composer opens its details, back goes to Home); on a desktop window it fills
  the centre pane under the Sidekick header (`RoomChromePill` + the details
  chip, no close chip). Same composer as a Sidekick. The members' `@handles` and `@all` are marked in every message
  and while typed (`mention_text.dart`: own colour, weight 700, a 14 %
  tint behind; never a link).
- **A turn that is still working (CHAT-256).** Its typing dots are the next
  message coming: their own pill under the last answer, never inside a
  finished answer bubble. The answer row of a live stream draws them under
  its text; when no answer is being written on this screen (a thread or
  computer switch, a remount, a replay) the transcript ends in them as long
  as the run ledger says the thread runs (`hostRunActive`, phone and
  desktop). No model id, no provider and no "N sources" pill under an
  Agents answer; the time it took stays.
- **Agents thread = messenger (owner, 2026-11-12, CHAT-52).** Every message is
  its own bubble. The user's bubble is right, in the agent's colour
  (`AgentThreadAccent` above the chat screen, `agentAccent`), text
  `readableOnFill`, no border. Every answer is a bubble on the left in the
  shape and colours of chuk_chat's user bubble (`m3.userBubble`,
  `m3.onUserBubble`, the hairline, tail bottom left). Several answers are
  several bubbles. Pictures are their own tiles under the bubble. Copy,
  reply and react are not a pill under every bubble. On Android and iOS
  they sit in the messenger menu (long press). A desktop OS has no
  messenger menu at all (owner, 2026-12-05): react, reply and copy show
  beside the bubble while the mouse is over it, centred on it
  (`AgentsBubbleHoverActions`); react opens a small emoji popover at the
  button (`reaction_popover.dart`), no scrim, no blur.
  Only the final answer text is in the bubble. The turn's work (thinking,
  tools, interim lines like "I'll check the mailbox") folds into the one
  work block above it ("Thought for 13s ›"). A turn with no answer text
  draws no bubble at all, and an empty action row draws nothing (CHAT-67,
  CHAT-69). Bubbles read in the app font, not the chat font picked for
  answers, which can be a monospace face (CHAT-70).
- **Automation runs in an Agents thread (CHAT-68).** The fired automation
  ("Schedule …", the wake line) is not a row. A quiet run ("No change")
  leaves nothing in the thread. A run with a result is a normal answer
  bubble under its time line. A failed or stopped run is one quiet status
  line (`agentsNotice` rows, `isAgentsRunNoticeRow`).
- **Gaps.** Inside a run `kBubbleGapInGroup` = **3**; between two runs
  `kBubbleGapBetweenGroups` = **14**. Nearly five times as much air, so the eye
  sorts the thread into groups before it reads a word. The gap is a TOP margin
  only — a block never adds air below itself, or the two numbers stop being the
  two numbers.
- **What breaks a run** (`messageStartsRun` in `chat_ui_helpers.dart`, the one
  place both chat screens read): a different sender, a day divider, or a pause
  longer than `kBubbleGroupPause` = 15 minutes. The day divider reads the same
  rule, so a divider can never land inside a connected group.
- **A message can draw several blocks** — an answer, then the document it
  wrote, then a file. They are all the same sender still talking, so they are
  blocks of that run: `bubblePositionInStack` gives the first block the run's
  top corners and the last one its bottom corners, and everything between is
  square-ish on both ends.
- **Time lines (owner, 2026-11-12, CHAT-30, CHAT-53).** An Agents thread
  shows time like a messenger: one quiet centred line with the day and the
  time ("Today 8:39 PM", "Yesterday 9:03 AM", "Wed, Nov 4 8:39 PM", the
  year when it is another year) above the first message of a day and above
  the first message after a pause of `kTimeDividerPause` (1 hour)
  (`MessageTimeDivider`, `lib/features/chat/messages/message_time_label.dart`;
  `messageOpensTimeDivider` in `chat_ui_helpers.dart`). No bubble carries
  its own stamp. A chuk_chat chat draws no time line.
- **Retry and Resend (CHAT-32).** No message offers Resend. Only an answer
  whose request failed (provider error, broken or cut stream: the row mark
  `turnError`, or the `interrupted` status) offers Retry, and only in a
  chuk_chat chat. An Agents host retries a failed run on its own: while it
  waits, the status line says "Provider not answering, trying again in N s"
  (`heartbeat.retry`, `AgentsTurnPhase.retrying`, CHAT-64). When it gives
  up, the error is one quiet line with an alert glyph, not a bubble.

- A file the agent produced is **its own message**, hung under the text
  bubble — not a block inside it. An agent may send several messages in a turn.
- A file message spans the bubble lane and carries the bubble's fill: a typed
  badge, the name with its extension in the quieter colour, the size, a small
  download target. The row itself opens the file.
- Content is never dumped into a bubble. A 20 KB markdown document is opened, not
  pasted.
- A document opens **full screen on a phone** (`ChatDocumentView`): the shared
  bar with close, share and save, the document scrolling under it. A wide window
  keeps the dialog.
- Files are real files: the agent writes one in its sandbox and sends it
  (`send_file_to_user`). A page is a document the agent keeps and rewrites
  (`chat_document`, docs/PAGES.md). The user never reads the word
  "artifact": the app calls them Pages.

### Chart documents

A chart document (`kind: bar_chart`) draws with `ChukChart`, the app's own card:
vertical bars from a baseline, the value over each bar, the category under it,
the unit once over the axis, and a reference line where the agent asked for one.
Never a picture the agent drew, never a second bar widget.

- **One mapping, two sizes.** `documentChart(...)` in
  `chat_document_inline.dart` turns a document into a `ChartSpec`, and the
  thread and the reader both draw that. The thread cannot show a different
  chart from the one behind the tap.
- **The thread caps a chart at six bars** (`kInlineDocumentRows`), then offers
  the "Open all N bars" pill — the same cut a long table gets. The cut happens
  after the sort, so it is the six biggest, not the six written first. A line
  chart is never cut: it is one stroke, and six days of a week is a different
  week.
- **The block carries the title, the card does not repeat it.** A chart whose
  spec names a DIFFERENT title keeps it; the caption is the chart's subtitle.
- **The source is a footer in the thread and a block in the reader.** A painted
  footer cannot be tapped, so the reader prints the URL with copy and open, and
  the card leaves its source line out there.
- **Documents written before the renderer still draw.** Their percentage rows
  map onto the same spec (see `docs/WIRE_CONTRACT.md`); nothing had to be
  migrated, and there is one renderer to keep right.
- Goldens: `test/widgets/charts/document_chart_golden_test.dart`, 360 dp, dark
  and light, thread and reader.

## 10. Lists

- A roster row is 64 px: face 48 (the main agent's row 88 px, face 64), name, the last line that was actually said,
  the time of that line (`rosterTimeLabel`: clock today, "Yesterday", weekday,
  short date), and a count badge when something is unread. No role tag, no
  brief, no "Working…" and no working dots: a running agent keeps its last
  line and its time; its face's work animation says it works (CHAT-74).
  The chat header's status line stays "Active now", without dots. Never a
  placeholder line like
  "No activity yet" — an empty line says it better.
- The preview text is plain: markdown markers are stripped
  (`ThreadPreviewStore`), and the user's own line is prefixed "You: ".
- Media has three segments: Pictures, Files, Pages (`mobile_media_page.dart`).
  Pictures is a grid. Files and Pages are one quiet row each: a 44 px glyph
  tile, the name (a file keeps its extension in the quieter colour), one meta
  line (kind, size or version, agent, date). No button on a row: the row
  opens it, and the viewer carries Share and Save. A page with many versions
  is one row (docs/PAGES.md).

## 11. Layout

- Reading measure for prose: 720 px. A wide window keeps a column.
- A table is a table at every width (`ChukTable`). The header is printed once,
  a row is ONE LINE, and the same field lands on the same x in every row —
  running the eye down a column is the only thing the format is for. A value
  too long for its column is cut with an ellipsis and carries its full text in
  a tooltip; a right-aligned column is a number column and never ellipsises,
  because a cut price reads as a price and is not one. A column that cannot
  fit gives room to the subject column first. Only a table that cannot honestly
  fit pans sideways, and then the first column is PINNED and the right edge
  fades — it never scrolls off the right edge unannounced. The one
  card per row this replaced fit, and read as a stack of forms: no two rows
  lined up and two rows filled a phone.
- Use `QuietHorizontalScroll` / `QuietScrollbar` for a bar inside content, not
  `Scrollbar`. The bar is 2 to 3 px, `onSurfaceVariant` at 40 %, in its own strip
  under the last row, never on text. Touch shows it only during a pan, a mouse
  on hover. The right edge fades only while there is more to the right.
- A link cell carries the label the DOCUMENT gave it. When the document gave
  only a bare URL, the app labels the cell with the host — and when a whole
  column is then the same host in every row, the repeated string is no
  information at all, so the column is drawn as what it is: one arrow per row
  under a header that names it.
- Every screen works at 360 px width and 1.3 text scale — the layout suite checks
  it, and it is not optional.

## 12. Tests

- Find an icon with `findIcon(...)` from `test/support/icon_finder.dart`, never
  `find.byIcon`: the app draws through `AppIcon`, and `byIcon` only knows
  Material. `iconColor(...)` and `findWidgetWithIcon<T>(...)` are there too.
- A layout test that measures overflow must skip `FittedBox` subtrees: what is
  inside one is scaled, so its box says nothing about what is painted.

## 13. Before you call a screen done

1. Does the page use the frame of §2 (`FloatingPageScaffold` for a settings-style
   page, `ExpressiveScreen` with its `builder` for a full-screen viewer)?
2. Is every header, close and overlay target a `FloatingHeaderButton` (§2.1),
   every in-content icon action an `ExpressiveIconButton`, and every icon from
   the app's set (or in the map)?
3. Any coloured shadow, glow or gradient on a control? Remove it.
4. Do the corners match the table in §6?
5. At 360 px and 1.3 text scale: does anything overflow, or ellipsise something
   that identifies content (a file name, an agent name)?
6. Does content scroll behind the bars, or stop under them?
7. Is text on an accent fill `onPrimary` / `readableOnFill`, and the accent
   as text `accentForegroundOn` (§7)?
8. Tests for the layout, not only for the logic?

## 14. Desktop (wide window, Agents)

The phone layout is done and stays as it is. This section is only for the
desktop layout of Agents (`FEATURE_AGENTS=true`, desktop platform). A desktop
window must look like a desktop app, not like a phone that got wider. The
model is a desktop messenger (Slack, Linear, the Claude desktop app): fixed
panes, dense rows, hover states, keyboard control.

### 14.1 Frame: three panes, no floating chrome

- **Left pane: the roster.** Always docked, resizable (220–360 px, default
  320 px), collapsible to a 56 px rail. It holds the app name, a search field,
  the sections "Agents" and "Rooms", and the account row at the bottom.
- **Centre pane: the thread.** Floating header chips at the top (the same
  chips as the phone; `kAgentsThreadHeaderInset` keeps the first message
  clear), the transcript in the middle, chuk_chat's composer at the bottom.
- **Right pane: details.** The agent's screen, routines, files and the
  thread's actions, and behind the ONE gear the same agent settings the
  phone page shows (`AgentSettingsView`). Every page of the pane (Details,
  Settings, the model, the files, Control Rooms, and every page a row opens)
  has the same header: `FloatingPageScaffold` + `FloatingAppBar` in a
  `SettingsSurfaceNavigator`, title pill left, actions and the close chip
  right. A model choice from anywhere (the composer's "More models", the
  settings row, "All models") opens as a page in this pane, never as a
  modal over the chat.
  It is a docked, resizable pane (300–420 px), opened and closed from the
  title bar. It is not an overlay drawer. It pushes the thread; it does not
  cover it.
- Panes are divided by a 1 px hairline in `outlineVariant`. The header row
  sits on a solid page-colour band with a short fade below it, so scrolled
  text never runs into a chip or into the Chat | Agents pill.

### 14.2 Title bar (centre pane)

The desktop header uses the phone's chrome (`ChromeChip`, `AgentChromePill`
in `mobile_chat_chrome.dart`), so both layouts read the same.

- Left: the agent pill: face, name, status line ("Active now", working
  dots, "Offline · Reconnect"). A tap toggles the details pane. No back arrow.
- Right: round chips (42 px painted, 48 px press), in the phone's order:
  documents, call, screen, then one "…" menu with details (Ctrl+.), copy full
  chat, profile and rename. Control Rooms is not in the header: the rail has
  it. In a narrow pane, documents moves into "…".
- The plain Chat half uses the same chips for its call and copy targets.

### 14.3 Rows (roster)

- The roster is chuk_chat's sidebar (`sidebar_chrome.dart`): every row is an
  `SbChatTile` card (about 59 px), the same card as a chat in the chuk
  sidebar (AGENTS_UI_UNIFY.md, Result D), in its messenger shape (`preview`,
  `timeLabel`, about 66 px): the face drawn 50 px in a 44 px slot
  (`rosterFaceSlot`), so it uses the two text lines' height and the names
  keep their x; name with the last message's time on its baseline at the
  far right edge, the last message below across the whole width (§10). A
  run shows no mark in the row; a wait pill and the unread dot end the
  message line.
- Hover: `surfaceContainerHigh`. Selected: the accent at 20 % over the card
  fill, the name in `accentForegroundOn` that fill. Unread: bold name plus a
  small accent dot, no big badge.
- Right click (and the Menu key) opens the context menu (rename, pin, hide,
  delete). The pin and the "…" show on hover only, over the time, on the
  card's own fill (audit 2026-10-05, desktop item 6).

### 14.4 Transcript

- Reading measure stays 720 px, centred in the centre pane.
- Message actions sit beside the bubble on hover (react, reply, copy), never
  in the phone's messenger menu; an Agents thread draws no action pill under its bubbles and no retry (the
  host retries). chuk_chat keeps its action bar under the
  answer (AGENTS_UI_UNIFY.md: `MessageHoverActions` was deleted, chuk's action
  bar wins).
- Day chips and bubble runs as on the phone.

### 14.5 Composer

- One composer (CHAT-448): `_buildComposer` in `chat_ui_mobile.dart` and in
  `chat_ui_desktop.dart`, and the group's `ChatComposerBox`. There is no
  keyboard hint line.
- Row one is the text, over the full width. Row two is every action on one
  line: plus and the pill on the left; the microphone and send on the right.
  All targets have one height (`ComposerMetrics.targetSize`). Never pin send
  to the top corner again: it stood above the microphone and cut the text.
- The box has the fill of the top bar's chips and a hairline. Plus and
  the pill have the quiet fill `composerTargetFill`. Send is the only strong
  target. With nothing to send, it is quiet too.
- The targets are `ComposerIconTarget` and `ComposerPill`
  (`composer_targets.dart`). Do not draw another one.
- Phone: plus, the model pill and the Sidekick pill open the same surface
  (`showComposerPanel`): above the composer, at its width, with its corner.
  Its rows are `ComposerPanelRow`. Plus shows camera, photos and files as
  three tiles, the rest as rows.
- The model menu is not the catalogue. It has Standard, at most four picked
  models, the thinking level as one row of buttons, and "More models". Search,
  prices and providers are on the model screen.
- Under the composer, `ComposerBottomBand` is opaque in the screen colour from
  the composer's top down to the screen edge, with a 16 px fade above it. The
  transcript scrolls behind it; no message text shows next to the composer,
  under it or through the disclaimer line.
- The "N sources" list shows each page once (`source_list.dart`). On a wide
  screen it is a popover at the pill, at most 420 px wide; on a phone it is a
  bottom sheet.

### 14.6 Dialogs and menus

- New agent, new room, pickers and forms: `showAppSheet`, which is a centred
  dialog here (max 480 px wide, §2.3). Rename and delete: an `AlertDialog`.
- Menus are the `MenuTileGroup` menus, the same shape on the phone and on the
  desktop (docs/AGENTS_UI_UNIFY.md). There is no dense desktop menu.

### 14.7 Keyboard

- Ctrl+K: quick switcher (agents and rooms, type to filter).
- Ctrl+N: new agent. Ctrl+Shift+N: new room.
- Ctrl+1 … Ctrl+9: open the n-th agent in the roster.
- Ctrl+. : toggle the details pane. Ctrl+B: collapse the roster.
- Esc: close the open menu, dialog or pane.
- Up in an empty composer: edit the last own message.

### 14.8 Density and type

- Body text 14 px (the user's chat font size still applies to message text).
- Controls use the compact visual density of Flutter's desktop default.
- Same colours, fonts, agent faces and accent as the phone. No glow, no
  coloured shadow, no gradient on a control (see §8).

### 14.9 Rules that do not change

- The phone layout (below the desktop breakpoint) is not changed by this
  section.
- `FEATURE_AGENTS` off: the chuk_chat desktop is not changed by this section.

### 14.10 Where it lives

- The frame, the pane widths, the keyboard and the right pane:
  `lib/app/shell/agents_desktop_layout.dart` (a part of the messenger shell).
  Widths, the folded roster and the open details pane persist per device.
- The numbers above: `lib/features/agents/desktop/desktop_metrics.dart`. The
  bar button, the hairline and the resize handle: `desktop_controls.dart`.
  The quick switcher and the centred dialogs sit next to them. The right
  pane's header is the settings header (`FloatingAppBar`), see 14.1.
- The roster: `lib/features/agents/widgets/agent_roster_view.dart` (desktop only; the phone
  inbox is `MobileAgentList`). The title bar: the non-dense shape of
  `AgentsThreadHeader`. The composer: chuk_chat's `_buildSearchBar` in
  `chat_ui_desktop.dart`.
- Menus: chuk_chat's `MenuTileGroup`, with no desktop variant.
- Tests: `test/widgets/agents_desktop_shell_test.dart`, plus the desktop
  cases in the roster, header, shell and thread view tests.
