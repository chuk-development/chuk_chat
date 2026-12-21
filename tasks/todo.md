# Expressive settings rollout

The settings root (`settings_page.dart`) and Connectors (`mcp_connectors_page.dart`)
are the reference: `lib/widgets/expressive_settings.dart` — separate filled tiles,
26/6 radii, 3 px gap, press squeeze, no dividers, no outlines, headline section labels.

Every other settings-family screen carried the old look: one card cut by dividers,
all-caps 12 pt section labels, 20 px radii, flat leading icons — and each screen
carried its own private copy of those widgets.

## Step 1 — the missing primitives

- [x] `ExpressiveSwitchRow` — a row that carries a switch
- [x] `ExpressiveInfoCard` — the info paragraph, any tone
- [x] `ExpressiveCard` — a standalone block (sliders, previews, editors)
- [x] `ExpressiveField` — a filled field that holds a dropdown or a preview
- [x] `ExpressiveBadge` gained an icon, `ExpressiveSectionHeader` a trailing
      action and a colour override

## Step 2 — the screens

- [x] `customization_page.dart`
- [x] `about_page.dart` (incl. the licence list and one licence)
- [x] `theme_page.dart`
- [x] `download_settings_page.dart`
- [x] `tool_calling_settings_page.dart` (+ MCP tools removed, see below)
- [x] `skills_settings_page.dart`
- [x] `diagnostics_settings_page.dart`
- [x] `system_prompt_page.dart`
- [x] `account_settings_page.dart`
- [x] `sandbox_management_page.dart`
- [x] `github_connection_page.dart`
- [x] `connector_detail_page.dart`
- [x] `recover_chats_page.dart`
- [x] `usage_details_page.dart`
- [x] `pricing_page.dart` (headers, credits card, badges; the plan cards keep
      their gradient — they are the one place that is meant to stand out)
- [x] `model_selector_page.dart` (section header)

## Tool calling no longer lists MCP tools

A connector is a server you sign in to; it is managed on the Connectors screen.
`_visibleTools()` drops `ToolCategory.mcp`, so a server with forty tools no
longer buries the six switches this page is actually about.

## Not touched

Chat, sidebar, workspaces, media manager and the sign-in flow are product
surfaces, not settings lists. `workspace_mobile_detail_page.dart` keeps its own
`_InfoCard`: it is a large tappable knowledge card, not a settings row.

## Review

Thirteen private copies of `_SectionHeader` / `_GroupedCard` / `_FilledCard` /
`_SwitchRow` / `_NavRow` / `_SettingsRow` / `_LeadingIcon` / `_InfoCard` /
`_Badge` and their tone enums are gone; the shape now lives in one file.

Evidence: `flutter analyze` reports no issues in `lib/`, and `flutter test`
ends in `All tests passed!` — 1269 tests, 40 skipped.

The visual migration changes shape, spacing and labels only. **One behaviour
change is intended and is not covered by that sentence**: tool calling no
longer lists MCP tools (above). Three review findings outside the migration
are fixed as well — MCP icons no longer cache a failed download,
`mcp_icon_cache.dart` no longer imports `dart:io` (that broke the web build,
now proven by `flutter build web --release`), and the Connectors row in
Settings reads its two labels from the localisations instead of English
literals.

The working tree also carries earlier, unrelated work on this branch: the
settings root rewrite, the Connectors screen itself, the plan badge now
served from the cached `UserStatusService`, and the chat/sidebar changes.
Those are not part of this migration.

## 2026-12-12 · Code quality review

- [x] Scan app and Agents sources for duplication, static findings and lifecycle bugs.
- [x] Share internal Flutter logic and preserve the original appearance and interactions.
- [x] Compare the affected screens against their pre-refactor renderings.
- [x] Fix confirmed defects and add focused regression coverage.
- [x] Check the resulting diff, static analysis and the full suite before delivery.
- [x] Reproduce the CI file-write race and check concurrent test runs.
- [x] Check API emulator startup with and without a local package configuration.

### Review of the code quality changes

