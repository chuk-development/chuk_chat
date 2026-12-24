import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/maps/widgets/map_block_renderer.dart';

Widget _host(String json) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(child: MapBlockWidget(jsonString: json)),
  ),
);

void main() {
  testWidgets('features map lists every feature and opens its details', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host('''
{"title":"Sperrungen Preetz","features":[
 {"kind":"closure","line":[[54.2417,10.2894],[54.2430,10.2900]],"label":"Wakendorfer Straße","dates":"26.10. – 30.10.","detour":"über Kührener Straße"},
 {"kind":"detour","line":"54.24,10.28; 54.25,10.29","label":"Umleitung"},
 {"kind":"info","lat":54.23,"lon":10.28,"label":"Rathaus"}
]}'''),
    );
    await tester.pump();

    expect(find.text('Sperrungen Preetz'), findsOneWidget);
    expect(find.text('Wakendorfer Straße'), findsOneWidget);
    expect(find.text('Umleitung'), findsWidgets);
    expect(find.text('Rathaus'), findsOneWidget);

    await tester.tap(find.text('Wakendorfer Straße'));
    await tester.pumpAndSettle();
    expect(find.textContaining('über Kührener Straße'), findsOneWidget);
    expect(find.text('26.10. – 30.10.'), findsWidgets);
  });

  testWidgets('invalid marker lists and route endpoints are ignored', (
    tester,
  ) async {
    for (final json in [
      '{"markers":"missing"}',
      '{"type":"places","places":{}}',
      '{"type":"route","from":"town","to":{"lat":1,"lon":2}}',
    ]) {
      await tester.pumpWidget(_host(json));
      expect(tester.takeException(), isNull);
      expect(find.text('Tap to explore'), findsNothing);
    }
  });

  testWidgets('places tolerate scalar metadata and keep their details', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host('''
      {"type":"places","title":"Cafés","places":[
        {"name":"Park","lat":"52","lon":13,"price_range":2,"cuisine":{}},
        {"name":"Park","lat":52,"lon":13,"phone":1234}
      ]}
    '''),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Cafés'), findsOneWidget);
    expect(find.text('1 results'), findsOneWidget);
    expect(find.text('1234'), findsOneWidget);
  });

  testWidgets('a block with no usable geometry renders nothing, no error', (
    tester,
  ) async {
    await tester.pumpWidget(_host('{"features":[{"label":"x"}, 5]}'));
    await tester.pump();
    expect(find.textContaining('could not be drawn'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
