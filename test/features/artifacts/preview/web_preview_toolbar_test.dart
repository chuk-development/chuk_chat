import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/preview/web_preview_toolbar.dart';

void main() {
  late TextEditingController address;
  late FocusNode focus;

  setUp(() {
    address = TextEditingController(text: 'https://www.google.com/');
    focus = FocusNode();
  });

  tearDown(() {
    address.dispose();
    focus.dispose();
  });

  Future<List<String>> pump(
    WidgetTester tester, {
    required double width,
    bool showAddress = true,
  }) async {
    final submitted = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: WebPreviewToolbar(
                address: address,
                focusNode: focus,
                showAddress: showAddress,
                navigation: true,
                onBack: () {},
                onForward: () {},
                onReload: () {},
                picker: IconButton(
                  icon: const Icon(Icons.ads_click),
                  onPressed: () {},
                ),
                onExternal: () {},
                onSubmitted: submitted.add,
                onClose: () {},
              ),
            ),
          ),
        ),
      ),
    );
    return submitted;
  }

  testWidgets('one slim row: navigation, address, actions', (tester) async {
    await pump(tester, width: 900);
    final bar = tester.getSize(find.byType(WebPreviewToolbar));
    // The old title row (56) plus the address row (~60) was ~116 px.
    expect(bar.height, lessThanOrEqualTo(56));
    final field = tester.getRect(find.byKey(WebPreviewToolbar.addressKey));
    final back = tester.getRect(find.byTooltip('Back'));
    final close = tester.getRect(find.byTooltip('Close'));
    expect(back.center.dy, closeTo(field.center.dy, 1));
    expect(close.center.dy, closeTo(field.center.dy, 1));
    expect(back.right, lessThanOrEqualTo(field.left));
    expect(close.left, greaterThanOrEqualTo(field.right));
    expect(find.byTooltip('Reload'), findsOneWidget);
    expect(find.byTooltip('Open in browser'), findsOneWidget);
    expect(find.text('Web preview'), findsNothing);
  });

  testWidgets('Enter in the address field navigates', (tester) async {
    final submitted = await pump(tester, width: 900);
    await tester.tap(find.byKey(WebPreviewToolbar.addressKey));
    await tester.enterText(
      find.byKey(WebPreviewToolbar.addressKey),
      'example.com',
    );
    await tester.testTextInput.receiveAction(TextInputAction.go);
    expect(submitted, ['example.com']);
  });

  testWidgets('narrow pane puts the address under the buttons', (tester) async {
    await pump(tester, width: 380);
    expect(tester.takeException(), isNull);
    final field = tester.getRect(find.byKey(WebPreviewToolbar.addressKey));
    final back = tester.getRect(find.byTooltip('Back'));
    expect(field.top, greaterThanOrEqualTo(back.bottom - 4));
  });

  testWidgets('a pending request shows only close', (tester) async {
    await pump(tester, width: 900, showAddress: false);
    expect(find.byKey(WebPreviewToolbar.addressKey), findsNothing);
    expect(find.byTooltip('Close'), findsOneWidget);
  });
}
