# Chuk Office: command maps

Generated from `src/commands/maps.ts` (`UPDATE=1 npx vitest run src/commands/markdown.test.ts`). Do not edit by hand.

The shell calls `EditorApi.run(id, args)` with these ids and reads `EditorApi.getState()[stateKey]`:
`toggle` = boolean (pressed), `value` = the current value, compared with `args.value`. Unknown id: the editor throws.
Shared commands are part of every editor map.

## Shared (all editors)

| Command | Label | Kind | State key | Args | Shortcut |
|---|---|---|---|---|---|
| `edit.undo` | Rückgängig | action |  |  | Mod+Z |
| `edit.redo` | Wiederholen | action |  |  | Mod+Y |
| `clipboard.cut` | Ausschneiden | action |  |  | Mod+X |
| `clipboard.copy` | Kopieren | action |  |  | Mod+C |
| `clipboard.paste` | Einfügen | action |  |  | Mod+V |
| `format.painter` | Format übertragen | toggle | `formatPainter` |  |  |
| `edit.find` | Suchen | action |  | `{ query: string }` |  |
| `edit.findNext` | Weitersuchen | action |  | `{ query: string }` |  |
| `edit.replace` | Ersetzen | action |  | `{ query?: string, replacement?: string }` | Mod+H |
| `edit.select` | Markieren | action |  |  |  |
| `edit.selectAll` | Alles markieren | action |  |  | Mod+A |
| `format.bold` | Fett | toggle | `bold` |  | Mod+B |
| `format.italic` | Kursiv | toggle | `italic` |  | Mod+I |
| `format.underline` | Unterstrichen | toggle | `underline` |  | Mod+U |
| `format.strike` | Durchgestrichen | toggle | `strike` |  |  |
| `format.fontFamily` | Schriftart | value | `fontFamily` | `{ value: string }` |  |
| `format.fontSize` | Schriftgrad | value | `fontSize` | `{ value: number }` |  |
| `format.fontGrow` | Schrift vergrößern | action |  |  | Mod+Shift+> |
| `format.fontShrink` | Schrift verkleinern | action |  |  | Mod+Shift+< |
| `format.color` | Schriftfarbe | value | `color` | `{ value: string /* #rrggbb */ }` |  |
| `format.clear` | Formatierung löschen | action |  |  | Mod+Space |
| `insert.link` | Link | action |  | `{ url?: string, text?: string }` | Mod+K |
| `insert.comment` | Neuer Kommentar | action |  |  | Mod+Alt+M |
| `insert.image` | Bilder | action |  | `{ src?: string }` |  |
| `insert.table` | Tabelle | action |  | `{ rows: number, cols: number }` |  |
| `insert.shape` | Formen | action |  | `{ shape: "rect"\|"ellipse"\|"triangle"\|"arrow"\|"line" }` |  |
| `insert.symbol` | Symbol | action |  |  |  |
| `review.spelling` | Rechtschreibung | action |  |  | F7 |
| `review.prevComment` | Vorheriger Kommentar | action |  |  |  |
| `review.nextComment` | Nächster Kommentar | action |  |  |  |
| `view.zoom` | Zoom | value | `zoom` | `{ value: number /* percent */ }` |  |
| `view.mode` | Ansicht | value | `viewMode` | `{ value: string /* see VIEW_MODES */ }` |  |
| `view.followUser` | Folgen | value | `following` | `{ value: number \| null /* awareness clientID */ }` |  |

## Dokument (`@office/docs`), app-specific

