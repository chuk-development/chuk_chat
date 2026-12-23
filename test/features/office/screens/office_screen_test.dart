import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/app/config/platform_config.dart';
import 'package:chuk_chat/features/chat/sidebar/sidebar_common.dart';
import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/screens/office_screen.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';
import 'package:chuk_chat/features/office/widgets/office_unavailable.dart';

/// Stands in for the WebView: records scripts, lets the test send events.
class _FakePage implements OfficeWebTransport {
  OfficeHostController? controller;
  final List<String> scripts = <String>[];

  List<String> get commandNames => <String>[
    for (final String s in scripts)
      if (RegExp(r'b\.receive\((".*")\);').firstMatch(s) case final m?)
        (jsonDecode(jsonDecode(m.group(1) ?? '""') as String) as Map)['name']
            as String,
  ];

  List<Map<String, Object?>> commandsNamed(String name) =>
      <Map<String, Object?>>[
        for (final String s in scripts)
          if (RegExp(r'b\.receive\((".*")\);').firstMatch(s) case final m?)
            if ((jsonDecode(jsonDecode(m.group(1) ?? '""') as String) as Map)
                case final Map<dynamic, dynamic> c when c['name'] == name)
              c.cast<String, Object?>(),
      ];

  void send(String name, Map<String, Object?> data) =>
      controller?.handleMessage(
        jsonEncode(<String, Object?>{
          'v': 1,
          'type': 'event',
          'name': name,
          'data': data,
        }),
      );

  void ready() => send('ready', <String, Object?>{
    'version': 1,
    'app': 'chuk-office',
    'route': '/',
  });

  @override
  Future<Object?> evaluate(String script) async {
    scripts.add(script);
    return null;
  }
}

class _FakeView extends StatefulWidget {
  const _FakeView({required this.controller, required this.page});

  final OfficeHostController controller;
  final _FakePage page;

  @override
  State<_FakeView> createState() => _FakeViewState();
}

class _FakeViewState extends State<_FakeView> {
  @override
  void initState() {
    super.initState();
    widget.page.controller = widget.controller;
    widget.controller.attach(widget.page);
  }

  @override
  Widget build(BuildContext context) =>
      const SizedBox.expand(key: ValueKey<String>('fake-office-page'));
}

