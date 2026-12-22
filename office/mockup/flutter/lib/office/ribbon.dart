import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../apps.dart';
import '../tokens.dart';
import 'common.dart';
import 'ribbon/primitives.dart';

typedef Item = (IconData, String);

class Ribbon extends StatelessWidget {
  const Ribbon({super.key, required this.app, required this.tab});

  final AppId app;
  final String tab;

  @override
  Widget build(BuildContext context) {
    final List<Widget> groups;
    if (tab == 'Datei') {
      groups = _fileTab();
    } else if (tab == 'KI') {
      groups = _aiTab(app);
    } else if (tab == 'Start') {
      groups = switch (app) {
        AppId.docs => _docsStart(),
        AppId.sheets => _sheetsStart(),
        AppId.slides => _slidesStart(),
      };
    } else {
      groups = switch (app) {
        AppId.docs => _docsOther(tab),
        AppId.sheets => _sheetsOther(tab),
        AppId.slides => _slidesOther(tab),
      };
    }
    return RibbonBody(groups: groups);
  }
}

// ---------------------------------------------------------------- shared

class LargeGroup extends StatelessWidget {
  const LargeGroup(this.label, this.items, {super.key});

  final String label;
  final List<Item> items;

  @override
  Widget build(BuildContext context) => RibbonGroup(
    label: label,
    children: [
      for (final (icon, l) in items) LargeButton(icon: icon, label: l),
    ],
  );
}

class LabeledGroup extends StatelessWidget {
  const LabeledGroup(this.label, this.items, {super.key});

  final String label;
  final List<Item> items;

  @override
  Widget build(BuildContext context) => RibbonGroup(
    label: label,
    children: [
      Stack3(
        start: true,
        children: [
          for (final (icon, l) in items)
            SmallLabeled(icon: icon, label: l, compact: true, chevron: true),
        ],
      ),
    ],
  );
}

const clipboardGroup = RibbonGroup(
  label: 'Zwischenablage',
  children: [
    LargeButton(icon: LucideIcons.clipboardPaste, label: 'Einfügen'),
    Stack3(
      children: [
        SmallIcon(
          compact: true,
          icon: LucideIcons.scissors,
          label: 'Ausschneiden (Strg+X)',
        ),
        SmallIcon(
          compact: true,
          icon: LucideIcons.copy,
          label: 'Kopieren (Strg+C)',
        ),
        SmallIcon(
          compact: true,
          icon: LucideIcons.paintbrush,
          label: 'Format übertragen',
        ),
      ],
    ),
  ],
);

const editGroup = RibbonGroup(
  label: 'Bearbeiten',
  children: [
    Stack3(
      start: true,
      children: [
        SmallLabeled(compact: true, icon: LucideIcons.search, label: 'Suchen'),
        SmallLabeled(
          compact: true,
          icon: LucideIcons.replace,
          label: 'Ersetzen',
        ),
        SmallLabeled(
          compact: true,
          icon: LucideIcons.mousePointer2,
          label: 'Markieren',
        ),
      ],
    ),
  ],
);

const aiGroup = RibbonGroup(
  label: 'KI',
  children: [
    LargeButton(
      icon: LucideIcons.sparkles,
      label: 'Mit KI\nbearbeiten',
      tooltip: 'Mit KI bearbeiten',
    ),
  ],
);

List<Widget> _fileTab() => const [
  LargeGroup('Datei', [
    (LucideIcons.filePlus2, 'Neu'),
    (LucideIcons.folderOpen, 'Öffnen'),
  ]),
  LargeGroup('Freigeben', [
    (LucideIcons.share2, 'Teilen'),
    (LucideIcons.download, 'Herunter-\nladen'),
  ]),
  LargeGroup('Drucken', [(LucideIcons.printer, 'Drucken')]),
];