| Command | Label | Kind | State key | Args | Shortcut |
|---|---|---|---|---|---|
| `format.subscript` | Tiefgestellt | toggle | `subscript` |  | Mod+, |
| `format.superscript` | Hochgestellt | toggle | `superscript` |  | Mod+. |
| `format.highlight` | Texthervorhebungsfarbe | value | `highlight` | `{ value: string \| null }` |  |
| `paragraph.bulletList` | Aufzählungszeichen | toggle | `bulletList` |  |  |
| `paragraph.orderedList` | Nummerierung | toggle | `orderedList` |  |  |
| `paragraph.multilevelList` | Liste mit mehreren Ebenen | toggle | `multilevelList` |  |  |
| `paragraph.outdent` | Einzug verkleinern | action |  |  | Shift+Tab |
| `paragraph.indent` | Einzug vergrößern | action |  |  | Tab |
| `paragraph.showMarks` | Alle anzeigen | toggle | `showMarks` |  |  |
| `paragraph.align` | Ausrichtung | value | `align` | `{ value: "left"\|"center"\|"right"\|"justify" }` |  |
| `paragraph.lineSpacing` | Zeilenabstand | value | `lineSpacing` | `{ value: number /* 1, 1.15, 1.5, 2 */ }` |  |
| `paragraph.shading` | Schattierung | value | `shading` | `{ value: string \| null }` |  |
| `style.apply` | Formatvorlage | value | `blockStyle` | `{ value: "normal"\|"title"\|"heading1"\|"heading2"\|"heading3"\|"quote" }` |  |
| `style.more` | Weitere Formatvorlagen | action |  |  |  |
| `insert.coverPage` | Deckblatt | action |  |  |  |
| `insert.blankPage` | Leere Seite | action |  |  |  |
| `insert.pageBreak` | Seitenumbruch | action |  |  | Mod+Enter |
| `insert.icon` | Symbole | action |  |  |  |
| `insert.header` | Kopfzeile | action |  |  |  |
| `insert.footer` | Fußzeile | action |  |  |  |
| `insert.pageNumber` | Seitenzahl | action |  |  |  |
| `insert.textbox` | Textfeld | action |  |  |  |
| `insert.date` | Datum und Uhrzeit | action |  |  |  |
| `design.theme` | Designs | value | `designTheme` | `{ value: string }` |  |
| `design.fonts` | Schriftarten | action |  |  |  |
| `design.pageColor` | Seitenfarbe | value | `pageColor` | `{ value: string \| null }` |  |
| `design.watermark` | Wasserzeichen | action |  |  |  |
| `design.pageBorders` | Seitenränder | action |  |  |  |
| `layout.margins` | Seitenränder | value | `margins` | `{ value: "normal"\|"narrow"\|"wide" }` |  |
| `layout.orientation` | Ausrichtung | value | `orientation` | `{ value: "portrait"\|"landscape" }` |  |
| `layout.size` | Format | value | `pageSize` | `{ value: "A4"\|"A5"\|"Letter" }` |  |
| `layout.columns` | Spalten | value | `columns` | `{ value: 1\|2\|3 }` |  |
| `layout.breaks` | Umbrüche | action |  |  |  |
| `layout.lineNumbers` | Zeilennummern | toggle | `lineNumbers` |  |  |
| `layout.position` | Position | action |  |  |  |
| `layout.wrap` | Textumbruch | action |  |  |  |
| `layout.bringForward` | Ebene nach vorne | action |  |  |  |
| `layout.group` | Gruppieren | action |  |  |  |
| `references.toc` | Inhaltsverzeichnis | action |  |  |  |
| `references.updateToc` | Tabelle aktualisieren | action |  |  |  |
| `references.footnote` | Fußnote einfügen | action |  |  | Mod+Alt+F |
| `references.endnote` | Endnote einfügen | action |  |  |  |
| `references.citation` | Zitat einfügen | action |  |  |  |
| `references.bibliography` | Literaturverzeichnis | action |  |  |  |
| `references.caption` | Beschriftung einfügen | action |  |  |  |
| `review.wordCount` | Wörter zählen | action |  |  |  |
| `review.translate` | Übersetzen | action |  |  |  |
| `review.deleteComment` | Kommentar löschen | action |  |  |  |
| `review.trackChanges` | Änderungen nachverfolgen | toggle | `trackChanges` |  | Mod+Shift+E |
| `review.accept` | Annehmen | action |  |  |  |
| `review.reject` | Ablehnen | action |  |  |  |
| `review.protect` | Bearbeitung einschränken | action |  |  |  |
| `view.ruler` | Lineal | toggle | `ruler` |  |  |
| `view.gridlines` | Gitternetzlinien | toggle | `gridlines` |  |  |
| `view.navigation` | Navigationsbereich | toggle | `navigation` |  |  |
| `view.focus` | Fokusmodus | toggle | `focus` |  |  |

View modes (`view.mode`): `read`, `print`, `web`.

Initial state of the placeholder: `{"bold":false,"italic":false,"underline":false,"strike":false,"subscript":false,"superscript":false,"fontFamily":"Geist","fontSize":11,"align":"left","blockStyle":"normal","bulletList":false,"orderedList":false,"showMarks":false,"trackChanges":false,"ruler":true,"viewMode":"print","zoom":100,"canUndo":true,"canRedo":false}`

## Tabelle (`@office/sheets`), app-specific

