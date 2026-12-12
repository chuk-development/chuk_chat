import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_all_linux/webview_all_linux.dart';
import 'package:webview_platform_interface/webview_platform_interface.dart'
    as web;

import 'package:chuk_chat/services/artifacts/preview_actions.dart';
import 'package:chuk_chat/widgets/app_notification.dart';
import 'package:chuk_chat/widgets/artifact_html/linux_webkit_check.dart';
import 'package:chuk_chat/widgets/artifact_html/linux_preview_surface.dart';
import 'package:chuk_chat/widgets/floating_app_bar.dart';
import 'package:chuk_chat/widgets/html_artifact_view.dart';
import 'package:chuk_chat/widgets/pane_header.dart';
import 'package:chuk_chat/widgets/web_preview_panel.dart';

/// Deliberately separate from HtmlArtifactView. Only a user-approved site
/// gets network access. Neither renderer exposes shell or Dart commands.
class SitePreview extends StatefulWidget {
  const SitePreview({
    super.key,
    required this.chatId,
    required this.request,
    this.onNavigate,
    this.restoredUrl,
    required this.onClose,
  });
  final String chatId;
  final PreviewOpen? request;
  final ValueChanged<Uri>? onNavigate;
  final Uri? restoredUrl;
  final VoidCallback onClose;

  @override
  State<SitePreview> createState() => _SitePreviewState();
}

class _SitePreviewState extends State<SitePreview> {
  final _preview = ArtifactPreviewController();
  final _address = TextEditingController();
  final _focus = FocusNode();
  late VoidCallback _unbind;
  VoidCallback? _detach;
  Uri? _initial;
  Uri? _current;
  bool _loading = false;
  bool _failed = false;
  bool _invalid = false;
  int _epoch = 0;
  int _page = 0;
  Completer<bool>? _decision;
  String? _question;
  Future<void> Function()? _back;
  Future<void> Function()? _forward;
  Future<void> Function()? _reload;

  bool get _de => Localizations.localeOf(context).languageCode == 'de';
  bool get _available => !Platform.isLinux || linuxInlineWebViewAvailable();

  @override
  void initState() {
    super.initState();
    _unbind = PreviewActions.bindPane(
      widget.chatId,
      _run,
      visible: () => mounted && previewInFront(context),
    );
    final request = widget.request;
    if (widget.restoredUrl case final restored?) {
      _address.text = restored.toString();
      // Restoring a chat must not send a new request to a remote server.
    } else if (request != null) {
      _address.text = request.url.toString();
      unawaited(
        request.result.then((_) {
          if (mounted && _initial == null) setState(() {});
        }),
      );
    }
  }

