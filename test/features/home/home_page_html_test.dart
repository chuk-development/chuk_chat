import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/home/models/home_document.dart';
import 'package:chuk_chat/features/home/render/home_page_html.dart';
import 'package:chuk_chat/features/home/render/home_templates.dart';

/// docs/HOME_HTML.md §4: the page the app builds, and its sandbox.
void main() {
  HomeDocument doc(List<HomeWidget> widgets, {String? header}) =>
      HomeDocument(widgets: widgets, header: header);

  test('theme variables, bridge, widgets in order, one script each', () {
    final String page = buildHomePage(
      doc([
        const HomeWidget(id: 'a', title: 'A', html: '<p>one</p>', js: 'w;'),
        const HomeWidget(
          id: 'b',
          title: 'B',
          size: HomeSize.full,
          html: '<p>two</p>',
        ),
      ]),
      theme: HomeTheme.light,
      device: 'phone',
    );
    expect(page, contains('--bg:#f7f5f2'));
    expect(page, contains('window, \'chuk\''));
    expect(page.indexOf('data-id="a"'), lessThan(page.indexOf('data-id="b"')));
    expect(page, contains('data-size="full"'));
    expect(page, contains('chuk._run("a",function(w){'));
    expect(page, isNot(contains('chuk._run("b"')), reason: 'b has no js');
    expect(page, contains('class="home-date"'), reason: 'default header');
  });

  test('widget js and css cannot close their tags; states are escaped', () {
    final String page = buildHomePage(
      doc([
        const HomeWidget(
          id: 'x',
          title: 'X',
          css: 'a{}</style><script>alert(1)</script>',
          js: 'let s = "</script><script>alert(2)//";',
          state: {'t': '</script><b>'},
        ),
      ]),
      theme: HomeTheme.light,
      device: 'desktop',
    );
    expect(page, isNot(contains('</style><script>alert(1)')));
    expect(page, isNot(contains('"</script><script>alert(2)')));
    expect(page, isNot(contains('"</script><b>"')));
    expect(page, contains(r'\u003c/script>\u003cb>'));
  });

  test('a custom header replaces the default; "" hides it', () {
    expect(
      buildHomePage(
        doc([], header: '<h1>Mine</h1>'),
        theme: HomeTheme.light,
        device: 'phone',
      ),
      allOf(contains('<h1>Mine</h1>'), isNot(contains('class="home-date"'))),
    );
    expect(
      buildHomePage(
        doc([], header: ''),
        theme: HomeTheme.light,
        device: 'phone',
      ),
      isNot(contains('class="home-header"')),
    );
  });

  test('an empty Home shows the hint', () {
    final String page = buildHomePage(
      HomeDocument.empty,
      theme: const HomeTheme(
        dark: true,
        bg: '#000000',
        surface: '#111111',
        surface2: '#222222',
        text: '#ffffff',
        muted: '#999999',
        accent: '#88aaff',
        onAccent: '#000000',
        outline: '#333333',
        good: '#0f0',
        warn: '#fa0',
        bad: '#f00',
        emptyTitle: 'Empty <here>',
        emptyBody: 'Ask',
      ),
      device: 'phone',
    );
    expect(page, contains('Empty &lt;here&gt;'));
    expect(page, contains('color-scheme:dark'));
  });

  test('the frame page allows no network; the wrapper only its channel', () {
    const String lib = 'http://127.0.0.1:1/tok/lib/';
    const String channel = 'http://127.0.0.1:1/tok/home/id/';
    final String frame = homeFramePage('<p>x</p>', libBase: lib);
    expect(frame, contains("connect-src 'none'"));
    final String csp = homeWrapperCsp(libSource: lib, channelBase: channel);
    expect(csp, contains('connect-src $channel'));
    expect(csp, isNot(contains("connect-src 'none'")));
    final String wrapper = buildHomeWrapper(
      framePage: frame,
      libBase: lib,
      channelBase: channel,
      background: '#000000;}body{x',
    );
    expect(wrapper, contains('sandbox="allow-scripts"'));
    expect(wrapper, isNot(contains('allow-same-origin')));
    expect(wrapper, isNot(contains(';}body{x')), reason: 'colour is cleaned');
    // The frame's own CSP stays inside the srcdoc.
    expect(
      wrapper,
      contains('connect-src &#39;none&#39;').or(contains("connect-src 'none'")),
    );
  });

  test('templates build valid widgets', () {
    for (final String kind in [
      'tracker',
      'checklist',
      'note',
      'metric',
      'prompts',
      'weather',
    ]) {
      final HomeWidget w = homeTemplate(
        kind: kind,
        id: kind,
        title: '<$kind>',
        size: HomeSize.half,
        state: const {},
      );
      validateHomeDocument(HomeDocument(widgets: [w]));
      expect(w.html, contains('&lt;$kind&gt;'));
    }
  });
}

extension on Matcher {
  Matcher or(Matcher other) => anyOf(this, other);
}
