import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'apps.dart';
import 'office/ai_pane.dart';
import 'office/docs_canvas.dart';
import 'office/history_pane.dart';
import 'office/ribbon.dart';
import 'office/ribbon_tabs.dart';
import 'office/share_dialog.dart';
import 'office/sheets_grid.dart';
import 'office/slides_view.dart';
import 'office/status_bar.dart';
import 'office/title_bar.dart';
import 'tokens.dart';

void main() {
  runApp(const OfficeMockup());
}

enum Pane { ai, history, none }

class OfficeMockup extends StatefulWidget {
  const OfficeMockup({super.key});

  @override
  State<OfficeMockup> createState() => _OfficeMockupState();
}

class _OfficeMockupState extends State<OfficeMockup> {
  bool dark = StartState.dark;

  @override
  Widget build(BuildContext context) {
    final pal = dark ? Pal.darkPal : Pal.light;
    final scheme = dark
        ? const ShadZincColorScheme.dark(
            background: Color(0xFF09090B),
            card: Color(0xFF09090B),
            popover: Color(0xFF09090B),
            border: Color(0xFF27272A),
            input: Color(0xFF27272A),
            ring: Color(0xFF52525B),
          )
        : const ShadZincColorScheme.light(ring: Color(0xFFA1A1AA));
    return ShadApp(
      debugShowCheckedModeBanner: false,
      title: 'Office Mockup',
      theme: ShadThemeData(
        brightness: dark ? Brightness.dark : Brightness.light,
        colorScheme: scheme,
      ),
      darkTheme: ShadThemeData(
        brightness: dark ? Brightness.dark : Brightness.light,
        colorScheme: scheme,
      ),
      scrollBehavior: const _NoScrollbars(),
      home: Office(
        pal: pal,
        accent: const Color(0xFF2563EB),
        child: OfficeShell(
          dark: dark,
          onToggleTheme: () => setState(() => dark = !dark),
        ),
      ),
    );
  }
}

/// Like the web ScrollArea: no permanent scrollbars, no overscroll glow.
class _NoScrollbars extends ScrollBehavior {
  const _NoScrollbars();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class OfficeShell extends StatefulWidget {
  const OfficeShell({
    super.key,
    required this.dark,
    required this.onToggleTheme,
  });

  final bool dark;
  final VoidCallback onToggleTheme;

  @override
  State<OfficeShell> createState() => _OfficeShellState();
}

class _OfficeShellState extends State<OfficeShell> {
  AppId app = StartState.app;
  Pane pane = StartState.overlay == StartOverlay.history
      ? Pane.history
      : Pane.ai;
  String tab = 'Start';
  bool ribbonCollapsed = false;

  @override
  void initState() {
    super.initState();
    if (StartState.overlay == StartOverlay.share) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openShare());
    }
  }

  void _openShare() {
    final office = Office.of(context);
    showShadDialog<void>(
      context: context,
      barrierColor: const Color(0x80000000),
      animateIn: const [],
      animateOut: const [],
      builder: (_) => Office(
        pal: office.pal,
        accent: apps[app]!.accent,
        child: ShareDialog(docName: apps[app]!.docName),
      ),
    );
  }

  void _switchApp(AppId next) {
    setState(() {
      app = next;
      if (!apps[next]!.tabs.contains(tab)) tab = 'Start';
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = apps[app]!;
    final pal = context.pal;
    return Office(
      pal: pal,
      accent: info.accent,
      child: DefaultTextStyle(
        style: ts(13, color: pal.foreground),
        child: ColoredBox(
          color: pal.background,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TitleBar(
                app: app,
                onAppChange: _switchApp,
                dark: widget.dark,
                onToggleTheme: widget.onToggleTheme,
                historyOpen: pane == Pane.history,
                onToggleHistory: () => setState(
                  () => pane = pane == Pane.history ? Pane.ai : Pane.history,
                ),
                onShare: _openShare,
              ),
              RibbonTabs(
                tabs: info.tabs,
                active: tab,
                onSelect: (t) => setState(() {
                  tab = t;
                  if (t == 'KI') pane = Pane.ai;
                }),
                collapsed: ribbonCollapsed,
                onToggleCollapsed: () =>
                    setState(() => ribbonCollapsed = !ribbonCollapsed),
              ),
              if (!ribbonCollapsed) Ribbon(app: app, tab: tab),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: switch (app) {
                        AppId.docs => const DocsCanvas(),
                        AppId.sheets => const SheetsGrid(),
                        AppId.slides => const SlidesView(),
                      },
                    ),
                    if (pane == Pane.ai)
                      AiPane(
                        app: app,
                        onClose: () => setState(() => pane = Pane.none),
                      ),
                    if (pane == Pane.history)
                      HistoryPane(
                        onClose: () => setState(() => pane = Pane.ai),
                      ),
                  ],
                ),
              ),
              StatusBar(app: app),
            ],
          ),
        ),
      ),
    );
  }
}