List<Widget> _aiTab(AppId app) {
  final what = switch (app) {
    AppId.docs => 'Text',
    AppId.sheets => 'Daten',
    AppId.slides => 'Folien',
  };
  return [
    const LargeGroup('Assistent', [(LucideIcons.sparkles, 'KI-\nAssistent')]),
    LabeledGroup(what, const [
      (LucideIcons.textQuote, 'Zusammenfassen'),
      (LucideIcons.penLine, 'Umformulieren'),
      (LucideIcons.languages, 'Übersetzen'),
    ]),
    const LabeledGroup('Prüfen', [
      (LucideIcons.listChecks, 'Vorschläge'),
      (LucideIcons.messageSquareText, 'Kommentare beantworten'),
      (LucideIcons.wandSparkles, 'Aufräumen'),
    ]),
  ];
}

// ---------------------------------------------------------------- Docs

const _docsFontGroup = RibbonGroup(
  label: 'Schriftart',
  children: [
    Rows(
      children: [
        RRow(
          children: [
            RibbonSelect(
              label: 'Schriftart',
              value: 'Geist',
              options: ['Geist', 'Inter', 'Source Serif', 'Arial'],
              width: 140,
            ),
            rowSpacer,
            RibbonSelect(
              label: 'Schriftgrad',
              value: '11',
              options: ['9', '10', '11', '12', '14', '18', '24'],
              width: 56,
            ),
            rowSpacer,
            SmallIcon(icon: LucideIcons.aArrowUp, label: 'Schrift vergrößern'),
            SmallIcon(
              icon: LucideIcons.aArrowDown,
              label: 'Schrift verkleinern',
            ),
          ],
        ),
        RRow(
          children: [
            SmallIcon(
              icon: LucideIcons.bold,
              label: 'Fett (Strg+B)',
              active: true,
            ),
            SmallIcon(icon: LucideIcons.italic, label: 'Kursiv (Strg+I)'),
            SmallIcon(
              icon: LucideIcons.underline,
              label: 'Unterstrichen (Strg+U)',
            ),
            SmallIcon(
              icon: LucideIcons.strikethrough,
              label: 'Durchgestrichen',
            ),
            SmallIcon(icon: LucideIcons.subscript, label: 'Tiefgestellt'),
            SmallIcon(icon: LucideIcons.superscript, label: 'Hochgestellt'),
            ColorIcon(
              icon: LucideIcons.highlighter,
              label: 'Texthervorhebungsfarbe',
              color: Color(0xFFFACC15),
            ),
            ColorIcon(
              icon: LucideIcons.baseline,
              label: 'Schriftfarbe',
              color: Color(0xFFDC2626),
            ),
            SmallIcon(
              icon: LucideIcons.removeFormatting,
              label: 'Formatierung löschen',
            ),
          ],
        ),
      ],
    ),
  ],
);

const _docsParagraphGroup = RibbonGroup(
  label: 'Absatz',
  children: [
    Rows(
      children: [
        RRow(
          children: [
            SmallIcon(icon: LucideIcons.list, label: 'Aufzählungszeichen'),
            SmallIcon(icon: LucideIcons.listOrdered, label: 'Nummerierung'),
            SmallIcon(
              icon: LucideIcons.listTree,
              label: 'Liste mit mehreren Ebenen',
            ),
            SmallIcon(
              icon: LucideIcons.indentDecrease,
              label: 'Einzug verkleinern',
            ),
            SmallIcon(
              icon: LucideIcons.indentIncrease,
              label: 'Einzug vergrößern',
            ),
            SmallIcon(icon: LucideIcons.pilcrow, label: 'Alle anzeigen'),
          ],
        ),
        RRow(
          children: [
            IconToggleGroup(
              value: 'left',
              items: [
                (LucideIcons.alignLeft, 'Linksbündig', 'left'),
                (LucideIcons.alignCenter, 'Zentriert', 'center'),
                (LucideIcons.alignRight, 'Rechtsbündig', 'right'),
                (LucideIcons.alignJustify, 'Blocksatz', 'justify'),
              ],
            ),
            SmallIcon(icon: LucideIcons.arrowUpDown, label: 'Zeilenabstand'),
            SmallIcon(icon: LucideIcons.paintBucket, label: 'Schattierung'),
          ],
        ),
      ],
    ),
  ],
);