- Shared the original auth card and submit button. Stopped duplicate requests,
  guarded callbacks after disposal, and closed unused PDF and SQLite handles.
- Checked all 21 renders of seven views at 360, 412 and 1280 logical pixels
  against the original revision. The PNGs matched byte for byte. The original
  document tabs still overflow at 360 pixels with 130% text.
- Removed 1,208 lines of production code on balance. The duplicate-code scan
  of app sources went from 1,325 duplicated lines to 1,116.
- The final Flutter suite passed (699 files) with the SkSL test renderer.
  Python runtime, host and executor suites passed 4,342 tests. Live cases
  were excluded. The known image parity check remains an expected failure.
- Static analysis found no errors or warnings. The documentation checks passed.
- A delayed write reproduced the intermittent relay failure. The test now
  waits for the response stream to close and reads back the attachment bytes.
  The same 150 ms delay passed after the fix, as did all 84 related tests.
- A second test process could replace a running suite's bundles before
  waiting for the lock. A concurrent dry run now leaves them intact until
  the first process releases the lock.
- The API emulator missed CI's 120-second startup deadline while Dart built
  native plugins. In a clean test copy the same help command took 132 seconds
  with those builds and 1.3 seconds without them. Both startup checks passed.

## Interactive web previews and coding tools

- [x] Resolve the newest compatible app packages and check the DeepSeek model.
- [x] Render HTML inside messages and support artifact element selection and controlled actions.
- [x] Provide desktop URL previews and private live sites in Sidekick threads.
- [x] Let Linux start without the optional WebKit runtime.
- [x] Review the headless UI and verify integration, packaging and tests.

## Personal web retrieval

- [x] Trace billing and separate chat, search and Sidekick request paths.
- [x] Read public static pages on the requesting user's Android/Linux device.
- [x] Integrate Firecrawl Local on the Sidekick host for JavaScript pages.
- [x] Verify request limits, private-network boundaries, fallbacks and setup.

### Review

The Linux release starts without a mandatory WebKit dependency. In a private
display the native WebView rendered the HTML page, ran JavaScript, and put
the selected button in the draft as a CSS chip. The NVIDIA rendering check
caught a blank view that needed the WebKit DMA-BUF setting.

The device reader handles public static pages after consent. Search tests
covered a mix of direct reads, a JavaScript shell and a refused request.
The isolated Firecrawl Local 0.1.1 container rendered a JavaScript-only
result through the Sidekick tool with cloud access off. No external host
configuration or running desktop session was changed.

The full checkout suite passed with 8,321 test executions after isolated
reruns. Browser presence tests cover both closing the selected thread's
screen and leaving it open when another thread closes its own.

## 2026-12-12 · Android assistant gesture

- [x] Trace gesture startup, session restore, audio and model routing.
- [x] Capture speech as the activity opens, independently of account setup.
- [x] Show actual audio levels and the transcript as soon as it arrives.
- [x] Verify delayed login, errors, pause, close, follow-up, and Android release.
- [x] Run the full suite and review the local results.

### Assistant review

The native buffer passed two JVM tests. All 44 assistant tests passed,
including an eight-second account delay, waveform size, multipart WAV,
transcript, tool result and follow-up listening. The Agents-enabled run
passed all 41 session, account and recovery checks. The signed ARM64 release
contains the assist intent, microphone permission and audio and account
channels. The full suite passed with 8,146 test executions after isolated
reruns. Device gestures and a real microphone remain unverified by request.

## 2026-12-12 · Four Chuk Chat films

- [x] Review the creative direction, rejected edits and campaign references.
- [x] Select three coherent UHD shoots and three separate soundtracks.
- [x] Frame each cut for both 1920 × 1080 and 1080 × 1920.
- [x] Cut a 15-second spot around the choice to share.
- [x] Check the story, music cues, typography, sources and final encodes.

### Film review

Checked eight Full HD edits against the 4K footage, including portrait
framing, text breaks and end cards. All eight decoded with stereo sound and
matched their planned frame counts. The eight silent copies retained the
same video frames. The delivery ZIP passed its integrity check.

## Chuk Chat films · revision after the positioning review