| Command | Label | Kind | State key | Args | Shortcut |
|---|---|---|---|---|---|
| `cell.borders` | Rahmenlinien | value | `borders` | `{ value: "all"\|"outer"\|"bottom"\|"none" }` |  |
| `cell.fill` | Füllfarbe | value | `fill` | `{ value: string \| null }` |  |
| `cell.align` | Horizontal ausrichten | value | `align` | `{ value: "left"\|"center"\|"right" }` |  |
| `cell.valign` | Vertikal ausrichten | value | `valign` | `{ value: "top"\|"middle"\|"bottom" }` |  |
| `cell.wrap` | Textumbruch | toggle | `wrap` |  |  |
| `cell.merge` | Verbinden und zentrieren | toggle | `merged` |  |  |
| `number.format` | Zahlenformat | value | `numberFormat` | `{ value: "general"\|"number"\|"currency"\|"accounting"\|"percent"\|"date"\|"time"\|"text" }` |  |
| `number.currency` | Buchhaltungszahlenformat | action |  |  |  |
| `number.percent` | Prozentformat | action |  |  | Mod+Shift+5 |
| `number.decimalsDecrease` | Dezimalstelle entfernen | action |  |  |  |
| `number.decimalsIncrease` | Dezimalstelle hinzufügen | action |  |  |  |
| `style.conditional` | Bedingte Formatierung | action |  | `{ rule?: object }` |  |
| `style.asTable` | Als Tabelle | action |  |  |  |
| `style.cell` | Zellformat | action |  |  |  |
| `cells.insert` | Einfügen | action |  | `{ what: "cells"\|"row"\|"column"\|"sheet" }` |  |
| `cells.delete` | Löschen | action |  | `{ what: "cells"\|"row"\|"column"\|"sheet" }` |  |
| `cells.format` | Format | action |  |  |  |
| `row.insert` | Zeilen einfügen | action |  |  |  |
| `column.insert` | Spalten einfügen | action |  |  |  |
| `row.delete` | Zeilen löschen | action |  |  |  |
| `column.delete` | Spalten löschen | action |  |  |  |
| `edit.autoSum` | AutoSumme | action |  | `{ fn?: "SUMME"\|"MITTELWERT"\|"ANZAHL"\|"MAX"\|"MIN" }` | Alt+= |
| `edit.sortFilter` | Sortieren und Filtern | action |  |  |  |
| `edit.clear` | Löschen | action |  |  |  |
| `insert.pivot` | PivotTable | action |  |  |  |
| `insert.chart` | Diagramm | action |  | `{ type: "column"\|"line"\|"pie"\|"bar"\|"area" }` |  |
| `insert.chartColumn` | Säule | action |  |  |  |
| `insert.chartLine` | Linie | action |  |  |  |
| `insert.chartPie` | Kreis | action |  |  |  |
| `insert.sparkline` | Sparkline | action |  |  |  |
| `insert.function` | Funktion einfügen | action |  |  | Shift+F3 |
| `formula.financial` | Finanzmathematik | action |  |  |  |
| `formula.logical` | Logisch | action |  |  |  |
| `formula.text` | Text | action |  |  |  |
| `formula.dateTime` | Datum und Uhrzeit | action |  |  |  |
| `formula.lookup` | Nachschlagen und Verweisen | action |  |  |  |
| `formula.math` | Mathematik | action |  |  |  |
| `formula.nameManager` | Namens-Manager | action |  |  |  |
| `formula.defineName` | Namen definieren | action |  |  |  |
| `formula.tracePrecedents` | Spur zum Vorgänger | action |  |  |  |
| `formula.traceDependents` | Spur zum Nachfolger | action |  |  |  |
| `formula.showFormulas` | Formeln anzeigen | toggle | `showFormulas` |  | Mod+` |
| `formula.calculateNow` | Jetzt berechnen | action |  |  | F9 |
| `data.get` | Daten abrufen | action |  |  |  |
| `data.refreshAll` | Alle aktualisieren | action |  |  |  |
| `data.sortAsc` | Aufsteigend sortieren | action |  |  |  |
| `data.sortDesc` | Absteigend sortieren | action |  |  |  |
| `data.sort` | Sortieren | action |  |  |  |
| `data.filter` | Filtern | toggle | `filter` |  | Mod+Shift+L |
| `data.textToColumns` | Text in Spalten | action |  |  |  |
| `data.removeDuplicates` | Duplikate entfernen | action |  |  |  |
| `data.validation` | Datenüberprüfung | action |  |  |  |
| `data.group` | Gruppieren | action |  |  |  |
| `page.margins` | Seitenränder | action |  |  |  |
| `page.orientation` | Ausrichtung | value | `orientation` | `{ value: "portrait"\|"landscape" }` |  |
| `page.size` | Format | action |  |  |  |
| `page.printArea` | Druckbereich | action |  |  |  |
| `page.printTitles` | Drucktitel | action |  |  |  |
| `page.gridlines` | Gitternetz drucken | toggle | `printGridlines` |  |  |
| `page.headings` | Überschriften drucken | toggle | `printHeadings` |  |  |
| `review.protectSheet` | Blatt schützen | toggle | `sheetProtected` |  |  |
| `review.protectWorkbook` | Arbeitsmappe schützen | action |  |  |  |
| `view.gridlines` | Gitternetzlinien | toggle | `gridlines` |  |  |
| `view.formulaBar` | Bearbeitungsleiste | toggle | `formulaBar` |  |  |
| `view.headings` | Überschriften | toggle | `headings` |  |  |
| `view.freeze` | Fenster fixieren | value | `freeze` | `{ value: "none"\|"panes"\|"topRow"\|"firstColumn" }` |  |
| `sheet.add` | Neues Blatt | action |  |  |  |
| `sheet.select` | Blatt wählen | value | `sheet` | `{ value: number /* index */ }` |  |

View modes (`view.mode`): `normal`, `page`.

Initial state of the placeholder: `{"bold":false,"italic":false,"underline":false,"fontFamily":"Geist","fontSize":11,"align":"right","wrap":false,"numberFormat":"currency","filter":false,"gridlines":true,"formulaBar":true,"headings":true,"viewMode":"normal","zoom":100,"selection":"C7","formula":"=SUMME(C2:C6)","sheet":0,"canUndo":true,"canRedo":false}`

## Präsentation (`@office/slides`), app-specific

| Command | Label | Kind | State key | Args | Shortcut |
|---|---|---|---|---|---|
| `slide.new` | Neue Folie | action |  | `{ layout?: string }` | Mod+M |
| `slide.layout` | Layout | value | `layout` | `{ value: "title"\|"titleContent"\|"twoContent"\|"section"\|"blank" }` |  |
| `slide.reset` | Zurücksetzen | action |  |  |  |
| `slide.section` | Abschnitt | action |  |  |  |
| `slide.duplicate` | Folie duplizieren | action |  |  | Mod+D |
| `slide.delete` | Folie löschen | action |  |  |  |
| `slide.select` | Folie wählen | value | `slide` | `{ value: number /* 1-based */ }` |  |
| `paragraph.bulletList` | Aufzählungszeichen | toggle | `bulletList` |  |  |
| `paragraph.orderedList` | Nummerierung | toggle | `orderedList` |  |  |
| `paragraph.align` | Ausrichtung | value | `align` | `{ value: "left"\|"center"\|"right"\|"justify" }` |  |
| `draw.rect` | Rechteck | action |  |  |  |
| `draw.ellipse` | Ellipse | action |  |  |  |
| `draw.triangle` | Dreieck | action |  |  |  |
| `draw.arrow` | Pfeil | action |  |  |  |
| `draw.line` | Linie | action |  |  |  |
| `insert.textbox` | Textfeld | action |  |  |  |
| `arrange.order` | Anordnen | action |  | `{ value: "front"\|"back"\|"forward"\|"backward" }` |  |
| `arrange.quickStyle` | Schnellformat | action |  |  |  |
| `arrange.group` | Gruppieren | action |  |  |  |
| `insert.footer` | Kopf- und Fußzeile | action |  |  |  |
| `insert.slideNumber` | Foliennummer | action |  |  |  |
| `insert.video` | Video | action |  |  |  |
| `insert.icon` | Symbole | action |  |  |  |
| `design.theme` | Designs | value | `designTheme` | `{ value: string }` |  |
| `design.variant` | Varianten | action |  |  |  |
| `design.slideSize` | Foliengröße | value | `slideSize` | `{ value: "16:9"\|"4:3" }` |  |
| `design.background` | Hintergrund formatieren | action |  |  |  |
| `transition.set` | Übergang | value | `transition` | `{ value: "none"\|"fade"\|"push"\|"wipe"\|"zoom" }` |  |
| `transition.preview` | Vorschau | action |  |  |  |
| `transition.duration` | Dauer | value | `transitionDuration` | `{ value: number /* s */ }` |  |
| `transition.onClick` | Bei Mausklick | toggle | `advanceOnClick` |  |  |
| `transition.applyAll` | Für alle übernehmen | action |  |  |  |
| `animation.set` | Animation | value | `animation` | `{ value: "none"\|"appear"\|"fade"\|"flyIn"\|"zoom" }` |  |
| `animation.preview` | Vorschau | action |  |  |  |
| `animation.pane` | Animationsbereich | toggle | `animationPane` |  |  |
| `animation.start` | Start | value | `animationStart` | `{ value: "onClick"\|"withPrevious"\|"afterPrevious" }` |  |
| `animation.duration` | Dauer | action |  |  |  |
| `animation.delay` | Verzögerung | action |  |  |  |
| `show.fromStart` | Von Anfang an | action |  |  | F5 |
| `show.fromCurrent` | Ab aktueller Folie | action |  |  | Shift+F5 |
| `show.setup` | Einrichten | action |  |  |  |
| `show.rehearse` | Probelauf | action |  |  |  |
| `show.presenterView` | Referentenansicht | toggle | `presenterView` |  |  |
| `view.notes` | Notizen | toggle | `notes` |  |  |
| `view.ruler` | Lineal | toggle | `ruler` |  |  |
| `view.gridlines` | Gitternetzlinien | toggle | `gridlines` |  |  |

View modes (`view.mode`): `normal`, `sorter`, `show`.

Initial state of the placeholder: `{"bold":false,"italic":false,"underline":false,"fontFamily":"Geist","fontSize":40,"align":"left","layout":"titleContent","slide":2,"transition":"none","animation":"none","notes":true,"viewMode":"normal","zoom":100,"canUndo":true,"canRedo":false}`

## Shell (never sent to an editor)

| Command | Label | Kind | State key | Args | Shortcut |
|---|---|---|---|---|---|
| `file.save` | Speichern | action |  |  | Mod+S |
| `file.new` | Neu | action |  |  |  |
| `file.open` | Öffnen | action |  |  | Mod+O |
| `file.saveCopy` | Kopie speichern | action |  |  |  |
| `file.export` | Exportieren | action |  | `{ format: string }` |  |
| `file.download` | Herunterladen | action |  |  |  |
| `file.print` | Drucken | action |  |  | Mod+P |
| `file.share` | Teilen | action |  |  |  |
| `file.info` | Informationen | action |  |  |  |
| `file.history` | Versionsverlauf | action |  |  |  |
| `file.close` | Schließen | action |  |  |  |
| `pane.ai` | KI-Assistent | toggle | `pane:ai` |  |  |
| `pane.comments` | Kommentare | toggle | `pane:comments` |  |  |
| `pane.history` | Versionsverlauf | toggle | `pane:history` |  |  |
| `pane.info` | Dokumentinfo | toggle | `pane:info` |  |  |
| `view.zoomIn` | Vergrößern | action |  |  | Mod+= |
| `view.zoomOut` | Verkleinern | action |  |  | Mod+- |
| `view.zoom100` | 100 % | action |  |  |  |
| `view.focusSearch` | Suchen | action |  |  | Mod+F |
| `view.commands` | Befehle suchen | action |  |  | Alt+Q |
| `ai.edit` | Mit KI bearbeiten | action |  |  | Mod+J |
| `ai.summarize` | Zusammenfassen | action |  |  |  |
| `ai.rewrite` | Umformulieren | action |  |  |  |
| `ai.translate` | Übersetzen | action |  |  |  |
| `ai.suggestions` | Vorschläge | action |  |  |  |
| `ai.answerComments` | Kommentare beantworten | action |  |  |  |
| `ai.cleanup` | Aufräumen | action |  |  |  |

## Extra state keys the shell reads

| Key | App | Use |
|---|---|---|
| `canUndo`, `canRedo` | all | enable the quick-access undo/redo buttons |
| `zoom` | all | status bar zoom (percent) |
| `viewMode` | all | status bar view buttons |
| `selectionText` | docs | anchor quote for a new comment |
| `selection` | sheets | anchor (cell reference) for a new comment |
| `slide` | slides | anchor (slide number) for a new comment |

## Status keys (`EditorApi.getStatus()`)

- docs: `page`, `pages`, `words`, `language`
- sheets: `mode` ("Bereit"), `sum`, `average`, `count` (selection), `language`
- slides: `slide`, `slides`, `language`