class _StyleCard extends StatelessWidget {
  const _StyleCard(
    this.name,
    this.sample,
    this.size,
    this.weight, {
    this.active = false,
    this.tracking = 0,
  });

  final String name;
  final String sample;
  final double size;
  final int weight;
  final bool active;
  final double tracking;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final accent = context.accent;
    return Hover(
      onTap: () {},
      builder: (context, hovered) => Container(
        width: 76,
        height: 56,
        decoration: BoxDecoration(
          color: hovered ? pal.accent : pal.background,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: active ? accent : pal.border),
          boxShadow: active
              ? [BoxShadow(color: accent, spreadRadius: 1)]
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: 24,
              child: Center(
                child: Text(
                  sample,
                  style: ts(
                    size,
                    lh: size,
                    weight: weight,
                    color: pal.foreground,
                    letterSpacing: tracking,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(name, style: ts(11, lh: 11, color: pal.mutedForeground)),
          ],
        ),
      ),
    );
  }
}

const _docsStylesGroup = RibbonGroup(
  label: 'Formatvorlagen',
  gap: 6,
  children: [
    _StyleCard('Standard', 'AaBbCc', 13, 400, active: true),
    _StyleCard('Überschrift 1', 'AaBbCc', 15, 600),
    _StyleCard('Überschrift 2', 'AaBbCc', 13, 600),
    _StyleCard('Titel', 'AaBb', 17, 500, tracking: -17 * 0.025),
    IconBtn(LucideIcons.chevronDown, label: 'Weitere Formatvorlagen'),
  ],
);

List<Widget> _docsStart() => const [
  clipboardGroup,
  _docsFontGroup,
  _docsParagraphGroup,
  _docsStylesGroup,
  editGroup,
  aiGroup,
];

List<Widget> _docsOther(String tab) => switch (tab) {
  'Einfügen' => const [
    LargeGroup('Seiten', [
      (LucideIcons.fileText, 'Deckblatt'),
      (LucideIcons.rectangleVertical, 'Leere\nSeite'),
    ]),
    LargeGroup('Tabellen', [(LucideIcons.table, 'Tabelle')]),
    LargeGroup('Illustrationen', [
      (LucideIcons.image, 'Bilder'),
      (LucideIcons.shapes, 'Formen'),
      (LucideIcons.fileImage, 'Symbole'),
    ]),
    LargeGroup('Links', [
      (LucideIcons.link, 'Link'),
      (LucideIcons.messageSquarePlus, 'Kommentar'),
    ]),
    LabeledGroup('Kopf- und Fußzeile', [
      (LucideIcons.panelTop, 'Kopfzeile'),
      (LucideIcons.footprints, 'Fußzeile'),
      (LucideIcons.type, 'Seitenzahl'),
    ]),
    aiGroup,
  ],
  'Entwurf' => const [
    LargeGroup('Dokumentformatierung', [
      (LucideIcons.palette, 'Designs'),
      (LucideIcons.type, 'Schriftarten'),
    ]),
    LargeGroup('Seitenhintergrund', [
      (LucideIcons.paintBucket, 'Seiten-\nfarbe'),
      (LucideIcons.rectangleVertical, 'Seiten-\nränder'),
    ]),
    aiGroup,
  ],
  'Layout' => const [
    LargeGroup('Seite einrichten', [
      (LucideIcons.ruler, 'Seiten-\nränder'),
      (LucideIcons.rectangleVertical, 'Ausrich-\ntung'),
      (LucideIcons.columns2, 'Spalten'),
    ]),
    LabeledGroup('Absatz', [
      (LucideIcons.indentIncrease, 'Einzug'),
      (LucideIcons.arrowUpDown, 'Abstand'),
      (LucideIcons.alignLeft, 'Ausrichtung'),
    ]),
    LargeGroup('Anordnen', [
      (LucideIcons.image, 'Position'),
      (LucideIcons.shapes, 'Gruppieren'),
    ]),
  ],
  'Referenzen' => const [
    LargeGroup('Inhaltsverzeichnis', [
      (LucideIcons.tableOfContents, 'Inhalts-\nverzeichnis'),
    ]),
    LargeGroup('Fußnoten', [(LucideIcons.footprints, 'Fußnote')]),
    LargeGroup('Zitate', [
      (LucideIcons.bookMarked, 'Zitat'),
      (LucideIcons.listOrdered, 'Literatur'),
    ]),
  ],
  'Überprüfen' => const [
    LargeGroup('Dokumentprüfung', [
      (LucideIcons.spellCheck, 'Recht-\nschreibung'),
      (LucideIcons.textCursorInput, 'Wörter'),
    ]),
    LargeGroup('Sprache', [(LucideIcons.languages, 'Über-\nsetzen')]),
    LargeGroup('Kommentare', [
      (LucideIcons.messageSquarePlus, 'Neuer\nKommentar'),
    ]),
    aiGroup,
  ],
  'Ansicht' => const [
    LargeGroup('Ansichten', [
      (LucideIcons.fileText, 'Seiten-\nlayout'),
      (LucideIcons.bookMarked, 'Lese-\nmodus'),
    ]),
    LabeledGroup('Anzeigen', [
      (LucideIcons.ruler, 'Lineal'),
      (LucideIcons.table, 'Gitternetz'),
      (LucideIcons.panelTop, 'Navigation'),
    ]),
    LargeGroup('Zoom', [
      (LucideIcons.zoomIn, 'Zoom'),
      (LucideIcons.fileText, '100 %'),
    ]),
  ],
  _ => const [],
};