void main() {
  late _FakePage page;
  late List<OfficeShareRequested> shares;
  late List<String> windowTitles;

  setUp(() {
    page = _FakePage();
    shares = <OfficeShareRequested>[];
    windowTitles = <String>[];
  });

  Widget app({
    ThemeMode mode = ThemeMode.light,
    OfficeDocumentRef? document,
    bool withFakeView = true,
  }) => MaterialApp(
    theme: ThemeData(brightness: Brightness.light),
    darkTheme: ThemeData(brightness: Brightness.dark),
    themeMode: mode,
    home: Builder(
      builder: (BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => OfficeScreen(
                  document: document,
                  user: OfficeUser.forId('u1', name: 'Ana'),
                  index: OfficeDocumentIndex(userId: null),
                  viewBuilder: withFakeView
                      ? (BuildContext context, OfficeHostController c) =>
                            _FakeView(controller: c, page: page)
                      : null,
                  onShare:
                      (BuildContext context, OfficeShareRequested r) async {
                        shares.add(r);
                      },
                  windowTitleSetter: (String t) async => windowTitles.add(t),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester, Widget w) async {
    await tester.pumpWidget(w);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('sends user, theme and document on ready', (
    WidgetTester tester,
  ) async {
    await open(
      tester,
      app(
        mode: ThemeMode.dark,
        document: const OfficeDocumentRef(
          docId: 'd1',
          app: OfficeApp.slides,
          keys: OfficeDocKeys(docKey: 'dk', verifyKey: 'vk'),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey<String>('fake-office-page')),
      findsOneWidget,
    );
    expect(page.scripts, isEmpty);
    page.ready();
    await tester.pump();
    expect(page.commandNames, <String>[
      'setConfig',
      'setUser',
      'setTheme',
      'setChrome',
      'openDocument',
    ]);
    expect(
      (page.commandsNamed('setConfig').single['data'] as Map)['assetBaseUrl'],
      'https://office.chuk.chat/assets/',
    );
    expect(
      (page.commandsNamed('setTheme').single['data'] as Map)['theme'],
      'dark',
    );
    expect(
      (page.commandsNamed('setUser').single['data'] as Map)['name'],
      'Ana',
    );
  });

  testWidgets('editor: one title bar (the page), window title follows', (
    WidgetTester tester,
  ) async {
    await open(tester, app());
    expect(find.text('Documents'), findsOneWidget);
    expect(windowTitles.last, 'Chuk Office');
    page.ready();
    await tester.pump();
    expect(
      (page.commandsNamed('setChrome').last['data'] as Map)['hostTitleBar'],
      isTrue,
    );
    page.send('route', <String, Object?>{'path': '/d/d1', 'docId': 'd1'});
    page.send('title', <String, Object?>{
      'docId': 'd1',
      'title': 'Quartalsbericht',
      'app': 'docs',
    });
    await tester.pump();
    // The host header is gone; the page shows the title (no double title).
    expect(find.byKey(const ValueKey<String>('office-title')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('fake-office-page')),
      findsOneWidget,
    );
    expect(
      (page.commandsNamed('setChrome').last['data'] as Map)['hostTitleBar'],
      isFalse,
    );
    expect(windowTitles.last, 'Quartalsbericht - Chuk Office');
    // Back on the start page the header comes back.
    page.send('route', <String, Object?>{'path': '/', 'docId': null});
    await tester.pump();
    expect(find.text('Documents'), findsOneWidget);
    expect(windowTitles.last, 'Chuk Office');
  });

  testWidgets('back goes back inside the page first, then closes', (
    WidgetTester tester,
  ) async {
    await open(tester, app());
    page.ready();
    page.send('route', <String, Object?>{'path': '/d/d1', 'docId': 'd1'});
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(OfficeScreen), findsOneWidget);
    expect(page.scripts.last, 'history.back()');

    page.send('route', <String, Object?>{'path': '/', 'docId': null});
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(OfficeScreen), findsNothing);
  });

  testWidgets('theme change after ready goes to the page', (
    WidgetTester tester,
  ) async {
    await open(tester, app());
    page.ready();
    await tester.pump();
    expect(
      (page.commandsNamed('setTheme').last['data'] as Map)['theme'],
      'light',
    );
    await tester.pumpWidget(app(mode: ThemeMode.dark));
    await tester.pumpAndSettle();
    expect(
      (page.commandsNamed('setTheme').last['data'] as Map)['theme'],
      'dark',
    );
  });

  testWidgets('share request reaches the share handler', (
    WidgetTester tester,
  ) async {
    await open(tester, app());
    page.ready();
    page.send('shareRequested', <String, Object?>{
      'docId': 'd1',
      'title': 'Brief',
      'url': 'https://office.chuk.chat/d/d1#k=abc',
    });
    await tester.pump();
    expect(shares.single.url, 'https://office.chuk.chat/d/d1#k=abc');
  });

  testWidgets('without a WebView (tests) the screen says so', (
    WidgetTester tester,
  ) async {
    await open(tester, app(withFakeView: false));
    expect(
      find.byKey(const ValueKey<String>('office-unavailable-noWebView')),
      findsOneWidget,
    );
    expect(
      find.text(
        OfficeUnavailable.messageFor(
          OfficeUnavailableReason.noWebView,
          de: false,
        ),
      ),
      findsOneWidget,
    );
  });

  group('sidebar entry', () {
    Widget sidebar({bool? showOffice}) => MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => ListView(
            children: showOffice == null
                ? buildSidebarNavigationCards(
                    context: context,
                    showWorkspaces: false,
                    onWorkspacesTapped: () {},
                    onMediaTapped: () {},
                    onNewChatTapped: () {},
                    searchEntry: const SizedBox.shrink(),
                  )
                : buildSidebarNavigationCards(
                    context: context,
                    showWorkspaces: false,
                    onWorkspacesTapped: () {},
                    onMediaTapped: () {},
                    onNewChatTapped: () {},
                    searchEntry: const SizedBox.shrink(),
                    showOffice: showOffice,
                  ),
          ),
        ),
      ),
    );

    testWidgets('flag off (default build): no entry', (
      WidgetTester tester,
    ) async {
      expect(kFeatureOffice, isFalse);
      await tester.pumpWidget(sidebar());
      expect(find.byKey(kSidebarOfficeKey), findsNothing);
      await tester.pumpWidget(sidebar(showOffice: false));
      expect(find.byKey(kSidebarOfficeKey), findsNothing);
    });

    testWidgets('flag on: the entry opens the Office screen', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(sidebar(showOffice: true));
      expect(find.byKey(kSidebarOfficeKey), findsOneWidget);
      expect(find.text('Documents'), findsOneWidget);
      await tester.tap(find.byKey(kSidebarOfficeKey));
      await tester.pumpAndSettle();
      expect(find.byType(OfficeScreen), findsOneWidget);
    });
  });
}
