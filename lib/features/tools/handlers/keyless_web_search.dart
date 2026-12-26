import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:chuk_chat/core/network/browser_user_agent.dart';

/// Free web search that runs on the device, before the paid Brave proxy.
///
/// Exa and Parallel offer their search MCP servers without an API key, with a
/// rate limit per client IP. Calling them from the device gives every user
/// their own quota (one shared server IP would hit the limit at once) and
/// saves Brave calls. Measured 2026-12-26 (10 queries,
/// `_scratch/websearch_compare/`): Exa had the most authoritative top hits
/// and the longest page text (~1.8k chars per hit, ~1.2 s), Parallel was the
/// fastest (~0.75 s, 10 hits, ~1.2k chars) and also answers over IPv6.
/// Firecrawl, TinyFish and Tavily lost (slow, snippets only, or 429 at once).
///
/// Order: Exa, then Parallel. A provider that answers 403/429 rests for a
/// while, so a user over the limit does not wait for it on every search.
/// When every provider fails the caller falls back to Brave. Web builds skip
/// this (no CORS guarantee), as do tests that inject [KeylessSearch].
/// Details: `docs/WEB_SEARCH.md`.

/// One search hit, already shaped like a Brave result.
class KeylessHit {
  const KeylessHit({
    required this.title,
    required this.url,
    required this.description,
    this.published,
  });

  final String title;
  final String url;
  final String description;
  final String? published;

  Map<String, dynamic> toBraveResult() => <String, dynamic>{
    'title': title,
    'url': url,
    'description': description,
    if (published != null) 'age': published,
  };
}

class KeylessSearchResult {
  const KeylessSearchResult({required this.provider, required this.hits});

  /// `exa` or `parallel`.
  final String provider;
  final List<KeylessHit> hits;
}

/// A free search. Returns null when no provider gave hits.
typedef KeylessSearch = Future<KeylessSearchResult?> Function(
  String query,
  int count,
);

/// Never searches; for callers and tests that want Brave only.
Future<KeylessSearchResult?> noKeylessSearch(String query, int count) async =>
    null;

const String kExaMcpUrl = 'https://mcp.exa.ai/mcp';
const String kParallelMcpUrl = 'https://search.parallel.ai/mcp';

/// Text per hit kept for the model. Brave sends ~1k (description plus extra
/// snippets); the top pages are crawled in full after this anyway.
const int kKeylessMaxDescriptionChars = 1200;

const Duration _requestTimeout = Duration(seconds: 8);
const Duration _restAfterRateLimit = Duration(minutes: 10);
const Duration _restAfterForbidden = Duration(minutes: 30);
const Duration _restAfterFailure = Duration(minutes: 2);

final Map<String, DateTime> _restingUntil = <String, DateTime>{};

/// Parallel counts its free tier per session id. One per app run is enough:
/// it never leaves the device in any other request and names no user.
final String _parallelSessionId = _randomHex(32);

String _randomHex(int length) {
  final rnd = Random.secure();
  const digits = '0123456789abcdef';
  return List.generate(length, (_) => digits[rnd.nextInt(16)]).join();
}

@visibleForTesting
void resetKeylessSearchState() => _restingUntil.clear();

@visibleForTesting
bool isKeylessProviderResting(String provider, {DateTime? now}) {
  final until = _restingUntil[provider];
  return until != null && (now ?? DateTime.now()).isBefore(until);
}

/// The default [KeylessSearch]: Exa, then Parallel.
Future<KeylessSearchResult?> searchKeylessWeb(String query, int count) async {
  if (kIsWeb) return null;
  final providers = <String, Future<List<KeylessHit>> Function()>{
    'exa': () => _searchExa(query, count),
    'parallel': () => _searchParallel(query, count),
  };
  for (final entry in providers.entries) {
    if (isKeylessProviderResting(entry.key)) continue;
    try {
      final hits = await entry.value();
      if (hits.isNotEmpty) {
        return KeylessSearchResult(
          provider: entry.key,
          hits: hits.take(count).toList(),
        );
      }
    } on _ProviderRefused catch (e) {
      _restingUntil[entry.key] = DateTime.now().add(e.rest);
      if (kDebugMode) {
        debugPrint('Keyless search ${entry.key}: HTTP ${e.status}');
      }
    } catch (e) {
      _restingUntil[entry.key] = DateTime.now().add(_restAfterFailure);
      if (kDebugMode) {
        debugPrint('Keyless search ${entry.key} failed: ${e.runtimeType}');
      }
    }
  }
  return null;
}

class _ProviderRefused implements Exception {
  const _ProviderRefused(this.status, this.rest);
  final int status;
  final Duration rest;
}

Duration _restFor(http.Response response) {
  if (response.statusCode == 403) return _restAfterForbidden;
  final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
  if (retryAfter != null && retryAfter > 0) {
    return Duration(seconds: min(retryAfter, 3600));
  }
  return response.statusCode == 429 ? _restAfterRateLimit : _restAfterFailure;
}