  @override
  void didUpdateWidget(SitePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatId != widget.chatId) {
      _unbind();
      _unbind = PreviewActions.bindPane(
        widget.chatId,
        _run,
        visible: () => mounted && previewInFront(context),
      );
      _decide(false);
    }
  }

  void _decide(bool approved) {
    final decision = _decision;
    if (decision != null && !decision.isCompleted) decision.complete(approved);
  }

  void _invalidate() {
    _page++;
    _detach?.call();
    _detach = null;
    _decide(false);
    _decision = null;
    _question = null;
  }

  @override
  void dispose() {
    _unbind();
    _invalidate();
    widget.request?.cancel();
    _address.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _go(String input, {bool approved = false}) {
    final url = previewAddress(input, typed: !approved);
    if (url == null) {
      setState(() => _invalid = true);
      return;
    }
    if (!approved) widget.request?.cancel();
    _focus.unfocus();
    _invalidate();
    setState(() {
      _address.text = url.toString();
      _epoch++;
      _initial = _current = url;
      _failed = _invalid = false;
      _loading = _available;
      _back = _forward = _reload = null;
    });
    if (!_available) {
      widget.request?.finish(previewError('No embedded browser available.'));
    }
  }

  void _start(int epoch, String? raw) {
    if (!mounted || epoch != _epoch) return;
    _invalidate();
    setState(() {
      _loading = true;
      _current = previewAddress(raw ?? '');
      if (!_focus.hasFocus) _address.text = _current?.toString() ?? '';
    });
  }

  void _ready(
    int epoch,
    String? raw,
    Future<Object?> Function(String) evaluate,
    Future<void> Function() back,
    Future<void> Function() forward,
    Future<void> Function() reload,
  ) {
    if (!mounted || epoch != _epoch || _failed) return;
    final url = previewAddress(raw ?? '');
    if (url == null) return _fail(epoch);
    _invalidate();
    _detach = _preview.attachNative(evaluate, sandboxed: false);
    _back = back;
    _forward = forward;
    _reload = reload;
    setState(() {
      _current = url;
      if (!_focus.hasFocus) _address.text = url.toString();
      _loading = false;
    });
    widget.onNavigate?.call(url);
    widget.request?.finish({'ok': true, 'origin': url.origin});
  }

  void _fail(int epoch) {
    if (!mounted || epoch != _epoch || _failed) return;
    _invalidate();
    widget.request?.finish(previewError('The page could not load.'));
    setState(() {
      _failed = true;
      _loading = false;
    });
  }

  // GTK paints above Flutter overlays. The confirmation lives in the pane
  // outside the web surface, never in the page or a dialog behind it.
  Future<PreviewResult> _run(
    String action, {
    String? selector,
    String? text,
  }) async {
    final site = _current;
    if (!mounted ||
        !previewInFront(context) ||
        !_preview.ready ||
        site == null ||
        _loading ||
        _decision != null) {
      return previewError('No active site or another action is pending.');
    }
    final page = _page;
    final decision = Completer<bool>();
    final description = switch (action) {
      'snapshot' =>
        _de
            ? 'Sichtbare Elemente mit dem Modell teilen?'
            : 'Share visible elements with the model?',
      'type' =>
        _de ? '„$text“ in $selector eingeben?' : 'Type “$text” into $selector?',
      _ => _de ? '$selector anklicken?' : 'Click $selector?',
    };
    setState(() {
      _decision = decision;
      _question = '${site.origin}\n$description';
    });
    final approved = await decision.future.timeout(
      const Duration(seconds: 90),
      onTimeout: () => false,
    );
    if (mounted && _decision == decision) {
      setState(() {
        _question = null;
        _decision = null;
      });
    }
    if (!approved || !mounted || page != _page || !previewInFront(context)) {
      return previewError('Action declined or page changed. Do not retry.');
    }
    return _preview.run(action, selector: selector, text: text);
  }

  Future<void> _external(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The desktop may not have a default browser.
    }
    if (mounted) {
      AppNotifications.show(
        context,
        _de
            ? 'Browser konnte nicht geöffnet werden.'
            : 'Could not open browser.',
      );
    }
  }

  Widget _site(int epoch, Uri url) {
    if (_failed || !_available) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              !_available
                  ? (_de
                        ? 'Für die Vorschau wird WebKitGTK 4.1 benötigt.'
                        : 'Preview requires WebKitGTK 4.1.')
                  : (_de
                        ? 'Seite konnte nicht geladen werden.'
                        : 'Could not load this page.'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => _external(_current ?? url),
              child: Text(_de ? 'Im Browser öffnen' : 'Open in browser'),
            ),
          ],
        ),
      );
    }
    final Widget view;
    if (Platform.isLinux) {
      view = _LinuxSite(
        key: ValueKey(epoch),
        url: url,
        onStart: (value) => _start(epoch, value),
        onReady: (value, c) => _ready(
          epoch,
          value,
          c.runJavaScriptReturningResult,
          c.goBack,
          c.goForward,
          c.reload,
        ),
        onFailed: () => _fail(epoch),
      );
    } else {
      view = InAppWebView(
        key: ValueKey(epoch),
        initialUrlRequest: URLRequest(url: WebUri.uri(url)),
        initialSettings: InAppWebViewSettings(
          incognito: true,
          cacheEnabled: false,
          javaScriptEnabled: true,
          javaScriptCanOpenWindowsAutomatically: false,
          supportMultipleWindows: false,
          useShouldOverrideUrlLoading: true,
          allowFileAccess: false,
          allowContentAccess: false,
          allowFileAccessFromFileURLs: false,
          allowUniversalAccessFromFileURLs: false,
          thirdPartyCookiesEnabled: false,
          geolocationEnabled: false,
          mediaPlaybackRequiresUserGesture: true,
        ),
        shouldOverrideUrlLoading: (_, action) async =>
            previewAddress(action.request.url?.toString() ?? '') == null
            ? NavigationActionPolicy.CANCEL
            : NavigationActionPolicy.ALLOW,
        onCreateWindow: (_, _) async => false,
        onPermissionRequest: (_, request) async => PermissionResponse(
          resources: request.resources,
          action: PermissionResponseAction.DENY,
        ),
        onLoadStart: (_, value) => _start(epoch, value?.toString()),
        onLoadStop: (c, value) => _ready(
          epoch,
          value?.toString(),
          (source) => c.evaluateJavascript(source: source),
          c.goBack,
          c.goForward,
          c.reload,
        ),
        onReceivedError: (_, request, _) {
          if (request.isForMainFrame == true) _fail(epoch);
        },
      );
    }
    return view;
  }

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final url = _initial;
    final question = _question;
    final close = MaterialLocalizations.of(context).closeButtonTooltip;
    final pending = request != null && request.pending && url == null;
    final actions = <Widget>[
      if (url != null && _available && !_failed) ...[
        ArtifactInspector.button(
          key: ValueKey((_epoch, _page)),
          controller: _preview,
          onElementSelected: (element) => referenceElement(
            context,
            widget.chatId,
            element,
            page: _current?.origin,
          ),
        ),
        FloatingHeaderButton(
          icon: Icons.arrow_back,
          tooltip: _de ? 'Zurück' : 'Back',
          onPressed: _back,
        ),
        FloatingHeaderButton(
          icon: Icons.arrow_forward,
          tooltip: _de ? 'Vor' : 'Forward',
          onPressed: _forward,
        ),
        FloatingHeaderButton(
          icon: Icons.refresh,
          tooltip: _de ? 'Neu laden' : 'Reload',
          onPressed: _reload,
        ),
      ],
      if (_current case final current?)
        FloatingHeaderButton(
          icon: Icons.open_in_new,
          tooltip: _de ? 'Im Browser öffnen' : 'Open in browser',
          onPressed: () => _external(current),
        ),
      FloatingHeaderButton(
        icon: Icons.close,
        tooltip: close,
        onPressed: widget.onClose,
      ),
    ];
    return Column(
      children: [
        TooltipTheme(
          data: TooltipTheme.of(context).copyWith(preferBelow: false),
          child: LayoutBuilder(
            builder: (_, size) {
              // Keep the full set of browser controls usable in a narrow split.
              if (size.maxWidth < 410 && actions.length > 2) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    children: actions,
                  ),
                );
              }
              return PaneHeader.text(
                icon: Icons.language,
                text: _de ? 'Webvorschau' : 'Web preview',
                actions: actions,
              );
            },
          ),
        ),
        if (!pending)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              controller: _address,
              focusNode: _focus,
              autofocus: url == null,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: _go,
              onTap: () => _address.selection = TextSelection(
                baseOffset: 0,
                extentOffset: _address.text.length,
              ),
              decoration: InputDecoration(
                isDense: true,
                hintText: _de
                    ? 'Webadresse oder localhost:3000'
                    : 'Web address or localhost:3000',
                errorText: _invalid
                    ? (_de
                          ? 'HTTP- oder HTTPS-Adresse eingeben'
                          : 'Enter an HTTP or HTTPS address')
                    : null,
                filled: true,
                fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(26),
                  borderSide: BorderSide.none,
                ),
                suffixIcon: FloatingHeaderButton(
                  icon: Icons.arrow_forward,
                  tooltip: _de ? 'Öffnen' : 'Go',
                  onPressed: () => _go(_address.text),
                ),
              ),
            ),
          ),
        if (_loading) const LinearProgressIndicator(minHeight: 2),
        if (pending || question != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pending)
                  Text(
                    _de
                        ? 'Angeforderte Website öffnen?'
                        : 'Open the requested site?',
                  ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .2,
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      question ?? request?.url.toString() ?? '',
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OverflowBar(
                  spacing: 8,
                  alignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () {
                        if (pending) {
                          widget.onClose();
                        } else {
                          _decide(false);
                        }
                      },
                      child: Text(_de ? 'Ablehnen' : 'Deny'),
                    ),
                    FilledButton(
                      onPressed: () {
                        if (pending) {
                          if (request.pending && previewInFront(context)) {
                            _go(request.url.toString(), approved: true);
                          }
                        } else {
                          _decide(true);
                        }
                      },
                      child: Text(_de ? 'Einmal erlauben' : 'Allow once'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (url != null)
          Expanded(child: _site(_epoch, url))
        else if (!pending)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _de
                      ? 'Öffne eine Webseite und wähle ein Element für deine nächste Nachricht aus.'
                      : 'Open a page and select an element for your next message.',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LinuxSite extends StatefulWidget {
  const _LinuxSite({
    super.key,
    required this.url,
    required this.onStart,
    required this.onReady,
    required this.onFailed,
  });
  final Uri url;
  final ValueChanged<String> onStart;
  final void Function(String, LinuxWebViewController) onReady;
  final VoidCallback onFailed;
  @override
  State<_LinuxSite> createState() => _LinuxSiteState();
}

class _LinuxSiteState extends State<_LinuxSite> {
  LinuxWebViewController? _controller;
  @override
  void initState() {
    super.initState();
    unawaited(_configure());
  }

  Future<void> _configure() async {
    try {
      final c = PreviewWebViewController(
        const LinuxWebViewControllerCreationParams(
          incognito: true,
          developerExtrasEnabled: false,
          downloadsEnabled: false,
          javascriptCanOpenWindowsAutomatically: false,
          allowFileAccessFromFileUrls: false,
          allowUniversalAccessFromFileUrls: false,
          mediaPlaybackRequiresUserGesture: true,
        ),
      );
      _controller = c;
      final delegate = LinuxNavigationDelegate(
        const LinuxNavigationDelegateCreationParams(),
      );
      await delegate.setOnNavigationRequest(
        (request) => previewAddress(request.url) == null
            ? web.NavigationDecision.prevent
            : web.NavigationDecision.navigate,
      );
      await delegate.setOnPageStarted((url) {
        if (mounted) widget.onStart(url);
      });
      await delegate.setOnPageFinished((url) {
        if (mounted) widget.onReady(url, c);
      });
      await delegate.setOnWebResourceError((error) {
        if (mounted && error.isForMainFrame == true) widget.onFailed();
      });
      await c.setPlatformNavigationDelegate(delegate);
      await c.setOnPlatformPermissionRequest(
        (request) => unawaited(request.deny()),
      );
      await c.setOnProcessFailed((_) {
        if (mounted) widget.onFailed();
      });
      await c.setJavaScriptMode(web.JavaScriptMode.unrestricted);
      if (mounted) await c.loadRequest(web.LoadRequestParams(uri: widget.url));
    } catch (_) {
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onFailed();
        });
      }
    }
  }

  @override
  void dispose() {
    final c = _controller;
    if (c != null) unawaited(c.dispose().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (c == null) return const SizedBox.expand();
    return LinuxPreviewSurface(controller: c);
  }
}