- [x] Compare the official mark and lockup to the last cut. Check the current German site and storage claims.
- [x] Cut one German salary rehearsal and one short about the privacy of a personal AI conversation on the train.
- [x] Check the new logo treatment, soundtrack, framing, timing and full decode of both orientations.

### Revision review

Reviewed both crops at each beat and checked the horizontal lockup against
the app assets. Both cuts decoded in Full HD at 25 fps, with 569 frames
for the rehearsal and 500 for the train. Stereo AAC measured −15.5 and
−14.8 LUFS respectively. The silent video streams matched by hash. All
eight files passed the ZIP integrity check.

## 2026-12-12 · Laptop installation

- [x] Check the target computer and its active graphical session.
- [x] Verify that the current app includes the performance and cleanup commits.
- [x] Build the Linux release with Agents, voice calls and web artifacts.
- [x] Verify the transferred files, update the desktop entry and check startup.

### Installation review

The laptop moved from 842c1fee2 to 7b00401a6. All 538 files in the installed
bundle matched the build by SHA-256. The running process loaded the new app
library and registered both a GTK window and a tray item. The build machine
kept its original running instance.

## 2026-12-12 · First-turn HTML artifacts

- [x] Trace the missing parent row and the disappearing inline fallback.
- [x] Save the first real message locally and insert its encrypted chat before the first page.
- [x] Keep parallel turns separate and retain usable inline HTML on failure.
- [x] Check database ordering, retries, chat switching and headless rendering.
- [x] Verify and install the corrected bundle on the same laptop.

### Review

The first tool waits for the real encrypted chat. A failed page can still
show its source if the assistant provided it. Storage tests used a simulated
database and the headless UI checks covered two widths. All 538 files of
bd45be996 matched on the laptop, including the loaded application library.

## 2026-12-12 · Multiple desktop tabs per conversation

- [x] Keep local tabs for the existing artifact types, HTML, websites, images and PDFs.
- [x] Let the agent open, list, switch and close tabs for the visible thread.
- [x] Connect Chat and Sidekick panes and user actions to the shared tab strip.
- [x] Round the chat card, highlight source and keep the preview mounted during code switches.
- [x] Put versions and element selection in the top toolbar. Reserve source chat for the media library.
- [x] Check user approval, focus, isolation, tab lifetimes and narrow widths headlessly.
- [x] Measure callbacks and painted frames on private Linux displays.
- [x] Reproduce the overlap with a real Notes sheet and verify pointer delivery and DOM state.
- [ ] Repeat the benchmark on the laptop when the machine is reachable.
- [x] Install the full desktop bundle and verify all copied files and the running window.

## 2026-12-12 · Stable menus, comparisons and closed Sidekick panes

- [x] Keep the WebKit frame stable under sources, version menus and dialogs.
- [x] Use the shared toolbar chips and icons, compare two rendered versions or source.
- [x] Fill the source pill with distinct available site icons in source order.
- [x] Trace the earlier Sidekick scroll fix and test a long thread with both panes closed.
- [x] Sample menu transitions in a private desktop and verify the whole suite.
- [x] Reinstall the updated desktop bundle and check the laptop.

### Review

On the isolated Linux desktop, the original version menu produced 70 blank
samples out of 540. The updated view stayed in place for all 929 version-menu
samples, 1,127 source-menu samples and 821 mixed samples. Opening a menu
temporarily shows a still while Flutter owns input. The page retained its
identifier, viewport and counter. Rendered comparison panes kept separate
counters through a round trip to the source diff.

The earlier fix in eddb09515 covers the chat margins. The remaining hit
target was the turn overview. Tests with 300 messages exercise mouse wheel
and trackpad input in the center and over the overview after closing both
sidebars. The source count covers distinct pages. A successful icon in the
open list can fill a previously failed slot in the collapsed list.

The new desktop build includes the concurrent browser toolbar and focus
changes. Its compiled application matched the full Flutter target and all
538 installed files matched the build. The desktop entry, window, tray and
loaded library were verified after restart. The laptop went offline after
the earlier install. A verified Linux archive is ready locally.