// ---------------------------------------------------------------- Sheets

const _sheetsStartGroups = [
  clipboardGroup,
  RibbonGroup(
    label: 'Schriftart',
    children: [
      Rows(
        children: [
          RRow(
            children: [
              RibbonSelect(
                label: 'Schriftart',
                value: 'Geist',
                options: ['Geist', 'Inter', 'Arial'],
                width: 112,
              ),
              rowSpacer,
              RibbonSelect(
                label: 'Schriftgrad',
                value: '11',
                options: ['9', '10', '11', '12', '14'],
                width: 56,
              ),
            ],
          ),
          RRow(
            children: [
              SmallIcon(
                icon: LucideIcons.bold,
                label: 'Fett (Strg+B)',
                active: true,
              ),
              SmallIcon(icon: LucideIcons.italic, label: 'Kursiv (Strg+I)'),
              SmallIcon(
                icon: LucideIcons.underline,
                label: 'Unterstrichen (Strg+U)',
              ),
              SmallIcon(icon: LucideIcons.grid2x2, label: 'Rahmenlinien'),
              ColorIcon(
                icon: LucideIcons.paintBucket,
                label: 'Füllfarbe',
                color: Color(0xFFFACC15),
              ),
              ColorIcon(
                icon: LucideIcons.baseline,
                label: 'Schriftfarbe',
                color: Color(0xFFDC2626),
              ),
            ],
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Ausrichtung',
    children: [
      Rows(
        children: [
          RRow(
            children: [
              SmallIcon(icon: LucideIcons.alignLeft, label: 'Linksbündig'),
              SmallIcon(icon: LucideIcons.alignCenter, label: 'Zentriert'),
              SmallIcon(
                icon: LucideIcons.alignRight,
                label: 'Rechtsbündig',
                active: true,
              ),
            ],
          ),
          RRow(
            children: [
              SmallLabeled(icon: LucideIcons.wrapText, label: 'Umbrechen'),
              SmallLabeled(
                icon: LucideIcons.tableCellsMerge,
                label: 'Verbinden',
              ),
            ],
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Zahl',
    children: [
      Rows(
        children: [
          RRow(
            children: [
              RibbonSelect(
                label: 'Zahlenformat',
                value: 'Währung',
                options: ['Standard', 'Zahl', 'Währung', 'Prozent', 'Datum'],
                width: 120,
              ),
            ],
          ),
          RRow(
            children: [
              SmallIcon(
                icon: LucideIcons.euro,
                label: 'Buchhaltungszahlenformat',
                active: true,
              ),
              SmallIcon(icon: LucideIcons.percent, label: 'Prozentformat'),
              SmallIcon(
                icon: LucideIcons.arrowLeftToLine,
                label: 'Dezimalstelle entfernen',
              ),
              SmallIcon(
                icon: LucideIcons.arrowRightToLine,
                label: 'Dezimalstelle hinzufügen',
              ),
            ],
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Formatvorlagen',
    children: [
      Stack3(
        start: true,
        children: [
          SmallLabeled(
            compact: true,
            icon: LucideIcons.chartColumn,
            label: 'Bedingte Formatierung',
            chevron: true,
          ),
          SmallLabeled(
            compact: true,
            icon: LucideIcons.table,
            label: 'Als Tabelle',
            chevron: true,
          ),
          SmallLabeled(
            compact: true,
            icon: LucideIcons.paintbrush,
            label: 'Zellformat',
            chevron: true,
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Zellen',
    children: [
      Stack3(
        start: true,
        children: [
          SmallLabeled(
            compact: true,
            icon: LucideIcons.plus,
            label: 'Einfügen',
            chevron: true,
          ),
          SmallLabeled(
            compact: true,
            icon: LucideIcons.trash2,
            label: 'Löschen',
            chevron: true,
          ),
          SmallLabeled(
            compact: true,
            icon: LucideIcons.settings2,
            label: 'Format',
            chevron: true,
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Bearbeiten',
    children: [
      Stack3(
        start: true,
        children: [
          SmallLabeled(
            compact: true,
            icon: LucideIcons.sigma,
            label: 'AutoSumme',
            chevron: true,
          ),
          SmallLabeled(
            compact: true,
            icon: LucideIcons.arrowDownUp,
            label: 'Sortieren und Filtern',
            chevron: true,
          ),
          SmallLabeled(
            compact: true,
            icon: LucideIcons.search,
            label: 'Suchen',
          ),
        ],
      ),
    ],
  ),
  aiGroup,
];

List<Widget> _sheetsStart() => _sheetsStartGroups;

List<Widget> _sheetsOther(String tab) => switch (tab) {
  'Einfügen' => const [
    LargeGroup('Tabellen', [
      (LucideIcons.table, 'Tabelle'),
      (LucideIcons.database, 'PivotTable'),
    ]),
    LargeGroup('Diagramme', [
      (LucideIcons.chartColumn, 'Säule'),
      (LucideIcons.chartLine, 'Linie'),
      (LucideIcons.chartPie, 'Kreis'),
    ]),
    LargeGroup('Illustrationen', [(LucideIcons.image, 'Bilder')]),
    LargeGroup('Kommentare', [(LucideIcons.messageSquarePlus, 'Kommentar')]),
    aiGroup,
  ],
  'Seitenlayout' => const [
    LargeGroup('Seite einrichten', [
      (LucideIcons.ruler, 'Seiten-\nränder'),
      (LucideIcons.fileText, 'Ausrich-\ntung'),
      (LucideIcons.columns3, 'Druck-\nbereich'),
    ]),
    LabeledGroup('Blattoptionen', [
      (LucideIcons.grid2x2, 'Gitternetz'),
      (LucideIcons.rows3, 'Überschriften'),
      (LucideIcons.fileText, 'Drucktitel'),
    ]),
  ],
  'Formeln' => const [
    LargeGroup('Funktionsbibliothek', [
      (LucideIcons.squareFunction, 'Funktion\neinfügen'),
      (LucideIcons.sigma, 'AutoSumme'),
    ]),
    LabeledGroup('Definierte Namen', [
      (LucideIcons.table, 'Namens-Manager'),
      (LucideIcons.plus, 'Namen definieren'),
      (LucideIcons.search, 'Spur zum Vorgänger'),
    ]),
    LargeGroup('Berechnung', [(LucideIcons.refreshCw, 'Jetzt\nberechnen')]),
    aiGroup,
  ],
  'Daten' => const [
    LargeGroup('Daten abrufen', [
      (LucideIcons.database, 'Daten\nabrufen'),
      (LucideIcons.refreshCw, 'Alle\naktualisieren'),
    ]),
    LargeGroup('Sortieren und Filtern', [
      (LucideIcons.arrowDownUp, 'Sortieren'),
      (LucideIcons.funnel, 'Filtern'),
    ]),
    LargeGroup('Datentools', [(LucideIcons.columns3, 'Text in\nSpalten')]),
  ],
  'Überprüfen' => const [
    LargeGroup('Dokumentprüfung', [
      (LucideIcons.spellCheck, 'Recht-\nschreibung'),
    ]),
    LargeGroup('Kommentare', [
      (LucideIcons.messageSquarePlus, 'Neuer\nKommentar'),
    ]),
    LargeGroup('Schützen', [(LucideIcons.lock, 'Blatt\nschützen')]),
  ],
  'Ansicht' => const [
    LargeGroup('Arbeitsmappenansichten', [
      (LucideIcons.table, 'Normal'),
      (LucideIcons.fileText, 'Seiten-\nlayout'),
    ]),
    LabeledGroup('Anzeigen', [
      (LucideIcons.grid2x2, 'Gitternetzlinien'),
      (LucideIcons.squareFunction, 'Bearbeitungsleiste'),
      (LucideIcons.rows3, 'Überschriften'),
    ]),
    LargeGroup('Zoom', [(LucideIcons.zoomIn, 'Zoom')]),
  ],
  _ => const [],
};

// ---------------------------------------------------------------- Slides

const _slidesStartGroups = [
  clipboardGroup,
  RibbonGroup(
    label: 'Folien',
    children: [
      LargeButton(
        icon: LucideIcons.squarePlus,
        label: 'Neue\nFolie',
        tooltip: 'Neue Folie',
      ),
      Stack3(
        start: true,
        children: [
          SmallLabeled(
            compact: true,
            icon: LucideIcons.layoutTemplate,
            label: 'Layout',
            chevron: true,
          ),
          SmallLabeled(
            compact: true,
            icon: LucideIcons.rotateCcw,
            label: 'Zurücksetzen',
          ),
          SmallLabeled(
            compact: true,
            icon: LucideIcons.rows3,
            label: 'Abschnitt',
            chevron: true,
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Schriftart',
    children: [
      Rows(
        children: [
          RRow(
            children: [
              RibbonSelect(
                label: 'Schriftart',
                value: 'Geist',
                options: ['Geist', 'Inter', 'Arial'],
                width: 112,
              ),
              rowSpacer,
              RibbonSelect(
                label: 'Schriftgrad',
                value: '40',
                options: ['18', '24', '28', '32', '40', '54'],
                width: 56,
              ),
            ],
          ),
          RRow(
            children: [
              SmallIcon(
                icon: LucideIcons.bold,
                label: 'Fett (Strg+B)',
                active: true,
              ),
              SmallIcon(icon: LucideIcons.italic, label: 'Kursiv (Strg+I)'),
              SmallIcon(
                icon: LucideIcons.underline,
                label: 'Unterstrichen (Strg+U)',
              ),
              ColorIcon(
                icon: LucideIcons.baseline,
                label: 'Schriftfarbe',
                color: Color(0xFFEA580C),
              ),
            ],
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Absatz',
    children: [
      Rows(
        children: [
          RRow(
            children: [
              SmallIcon(icon: LucideIcons.list, label: 'Aufzählungszeichen'),
              SmallIcon(icon: LucideIcons.listOrdered, label: 'Nummerierung'),
            ],
          ),
          RRow(
            children: [
              SmallIcon(
                icon: LucideIcons.alignLeft,
                label: 'Linksbündig',
                active: true,
              ),
              SmallIcon(icon: LucideIcons.alignCenter, label: 'Zentriert'),
              SmallIcon(icon: LucideIcons.alignRight, label: 'Rechtsbündig'),
            ],
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Zeichnen',
    children: [
      Rows(
        children: [
          RRow(
            children: [
              SmallIcon(icon: LucideIcons.square, label: 'Rechteck'),
              SmallIcon(icon: LucideIcons.circle, label: 'Ellipse'),
              SmallIcon(icon: LucideIcons.triangle, label: 'Dreieck'),
            ],
          ),
          RRow(
            children: [
              SmallIcon(icon: LucideIcons.arrowRight, label: 'Pfeil'),
              SmallIcon(icon: LucideIcons.minus, label: 'Linie'),
              SmallIcon(icon: LucideIcons.type, label: 'Textfeld'),
            ],
          ),
        ],
      ),
    ],
  ),
  RibbonGroup(
    label: 'Anordnen',
    children: [
      Rows(
        start: true,
        children: [
          SmallLabeled(
            icon: LucideIcons.layers,
            label: 'Anordnen',
            chevron: true,
          ),
          SmallLabeled(
            icon: LucideIcons.palette,
            label: 'Schnellformat',
            chevron: true,
          ),
        ],
      ),
    ],
  ),
  editGroup,
  aiGroup,
];

List<Widget> _slidesStart() => _slidesStartGroups;

List<Widget> _slidesOther(String tab) => switch (tab) {
  'Einfügen' => const [
    LargeGroup('Folien', [(LucideIcons.squarePlus, 'Neue\nFolie')]),
    LargeGroup('Tabellen', [(LucideIcons.table, 'Tabelle')]),
    LargeGroup('Bilder', [
      (LucideIcons.image, 'Bilder'),
      (LucideIcons.shapes, 'Formen'),
    ]),
    LargeGroup('Text', [
      (LucideIcons.type, 'Textfeld'),
      (LucideIcons.panelBottom, 'Fußzeile'),
    ]),
    aiGroup,
  ],
  'Entwurf' => const [
    LargeGroup('Designs', [
      (LucideIcons.palette, 'Designs'),
      (LucideIcons.wandSparkles, 'Varianten'),
    ]),
    LargeGroup('Anpassen', [
      (LucideIcons.rectangleHorizontal, 'Folien-\ngröße'),
      (LucideIcons.image, 'Hinter-\ngrund'),
    ]),
    aiGroup,
  ],
  'Übergänge' => const [
    LargeGroup('Vorschau', [(LucideIcons.play, 'Vorschau')]),
    LargeGroup('Übergang', [
      (LucideIcons.square, 'Ohne'),
      (LucideIcons.layers, 'Verblassen'),
      (LucideIcons.move, 'Schieben'),
    ]),
    LabeledGroup('Anzeigedauer', [
      (LucideIcons.timer, 'Dauer'),
      (LucideIcons.play, 'Bei Mausklick'),
      (LucideIcons.rotateCcw, 'Für alle'),
    ]),
  ],
  'Animationen' => const [
    LargeGroup('Vorschau', [(LucideIcons.play, 'Vorschau')]),
    LargeGroup('Animation', [
      (LucideIcons.wandSparkles, 'Erscheinen'),
      (LucideIcons.layers, 'Verblassen'),
      (LucideIcons.move, 'Einfliegen'),
    ]),
    LabeledGroup('Anzeigedauer', [
      (LucideIcons.timer, 'Dauer'),
      (LucideIcons.play, 'Start'),
      (LucideIcons.clapperboard, 'Verzögerung'),
    ]),
  ],
  'Bildschirmpräsentation' => const [
    LargeGroup('Starten', [
      (LucideIcons.play, 'Von\nAnfang an'),
      (LucideIcons.monitorPlay, 'Ab aktueller\nFolie'),
    ]),
    LargeGroup('Einrichten', [
      (LucideIcons.presentation, 'Ein-\nrichten'),
      (LucideIcons.timer, 'Probe-\nlauf'),
    ]),
  ],
  'Überprüfen' => const [
    LargeGroup('Dokumentprüfung', [
      (LucideIcons.spellCheck, 'Recht-\nschreibung'),
    ]),
    LargeGroup('Kommentare', [
      (LucideIcons.messageSquarePlus, 'Neuer\nKommentar'),
    ]),
  ],
  'Ansicht' => const [
    LargeGroup('Präsentationsansichten', [
      (LucideIcons.rectangleHorizontal, 'Normal'),
      (LucideIcons.rows3, 'Foliensortierung'),
    ]),
    LargeGroup('Zoom', [(LucideIcons.zoomIn, 'Zoom')]),
  ],
  _ => const [],
};