/// One MCP `tools/call` over streamable HTTP. Both servers answer it without
/// `initialize`. Returns the first text part of the tool result.
Future<String> _mcpToolCall(
  String url,
  String tool,
  Map<String, dynamic> arguments,
) async {
  final response = await http
      .post(
        Uri.parse(url),
        headers: const <String, String>{
          'Accept': 'application/json, text/event-stream',
          'Content-Type': 'application/json',
          'User-Agent': kBrowserUserAgent,
        },
        body: jsonEncode(<String, dynamic>{
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': <String, dynamic>{'name': tool, 'arguments': arguments},
        }),
      )
      .timeout(_requestTimeout);
  if (response.statusCode != 200) {
    throw _ProviderRefused(response.statusCode, _restFor(response));
  }
  return mcpResultText(utf8.decode(response.bodyBytes));
}

/// The first text part of a JSON-RPC tool result, sent as plain JSON or as
/// server-sent events. Throws [FormatException] on an error result.
@visibleForTesting
String mcpResultText(String body) {
  Map<String, dynamic>? message;
  final trimmed = body.trimLeft();
  if (trimmed.startsWith('{')) {
    message = jsonDecode(trimmed) as Map<String, dynamic>;
  } else {
    for (final line in const LineSplitter().convert(body)) {
      if (!line.startsWith('data:')) continue;
      final data = jsonDecode(line.substring(5).trim());
      if (data is Map<String, dynamic> &&
          (data.containsKey('result') || data.containsKey('error'))) {
        message = data;
        break;
      }
    }
  }
  if (message == null) throw const FormatException('No JSON-RPC message');
  if (message['error'] != null) throw const FormatException('Tool error');
  final result = message['result'];
  if (result is! Map || result['isError'] == true) {
    throw const FormatException('Tool error');
  }
  final content = result['content'];
  if (content is List) {
    for (final part in content) {
      if (part is Map && part['text'] is String) {
        final text = part['text'] as String;
        if (text.isNotEmpty) return text;
      }
    }
  }
  return '';
}

/// One line, like a Brave description: the search result is a numbered list
/// that the source chips parse line by line (`web_search_sources.dart`), so a
/// "1." or a URL at the start of a line in page text would fake a hit.
String _clean(String text, int maxChars) {
  final collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.length <= maxChars) return collapsed;
  return '${collapsed.substring(0, maxChars)}...';
}

String? _value(String? raw) {
  final v = raw?.trim();
  return (v == null || v.isEmpty || v == 'N/A') ? null : v;
}

Future<List<KeylessHit>> _searchExa(String query, int count) async {
  final text = await _mcpToolCall(kExaMcpUrl, 'web_search_exa', {
    'query': query,
    'numResults': count,
  });
  return parseExaResults(text);
}

/// Exa's `web_search_exa` text: blocks split by `---`, each with
/// `Title:`, `URL:`, `Published:`, `Author:` lines and then `Highlights:`
/// (or `Text:`) followed by page text.
@visibleForTesting
List<KeylessHit> parseExaResults(String text) {
  final hits = <KeylessHit>[];
  for (final block in text.split(RegExp(r'\n\n---\n\n'))) {
    final url = _value(
      RegExp(r'^URL:(.*)$', multiLine: true).firstMatch(block)?.group(1),
    );
    if (url == null || !url.startsWith('http')) continue;
    final title = _value(
      RegExp(r'^Title:(.*)$', multiLine: true).firstMatch(block)?.group(1),
    );
    final published = _value(
      RegExp(r'^Published:(.*)$', multiLine: true).firstMatch(block)?.group(1),
    );
    final body = RegExp(
      r'^(?:Highlights|Text):[ \t]*\n?([\s\S]*)$',
      multiLine: true,
    ).firstMatch(block)?.group(1);
    hits.add(
      KeylessHit(
        title: title ?? url,
        url: url,
        description: _clean(body ?? '', kKeylessMaxDescriptionChars),
        published: published,
      ),
    );
  }
  return hits;
}

Future<List<KeylessHit>> _searchParallel(String query, int count) async {
  final text = await _mcpToolCall(kParallelMcpUrl, 'web_search', {
    'objective': query,
    'search_queries': <String>[query],
    'session_id': _parallelSessionId,
  });
  return parseParallelResults(text);
}

/// Parallel's `web_search` text: JSON `{"results": [{url, title,
/// publish_date, excerpts: [..]}]}`.
@visibleForTesting
List<KeylessHit> parseParallelResults(String text) {
  final decoded = jsonDecode(text);
  final results = decoded is Map ? decoded['results'] : null;
  if (results is! List) return const <KeylessHit>[];
  final hits = <KeylessHit>[];
  for (final r in results) {
    if (r is! Map) continue;
    final url = _value(r['url']?.toString());
    if (url == null || !url.startsWith('http')) continue;
    final excerpts = r['excerpts'];
    final body = excerpts is List ? excerpts.join('\n') : '';
    hits.add(
      KeylessHit(
        title: _value(r['title']?.toString()) ?? url,
        url: url,
        description: _clean(body, kKeylessMaxDescriptionChars),
        published: _value(r['publish_date']?.toString()),
      ),
    );
  }
  return hits;
}