The media viewer only starts a direct download in the foreground for a
matching image or PDF request. A generic website request still needs consent
to change into a download. Tests cover activation, cancellation and repeated
builds. Tab selection now uses the shared state surface.

The shared checkout passed 8,196 Flutter tests across 712 files, including
the source list, both toolbars, the UI component check and media requests.

## Unter uns · Chuk Chat orchestral film

- [x] Review the full minute of the supplied Claude film with audio.
- [x] Build an original German voice opening, a timed orchestral edit and a quiet phone call.
- [x] Check the camera sources, grade, lettering, music cue, stereo mix and final Full HD encode.

### Unter uns review

Inspected both crops at the cuts and the voice entry against the phone close-up.
Replaced the draft voice with the German Piper Thorsten high voice. Both mixes
decoded in both orientations, each with 1,300 frames and 52 seconds of stereo
audio. The orchestral mix measured −14.8 LUFS. The archive passed its CRC check.

## 2026-12-13 · Desktop new chat shortcut

- [x] Check the existing chat and Sidekick bindings and how the focused control receives keys.
- [x] Route Ctrl+N and macOS Command+N through the same action as the new chat button. Use K for search and B for the sidebar with the same modifier.
- [x] Check composer focus, inactive panes, modal dialogs and the Linux web preview.
- [x] Run the full suite and check the release shortcuts on the laptop.

### Keyboard review

The desktop handled Ctrl+N in Sidekicks only. Chats now uses the same
action as the new chat button. On Linux, WebKit could still receive the
next word after the action ran. The runner now returns keyboard focus to
Flutter when the page passes through Ctrl+N or Ctrl+K. The full suite
passed. All eight checks on the laptop's private display passed, including
typing straight into the new chat without a click.

### Keyboard integration check

- [x] Locate the desktop screenshot test that still matched the old tooltip.
- [x] Use the localized shortcut label and verify the full offline screen walk.

The desktop test now reads the localized shortcut tooltip. The six screens
on the private display showed sign-in, the empty chat, an answer, the list
after starting a new chat, the reopened answer and settings.

## 2026-12-13 · Element selection and artifact history

- [x] Use a matching inspect glyph on the page controls and composer references.
- [x] Highlight page elements with a fine blue outline and a tag label.
- [x] Replace the version dropdown with inline history and keep preview state.
- [x] Test real pointer and keyboard input, narrow widths, comparison and release builds.

### Review

A click on a text field in the page initially kept keyboard focus in WebKit.
After returning focus to Flutter, typing went straight into the chat on both
Linux machines. The private display also covered light and dark themes, a
340 px panel, version comparison and returning to the live page with its
counter and typed text intact.

## Sixty and There · English international campaign

- [x] Check the existing marketing voice with ElevenLabs. Confirm the centered brand treatment.
- [x] Cut objects, architecture and macro details to an original English question and answer.
- [x] Check the artwork, every selected shot, voice timing, mix and both Full HD exports.

### Review

Checked both English edits in landscape and portrait. Listened to the full
mixes, decoded all eight exports, compared the transferred files by SHA-256
and verified the ten entries in the final archive. Confirm commercial
voice rights before publication because the key cannot read the plan.

## Desktop assistant overlay and X11 lab

- [x] Inspect the reference and identify the Wayland host.
- [x] Verify isolated Plasma and Xfce desktops through loopback VNC.
- [x] Exercise the top-centre assistant UI and input regions on Linux.
- [x] Record platform limits and run the project checks.

### Review

Verified the SVG pointer on dwl with two monitors. Checked focus and
pointer pass-through in Xvfb. Ran the click and movement test in Plasma
and Xfce at 1920 × 1080 and opened both desktops through SSH and Remmina.
Windows and mixed-DPI displays still need hardware validation.
The full Flutter suite passed all 8,245 tests. Ruff and ShellCheck passed.

## Markdown offer comparison

- [x] Check how the status row picks its icon and verify all four favicon files.
- [x] Read one Markdown table in a separate Flutter preview with four views.
- [x] Check the layouts, links and fallback, then open the desktop comparison.

