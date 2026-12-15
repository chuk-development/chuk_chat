import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;

import 'package:chuk_chat/features/settings/services/device_crawl_setting.dart';
import 'package:chuk_chat/core/network/host_lookup.dart';
import 'package:chuk_chat/core/network/non_public_ip.dart';
import 'package:chuk_chat/core/files/public_download.dart';

typedef DevicePage = ({String content, bool truncated, String? error});
typedef PageReader = Future<DevicePage?> Function(String url, int maxChars);

/// A null result delegates to the existing server renderer. Denials, network
/// errors and unsafe redirects are terminal and cannot trigger a second fetch.
Future<DevicePage?> readDevicePage(
  String url,
  int maxChars, {
  http.Client? client,
  Future<List<String>> Function(String) lookup = lookupHostAddresses,
  Future<bool> Function() enabled = DeviceCrawlSetting.read,
}) async {
  if (!await enabled()) return null;
  final uri = Uri.tryParse(url);
  if (uri == null) return _failed('Invalid web address');
  final connection = client ?? publicOnlyHttpClient(isNonPublicIp);
  if (connection == null) return null;
  try {
    final response = await downloadPublicUrl(
      connection,
      uri,
      maxBytes: 1024 * 1024,
      lookup: lookup,
      deadline: DateTime.now().add(const Duration(seconds: 12)),
      webPage: true,
    );
    final mime = response.contentType?.split(';').first.trim().toLowerCase();
    if (!const {
      'text/html',
      'application/xhtml+xml',
      'text/plain',
      'text/markdown',
    }.contains(mime)) {
      return null;
    }
    return await compute(extractDevicePage, (
      bytes: response.bytes,
      html: mime == 'text/html' || mime == 'application/xhtml+xml',
      limit: maxChars,
      baseUrl: response.uri,
    ));
  } on DownloadFailure catch (e) {
    return _failed(e.reason);
  } catch (_) {
    return _failed('Could not read the page on this device');
  } finally {
    if (client == null) connection.close();
  }
}

DevicePage _failed(String error) =>
    (content: '', truncated: false, error: error);

/// Parse inert markup off the UI isolate. Never execute scripts or request
/// subresources. A script-only shell can still be rendered on the server.
DevicePage? extractDevicePage(
  ({Uint8List bytes, bool html, int limit, Uri? baseUrl}) input,
) {
  final raw = utf8.decode(input.bytes, allowMalformed: true);
  String text = raw.trim();
  if (input.html) {
    final document = html.parse(raw);
    final hasScripts = document.querySelector('script') != null;
    for (final node in document.querySelectorAll(
      'script,style,noscript,svg,template,nav,footer,aside,form,iframe,canvas,[hidden],[aria-hidden="true"]',
    )) {
      node.remove();
    }
    final main = document.querySelector('main, [role="main"]') ?? document.body;
    if (main == null) return null;
    final buffer = StringBuffer();
    void visit(dom.Node node, int depth) {
      if (depth > 80 || buffer.length > input.limit + 1500) return;
      if (node is dom.Text) {
        buffer.write(node.data.replaceAll(RegExp(r'\s+'), ' '));
        return;
      }
      final block =
          node is dom.Element &&
          const {
            'h1',
            'h2',
            'h3',
            'h4',
            'h5',
            'h6',
            'article',
            'section',
            'div',
            'li',
            'p',
            'pre',
            'br',
            'tr',
            'td',
            'th',
            'blockquote',
          }.contains(node.localName);
      if (block) buffer.writeln();
      // Light Markdown, like the server's crawl: headings, list items and
      // links keep their shape.
      final name = node is dom.Element ? node.localName : null;
      final level = switch (name) {
        'h1' => 1,
        'h2' => 2,
        'h3' => 3,
        'h4' => 4,
        'h5' => 5,
        'h6' => 6,
        _ => 0,
      };
      if (level > 0) buffer.write('${'#' * level} ');
      if (name == 'li') buffer.write('- ');
      final href = name == 'a'
          ? (node as dom.Element).attributes['href']
          : null;
      final link = href == null || (node.text ?? '').trim().isEmpty
          ? null
          : _absoluteLink(input.baseUrl, href);
      if (link != null) buffer.write('[');
      for (final child in node.nodes) {
        visit(child, depth + 1);
      }
      if (link != null) buffer.write(']($link)');
      if (block) buffer.writeln();
    }

    visit(main, 0);
    text = buffer
        .toString()
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
    if (text.length < 3000 &&
        RegExp(
          r'captcha|verify you are human|access denied|request blocked|too many requests|403 forbidden|enable javascript and cookies',
          caseSensitive: false,
        ).hasMatch('${document.querySelector("title")?.text}\n$text')) {
      return _failed('The site denied access.');
    }
    if (hasScripts && text.length < 200) return null;
  }
  if (text.isEmpty) return _failed('No readable text');
  // Callers ask for up to offset + one part (web_crawl paging).
  final limit = input.limit.clamp(1, 200000);
  return (
    content: text.substring(0, text.length.clamp(0, limit)),
    truncated: text.length > limit,
    error: null,
  );
}

/// [href] as an absolute http(s) link, or null for anchors, scripts and
/// other schemes (the text is kept, the link is dropped).
String? _absoluteLink(Uri? base, String href) {
  final raw = href.trim();
  if (raw.isEmpty || raw.startsWith('#')) return null;
  final parsed = Uri.tryParse(raw);
  if (parsed == null) return null;
  final resolved = base == null ? parsed : base.resolveUri(parsed);
  if (resolved.scheme != 'http' && resolved.scheme != 'https') return null;
  return resolved.toString();
}
