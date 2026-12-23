// The screen with a fake page: a file handed to the screen goes out as
// importFile after ready; an export (saveFile) reaches the save handler;
// notices show in the bar above the view when the native view would cover
// a snackbar (Linux).

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/office/bridge/office_bridge_protocol.dart';
import 'package:chuk_chat/features/office/screens/office_screen.dart';
import 'package:chuk_chat/features/office/services/office_host_controller.dart';
import 'package:chuk_chat/features/office/storage/office_document_index.dart';

class _Page implements OfficeWebTransport {
  OfficeHostController? controller;
  final List<Map<String, Object?>> commands = <Map<String, Object?>>[];

  List<String> get names => <String>[
    for (final Map<String, Object?> c in commands) c['name']! as String,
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
    final RegExpMatch? m = RegExp(r'b\.receive\((".*")\);').firstMatch(script);
    if (m != null) {
      commands.add(
        (jsonDecode(jsonDecode(m.group(1)!) as String) as Map)
            .cast<String, Object?>(),
      );
    }
    return null;
  }
}

class _View extends StatefulWidget {
  const _View({required this.controller, required this.page});

  final OfficeHostController controller;
  final _Page page;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  static int builds = 0;

  @override
  void initState() {
    super.initState();
    builds++;
    widget.page.controller = widget.controller;
    widget.controller.attach(widget.page);
  }

  @override
  Widget build(BuildContext context) =>
      const SizedBox.expand(key: ValueKey<String>('fake-office-page'));
}

void main() {
  late _Page page;
  late List<OfficeSavedFile> saved;

  setUp(() {
    page = _Page();
    saved = <OfficeSavedFile>[];
    _ViewState.builds = 0;
  });

  Widget app({OfficeImportFile? importFile, bool inline = true}) => MaterialApp(
    home: OfficeScreen(
      importFile: importFile,
      user: OfficeUser.forId('u1', name: 'Ana'),
      index: OfficeDocumentIndex(userId: null),
      viewBuilder: (BuildContext context, OfficeHostController c) =>
          _View(controller: c, page: page),
      onSaveFile:
          (BuildContext context, OfficeSavedFile f, OfficeNotify notify) async {
            saved.add(f);
            notify('Gespeichert');
          },
      windowTitleSetter: (String _) async {},
      inlineNotices: inline,
    ),
  );

  testWidgets('a handed file goes out as importFile after ready', (
    WidgetTester tester,
  ) async {
    final Uint8List bytes = Uint8List.fromList(utf8.encode('# Hallo Office'));
    await tester.pumpWidget(
      app(
        importFile: OfficeImportFile(name: 'Notiz.md', bytes: bytes),
      ),
    );
    expect(page.commands, isEmpty);
    page.ready();
    await tester.pump();
    expect(page.names, containsAllInOrder(<String>['setConfig', 'importFile']));
    final Map<String, Object?> part = page.commands.lastWhere(
      (Map<String, Object?> c) => c['name'] == 'importFile',
    );
    final Map<Object?, Object?> data = part['data']! as Map<Object?, Object?>;
    expect(data['name'], 'Notiz.md');
    expect(
      utf8.decode(base64Decode(data['data']! as String)),
      '# Hallo Office',
    );

    // The page refuses it: the user hears about it.
    page.controller!.handleMessage(
      jsonEncode(<String, Object?>{
        'v': 1,
        'type': 'result',
        'id': part['id'],
        'ok': false,
        'error': 'x',
      }),
    );
    await tester.pump();
    // English UI in this test app; the notice is in the bar.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('office-notice')),
        matching: find.textContaining('could not be opened in Office'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an export reaches the save handler; notice above the view', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(app());
    page.ready();
    await tester.pump();
    page.send('saveFile', <String, Object?>{
      'transferId': 't1',
      'name': 'Angebot.pdf',
      'mime': 'application/pdf',
      'size': 3,
      'index': 0,
      'count': 1,
      'data': base64Encode(<int>[37, 80, 68]),
    });
    await tester.pump();
    expect(saved.single.name, 'Angebot.pdf');
    expect(saved.single.bytes, <int>[37, 80, 68]);
    // The notice is a bar above the view, not a snackbar under it.
    expect(find.byKey(const ValueKey<String>('office-notice')), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    final Rect bar = tester.getRect(
      find.byKey(const ValueKey<String>('office-notice')),
    );
    final Rect view = tester.getRect(
      find.byKey(const ValueKey<String>('fake-office-page')),
    );
    expect(bar.bottom, lessThanOrEqualTo(view.top));
    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(const ValueKey<String>('office-notice')), findsNothing);
  });

  testWidgets('without inline notices a snackbar is used', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(app(inline: false));
    page.ready();
    page.send('saveFile', <String, Object?>{
      'transferId': 't2',
      'name': 'a.pdf',
      'mime': 'application/pdf',
      'size': 1,
      'index': 0,
      'count': 1,
      'data': base64Encode(<int>[1]),
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey<String>('office-notice')), findsNothing);
    expect(find.text('Gespeichert'), findsOneWidget);
  });

  testWidgets('hiding the header does not rebuild the page view', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(app());
    page.ready();
    await tester.pump();
    page.send('route', <String, Object?>{'path': '/d/a', 'docId': 'a'});
    await tester.pump();
    page.send('route', <String, Object?>{'path': '/', 'docId': null});
    await tester.pump();
    expect(_ViewState.builds, 1);
  });
}