### Review

The desktop preview reads a local Markdown file. The first view uses the chat
table widget. The other three take the shop domain from its Markdown link.
All four icons rendered both from local PNGs and with the local files absent.
The widget test covers changing layouts, returning to the overview and a
narrow window. The chat renderer and prompt stay unchanged pending selection.

## Temporary duplicate assistant bubble on Linux

- [x] Trace live text and completed blocks through the desktop view.
- [x] Reproduce the transition and cover the fix with a regression test.
- [x] Verify the suite and the running Dev installation.

### Review

The regression test reproduced the duplicate before the fix. The live stream
now keeps the persisted note when it repeats the buffered pass. All 8,261
tests passed. The Linux Dev process loaded the rebuilt library.

## Use linked Markdown tables in chat

- [x] Keep the existing Markdown design and add favicons to linked cells.
- [x] Render stored status blocks as tables and ask both models for Markdown.
- [x] Retire the separate layout comparison and launcher.
- [x] Test linked cells, legacy data and the desktop build.

### Review

The desktop build renders the original Markdown table with a favicon ahead
of each linked name. The 28 focused Flutter tests include both tap targets,
scrolling, the confirmation dialog, misplaced domains and older rows.
All 43 Agents prompt tests and the full 8,261-test Flutter run passed.
The comparison launcher and preview entrypoint have been removed.

## Wait for complete Agents answers

- [x] Keep drafts private across tool calls and status updates.
- [x] Test final answers, interrupted runs and completed notes.
- [x] Check the full suite and the installed Linux build.

### Review

Tool and status frames no longer display draft text. The 51 focused tests
passed. The full suite passed after running the two timing-sensitive files
separately. The installed Linux process loaded the rebuilt library.

## CHAT-299 · Keep the voice dock visible on desktop

- [x] Check automatic fullscreen navigation for chat and Sidekick calls.
- [x] Keep incoming calls and notification returns working. Recenter the dock on a second tap.
- [x] Test the routing decision, reinstall the desktop app and verify the running build.

## Desktop chat files and scroll

- [x] Verify desktop scrolling when both sidebars are closed.
- [x] Open a document over the entire area beside the roster, without transitions.
- [x] Compact the file cards and separate user attachments from message text.
- [x] Test, reinstall and verify the desktop build.

## Voice controls and history

- [x] Replace the orb with a draggable Plauder meter, mute and end, over transparent chat.
- [x] Collapse call history to a voice message and show the summary after the transcript.
- [x] Use DeepSeek for the summary, checking open requests and test calls.
- [x] Share user message colours and spacing across calls, text and attachments.

### Review

The in-chat controls use the Plauder level meter. The app-level navigator
only presents a separate route when requested. A finished call is a user
row and resolves its colours from the same function as a normal message.
Four Sidekick accents and the theme fallback are covered. The desktop
scroll test moved at all 104 positions after fixing wheel handling over
the composer and floating controls. The desktop file reader retains the
chat behind it and closes on Escape or a conversation change.

## CHAT-306 to CHAT-318 · Feature-first Flutter layout

- [x] Map every tracked Dart library to its owner. Keep main and l10n stable.
- [x] Move sources and update imports, tests, generators, builds and active docs.
- [x] Share chat behavior across layouts and extract independent Agents components.
- [x] Check source layout, documentation paths, analysis and UI baselines.
- [x] Verify the full test suite and local Linux and Android release builds.

### Review

The five top-level areas and the feature entry points are in `docs/FILE_MAP.md`.
Both chat layouts share outbox subscriptions, transcript restore, dictation,
prompt assembly, unread tracking, attachments and send controls. Platform
layout, keyboard handling and navigation remain separate. The UI baseline
still allows 131 ink surfaces. With the larger scan limit, jscpd 4.3.0
found 1,979 repeated lines across 152 matches, down from 3,007 across 203.
The remaining matches include similar layouts and platform adapters.


The final single-worker run reported 8,328 passing tests. The OpenUI
citation test passed on its automatic isolated rerun. Two timer tests now
use the Flutter test clock. The agent-switch median remained below the
unchanged threshold when measured without parallel builds.

## Flutter simplification with unchanged UI and data contracts

- [x] Measure tracked Dart sources, reachability and duplication at 2f5d92780.
- [x] Consolidate the desktop send paths and common mobile and desktop state.
- [x] Remove verified unused production paths and simplify feature ownership.
- [x] Compare rendered output and test routing, storage, encryption and behavior.
- [x] Run the full suite. Track release builds and CI in CHAT-325.

Preserve widget keys, geometry, accessibility, message ordering, cancellation,
retry identity and per-user isolation. Keep test coverage and build variants.

### Review

The desktop and mobile layouts share chat session setup, transcript rows and
selection loading. A selection revision prevents slow loads replacing a newer
chat. The desktop stream loop keeps the original model and provider on retry.
Image usage checks without chat names request only one matching ID.
All 136 reference PNGs matched byte for byte in the four gallery configurations.
The gallery stages the conversation. Widget tests also exercise the mounted
chat screens, including a delayed mobile load.
The full suite passed 8,326 tests. The same duplicate scan found 1,589
repeated lines, down from 1,979. The tracked Dart sources under lib lost
3,283 lines net. The structure keeps both device layouts and separate
platform transports.

## CHAT-330 and CHAT-331 · Voice transcripts and chat titles

- [x] Align the user's transcript lines right and the assistant's left, including wrapped text.
- [x] Give chats that start with a call a title from the summary. Keep manual and existing titles.
- [x] Check legacy sidebar previews, test the changes and verify the desktop install.

## CHAT-333 and CHAT-334 · Linux restart and microphone levels

- [x] Prevent helper processes from keeping the Linux single-instance lock.
- [x] Give dictation a steady time scale, readable peaks, quiet dots and a compact timer.
- [x] Test the recording layout, level repaint and installed lock flags.

### Review

The expanded call keeps the same header and summary. The transcript
aligns each turn by speaker, including wrapped lines. A new chat that
starts with a voice call uses its summary for the usual title request.
Old sidebar previews strip call metadata without renaming conversations.

Dictation uses 40 ms RMS windows with a short decay. Tests cover a split
packet, silence, soft speech and peaks. The 330-message benchmark measured
a median of zero widget rebuilds per update on both platforms. The installed
Linux process loaded the matching release library and its single-instance
descriptor has close-on-exec set.

## CHAT-346 / CHAT-347 · Completed chats

- [x] Trace sidebar ordering, search, pins and pagination on both platforms.
- [x] Add a reversible completion action and a folded group after active chats.
- [x] Verify persistence, pin restoration, search, long histories and mobile actions.
- [x] Run the full suite and build the Linux desktop bundle.

## CHAT-348 · Voice retry timing

- [x] Replace the wall-clock wait with the widget test clock in both retry tests.
- [x] Verify retry counts with the controller tests and the full suite.

### Review

The desktop check and phone menu move a chat to a folded group after the
active history. Search shows completed matches. The local mark is scoped
to each account and leaves the saved pin, content and timestamp intact.
Tests cover undo, reopening, the last page of completed pins and SQLite
reloads. Both voice retry tests use simulated time. All 8,356 tests passed
with three workers. The Linux release bundle includes the new actions.

## CHAT-352 / CHAT-353 / CHAT-354 · Compact notifications and chat undo

- [x] Match the open sidebar card width at bottom left even with the sidebar folded and preserve taps beside them.
- [x] Keep long messages, actions, and mobile layouts usable. Route remaining app notices through the same component.
- [x] Shorten completion feedback and add keyboard undo while leaving text undo to editors.
- [x] Check the layouts, editor precedence and the full suite.
- [x] Give the completion check a heavier stroke without widening its button.

## CHAT-356 / CHAT-357 · Composer model picker

- [x] Trace the two menus, provider preferences and reasoning capabilities.
- [x] Show a searchable, anchored list with Standard, custom models, per-model options and the full catalogue.
- [x] Verify keyboard, selection, model-specific effort and mobile layout.

### Review

Desktop notices align with the open sidebar cards even while the rail is
folded. The shorter completion notice leaves room for the account row.
Phone notices stay low to avoid covering actions on the settings page.
The thicker check fits its old button. Keyboard undo still works after the
notice disappears and lets a focused editor handle its own history.

The composer opens the quick list in one click. Search covers all picked
models. A model and its chosen effort are saved together and checked against
the target provider. The submenu flips at the window edge. Tests cover
desktop focus, the mobile keyboard and the pinned catalogue link. All
8,362 tests passed with three workers.

## CHAT-358 / CHAT-359 · Model and reasoning menu consistency

- [x] Compare the two row styles, the sidebar check and the available space.
- [x] Share row metrics, regular labels, selection fill and a trailing sidebar check.
- [x] Always open below the desktop button. Lift the docked composer only for the missing space.
- [x] Check that closing restores the composer and the phone still avoids its keyboard.
- [x] Verify desktop and phone layouts and selection callbacks.
- [x] Run the complete test suite.

### Review

The model and reasoning lists use the same row and right-aligned check.
In a 420 px tall desktop chat, opening the picker made room under the
button and dismissing it restored the original position. The phone test
kept the catalogue link above the keyboard. All 8,364 tests passed.

## CHAT-366 / CHAT-367 · Chuk Chat model reel

- [x] Match the desktop conversation and picker to Flutter in HTML.
- [x] Cut the chart, model and brand shots to the reference frames.
- [x] Check the local export, audio packets and full suite.
- [x] Replace the market example with a private conversation and the Chuk brand.

### Review

The final film follows one private farewell message. The full 1,210-frame
export keeps the downloaded AAC packets intact. Chromium played and sought
the standalone HTML. All 8,425 tests passed.

## CHAT-368 / CHAT-369 · Would you send it to your boss?

- [x] Build a screen-free privacy story around a Sidekick's job search.
- [x] Cut both formats to a fresh score and mix the effects separately.
- [x] Check readability, audio timing, sources and tests.
- [x] CHAT-370 · Correct the earlier cut's privacy line to cover cloud storage.

### Review

Checked both aspect ratios and decoded the four 600-frame exports.
The master measures −14.8 LUFS with a 1.08 s gap after the dare.
The salaries are fictional and labelled. The app encrypts chats on the
device before cloud storage. Model inference still requires plaintext.
The full suite passed all 8,425 tests.

## CHAT-371 / CHAT-372 · Sidekick reference cut

- [x] Match the original cameras, cuts and captions to the frame.
- [x] Replace trading with job matches, pay ranges and an approved action.
- [x] Preserve the score and effects, check the opening voice and both exports.

### Review

The synchronized render pairs each reference frame with a new Chuk
frame. Both videos contain 1,207 frames and 40.354 seconds of audio.
Checked the model menus, cursor reveal, surface and heat map, comparison,
approval and logo. The replacement data and application are illustrative.
The full suite passed all 8,425 tests.

## CHAT-373 / CHAT-374 · Chuk Chat product film

- [x] Export the Flutter avatar poses and the three-dimensional lock.
- [x] Animate voice, model choice, Sidekicks and cross-device sync as one story.
- [x] Mix the original cut, verify feature claims and review the completed film.

### Review

Rendered 321 Flutter avatar poses and 96 transparent Blender frames.
Reviewed the opening, storage wording, provider marks, dictation and device
handoff. Separated agent names from task labels. The primary music and
effects are original. Live calls have a separate internal preview. The
master soundtrack measures −14.3 LUFS. All 8,425 repository tests passed.

## CHAT-375 / CHAT-376 · Beat edit

- [x] Check the identity, tempo and phrase boundaries of the source recording.
- [x] Rebuild the edit with motivated cuts and real product assets.
- [x] Decode the export and check action timing against the source.

### Review

All three audio fingerprints matched Mist by EsDeeKid and Rico Ace.
Five bars were removed ahead of a shared downbeat. The delivered edit
keeps the original tempo. Checked the full decode, model switches,
device handoff and Sidekick actions. All 8,425 tests passed.
