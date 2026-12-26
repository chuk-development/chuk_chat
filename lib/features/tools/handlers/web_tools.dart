import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart'
    show
        capToolResultForModel,
        kToolResultHeadCodePoints,
        kToolResultPrunedMarker,
        kToolResultTailCodePoints;
import 'package:chuk_chat/core/network/multiplex_tool_proxy.dart';
import 'package:chuk_chat/features/tools/handlers/device_web_reader.dart';
import 'package:chuk_chat/features/tools/handlers/keyless_web_search.dart';
import 'package:chuk_chat/core/data/json_helpers.dart';
import 'package:chuk_chat/features/tools/parsing/untrusted_content.dart';

// Two crawled pages was too thin — portals disagree, and the operator's
// own site fell outside the window. The fetches run together, so reading
// four costs prompt size, not wall-clock.
const int _defaultSearchCount = 8;
const int _maxSearchCount = 10;
const int _defaultAutoCrawlCount = 4;
const int _maxAutoCrawlCount = 6;
const int _defaultAutoCrawlMaxChars = 3500;
const int _maxAutoCrawlMaxChars = 8000;
const int _maxExcerptCharsPerPage = 2200;

Map<String, String> _buildJsonHeaders(Map<String, String> serverHeaders) {
  return <String, String>{'Content-Type': 'application/json', ...serverHeaders};
}

int _coerceInt(
  dynamic value, {
  required int fallback,
  required int min,
  required int max,
}) {
  int parsed;
  if (value is int) {
    parsed = value;
  } else if (value is num) {
    parsed = value.toInt();
  } else {
    parsed = int.tryParse(value?.toString() ?? '') ?? fallback;
  }
  if (parsed < min) return min;
  if (parsed > max) return max;
  return parsed;
}

bool _coerceBool(dynamic value, {required bool fallback}) {
  if (value == null) return fallback;
  if (value is bool) return value;

  final normalized = value.toString().trim().toLowerCase();
  if (normalized == 'true' ||
      normalized == '1' ||
      normalized == 'yes' ||
      normalized == 'y' ||
      normalized == 'on') {
    return true;
  }
  if (normalized == 'false' ||
      normalized == '0' ||
      normalized == 'no' ||
      normalized == 'n' ||
      normalized == 'off') {
    return false;
  }

  return fallback;
}

String _truncate(String input, int maxChars) {
  if (input.length <= maxChars) return input;
  return '${input.substring(0, maxChars)}...';
}

class _CrawlContext {
  const _CrawlContext({
    required this.url,
    required this.content,
    required this.truncated,
    this.error,
    this.offset = 0,
    this.totalChars,
    this.nextOffset,
  });

  final String url;
  final String content;
  final bool truncated;
  final String? error;

  /// First character of [content] in the whole page.
  final int offset;

  /// Length of the whole page, when the source knows it.
  final int? totalChars;

  /// Where the next part starts, while text is left.
  final int? nextOffset;
}

Future<_CrawlContext> _crawlForContext({
  required String? baseUrl,
  required Map<String, String> serverHeaders,
  required String url,
  required int maxChars,
  required PageReader deviceReader,
  Duration timeout = const Duration(seconds: 45),
  int offset = 0,
}) async {
  try {
    // The device reader has no paging: read up to the end of the wanted
    // part and cut the part out.
    final local = await deviceReader(url, offset + maxChars);
    if (local != null) {
      if (local.error != null) {
        return _CrawlContext(
          url: url,
          content: '',
          truncated: false,
          error: local.error,
        );
      }
      final start = offset.clamp(0, local.content.length);
      final part = local.content.substring(start);
      return _CrawlContext(
        url: url,
        content: part,
        truncated: local.truncated,
        offset: start,
        totalChars: local.truncated ? null : local.content.length,
        nextOffset: local.truncated ? start + part.length : null,
      );
    }
    if (baseUrl == null || baseUrl.isEmpty) {
      return _CrawlContext(
        url: url,
        content: '',
        truncated: false,
        error: 'Not connected to server',
      );
    }
    Map<String, dynamic>? data;
    final mux = await tryToolViaMultiplex(
      tool: 'crawl',
      payload: {'url': url, 'max_chars': maxChars, 'offset': offset},
    );
    if (mux.isError) {
      return _CrawlContext(
        url: url,
        content: '',
        truncated: false,
        error: mux.error.toString(),
      );
    }
    if (mux.isOk) {
      data = mux.body;
    } else {
      final response = await http
          .post(
            Uri.parse('$baseUrl/v1/tools/crawl'),
            headers: _buildJsonHeaders(serverHeaders),
            body: jsonEncode({
              'url': url,
              'max_chars': maxChars,
              'offset': offset,
            }),
          )
          .timeout(timeout);

      if (response.statusCode != 200) {
        final errorData = tryDecodeJsonObject(response.body);
        final error = errorData?['error']?.toString();
        return _CrawlContext(
          url: url,
          content: '',
          truncated: false,
          error: error ?? 'HTTP ${response.statusCode}',
        );
      }

      data = tryDecodeJsonObject(response.body);
    }
    if (data == null) {
      return _CrawlContext(
        url: url,
        content: '',
        truncated: false,
        error: 'Invalid crawl response',
      );
    }

    final error = data['error']?.toString();
    if (error != null && error.isNotEmpty) {
      return _CrawlContext(
        url: url,
        content: '',
        truncated: false,
        error: error,
      );
    }

    final content = data['content']?.toString() ?? '';
    final truncatedRaw = data['truncated'];
    final truncated = truncatedRaw is bool
        ? truncatedRaw
        : truncatedRaw?.toString().toLowerCase() == 'true';

    final nextOffset = (data['next_offset'] as num?)?.toInt();
    return _CrawlContext(
      url: url,
      content: content,
      truncated: truncated,
      error: null,
      offset: (data['offset'] as num?)?.toInt() ?? offset,
      totalChars: (data['total_chars'] as num?)?.toInt(),
      // An older server has no paging: it always sends the first part.
      nextOffset: data.containsKey('offset') ? nextOffset : null,
    );
  } on TimeoutException {
    return _CrawlContext(
      url: url,
      content: '',
      truncated: false,
      error: 'Timed out',
    );
  } catch (e) {
    return _CrawlContext(
      url: url,
      content: '',
      truncated: false,
      error: e.toString(),
    );
  }
}

/// Web search: free providers on the device first (Exa, Parallel), then the
/// server-side Brave Search proxy (API key stays on the server).
///
/// Set `type: "images"` to get real photo URLs instead of web pages —
/// pass one of the returned image_url values to `fetch_image` to display
/// the photo inline. Never fall back to generate_image* for real subjects.
/// The first lines of a search result: [heading], then the untrusted-content
/// notice, then a blank line. Titles, descriptions and snippets below it come
/// from external sites and can carry text written to steer the model.
/// The heading stays on the first line, so the source chips still parse.
String searchResultsHeader(String heading) =>
    '$heading\n$kUntrustedWebContentNotice\n\n';

Future<String> executeWebSearch({
  required String? serverHttpUrl,
  required Map<String, String> serverHeaders,
  required Map<String, dynamic> args,
  PageReader deviceReader = readDevicePage,
  KeylessSearch keylessSearch = searchKeylessWeb,
}) async {
  final query = args['query'] as String? ?? args['q'] as String? ?? '';
  if (query.isEmpty) {
    return 'Error: No search query provided';
  }

  final typeRaw = (args['type'] as String? ?? 'web').toLowerCase().trim();
  final isImageMode =
      typeRaw == 'images' || typeRaw == 'image' || typeRaw == 'photo';
  if (isImageMode) {
    return executeImageSearch(
      serverHttpUrl: serverHttpUrl,
      serverHeaders: serverHeaders,
      args: args,
    );
  }
  final isNewsMode = typeRaw == 'news';
  if (isNewsMode) {
    return executeNewsSearch(
      serverHttpUrl: serverHttpUrl,
      serverHeaders: serverHeaders,
      args: args,
    );
  }

  final searchCount = _coerceInt(
    args['count'],
    fallback: _defaultSearchCount,
    min: 1,
    max: _maxSearchCount,
  );
  final includeContent = _coerceBool(args['include_content'], fallback: true);
  final crawlCount = _coerceInt(
    args['crawl_count'],
    fallback: _defaultAutoCrawlCount,
    min: 0,
    max: _maxAutoCrawlCount,
  );
  final crawlMaxChars = _coerceInt(
    args['crawl_max_chars'],
    fallback: _defaultAutoCrawlMaxChars,
    min: 500,
    max: _maxAutoCrawlMaxChars,
  );

  final baseUrl = serverHttpUrl;
  if (baseUrl == null || baseUrl.isEmpty) {
    return 'Error: Not connected to server';
  }

  final body = <String, dynamic>{
    'query': query,
    'count': searchCount,
    // Brave returns up to 5 extra text snippets per hit; cheap wins.
    'extra_snippets': _coerceBool(args['extra_snippets'], fallback: true),
  };
  final freshnessRaw = (args['freshness'] as String? ?? '')
      .trim()
      .toLowerCase();
  if (freshnessRaw.isNotEmpty) body['freshness'] = freshnessRaw;
  final country = (args['country'] as String? ?? '').trim();
  if (country.length == 2) body['country'] = country.toUpperCase();
  final searchLang = (args['search_lang'] as String? ?? '')
      .trim()
      .toLowerCase();
  if (searchLang.isNotEmpty) body['search_lang'] = searchLang;
  final uiLang = (args['ui_lang'] as String? ?? '').trim();
  if (uiLang.isNotEmpty) body['ui_lang'] = uiLang;
  final safesearchRaw = (args['safesearch'] as String? ?? '')
      .trim()
      .toLowerCase();
  if ({'off', 'moderate', 'strict'}.contains(safesearchRaw)) {
    body['safesearch'] = safesearchRaw;
  }
  final units = (args['units'] as String? ?? '').trim().toLowerCase();
  if ({'metric', 'imperial'}.contains(units)) body['units'] = units;
  if (args.containsKey('spellcheck')) {
    body['spellcheck'] = _coerceBool(args['spellcheck'], fallback: true);
  }
  final gogglesId = (args['goggles_id'] as String? ?? '').trim();
  if (gogglesId.isNotEmpty) body['goggles_id'] = gogglesId;

  // Brave-only filters keep the search on Brave; a plain search tries the
  // free providers on the device first (keyless_web_search.dart). A local
  // server (the API emulator, a dev api_server) means offline tests: Brave.
  final braveOnly =
      const <String>{
        'freshness',
        'country',
        'search_lang',
        'ui_lang',
        'safesearch',
        'goggles_id',
      }.any(body.containsKey) ||
      _isLoopbackServer(baseUrl);

  try {
    var data = braveOnly
        ? null
        : await _keylessResults(keylessSearch, query, searchCount);
    if (data == null) {
      final mux = await tryToolViaMultiplex(
        tool: 'brave_search',
        payload: body,
      );
      if (mux.isError) {
        return 'Web search error: ${mux.error}';
      }
      if (mux.isOk) {
        data = mux.body;
      } else {
        final response = await http
            .post(
              Uri.parse('$baseUrl/v1/tools/brave/search'),
              headers: _buildJsonHeaders(serverHeaders),
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 30));

        if (response.statusCode != 200) {
          final errorData = tryDecodeJsonObject(response.body);
          final error = errorData?['error']?.toString();
          return 'Web search error: ${error ?? 'HTTP ${response.statusCode}'}';
        }

        data = tryDecodeJsonObject(response.body);
      }
    }
    if (data == null) {
      return 'Web search error: Invalid server response';
    }

    final results = data['results'] as List? ?? [];

    if (results.isEmpty) {
      return 'No results found for: $query';
    }

    final buffer = StringBuffer(
      searchResultsHeader('Search results for "$query":'),
    );
    final topUrlToTitle = <String, String>{};
    for (int i = 0; i < results.length && i < searchCount; i++) {
      final r = results[i];
      if (r is! Map) continue;
      final result = Map<String, dynamic>.from(r);
      final title = result['title']?.toString() ?? '(untitled)';
      final url = result['url']?.toString() ?? '';
      final description = result['description']?.toString() ?? '';

      buffer.writeln('${i + 1}. $title');
      if (url.isNotEmpty) {
        buffer.writeln('   $url');
        if (url.startsWith('http://') || url.startsWith('https://')) {
          topUrlToTitle[url] = title;
        }
      }
      if (description.isNotEmpty) {
        buffer.writeln('   $description');
      }
      final age = result['age']?.toString() ?? '';
      if (age.isNotEmpty) {
        buffer.writeln('   age: $age');
      }
      final extraSnippets = result['extra_snippets'];
      if (extraSnippets is List && extraSnippets.isNotEmpty) {
        for (final snippet in extraSnippets.take(5)) {
          final snippetStr = snippet.toString().trim();
          if (snippetStr.isNotEmpty) {
            buffer.writeln('   • $snippetStr');
          }
        }
      }
      buffer.writeln();
    }

    if (includeContent && crawlCount > 0 && topUrlToTitle.isNotEmpty) {
      final urlsToCrawl = topUrlToTitle.keys.take(crawlCount).toList();
      if (urlsToCrawl.isNotEmpty) {
        final crawled = await Future.wait(
          urlsToCrawl.map(
            (url) => _crawlForContext(
              baseUrl: baseUrl,
              serverHeaders: serverHeaders,
              url: url,
              maxChars: crawlMaxChars,
              deviceReader: deviceReader,
            ),
          ),
        );

        buffer.writeln('Auto-fetched page context:');
        buffer.writeln(kUntrustedWebContentNotice);
        buffer.writeln();

        for (int i = 0; i < crawled.length; i++) {
          final page = crawled[i];
          final title = topUrlToTitle[page.url] ?? '(untitled)';

          buffer.writeln('${i + 1}) $title');
          buffer.writeln('   ${page.url}');

          if (page.error != null && page.error!.isNotEmpty) {
            buffer.writeln('   Fetch error: ${page.error}');
            buffer.writeln();
            continue;
          }

          final excerpt = _truncate(
            page.content.trim(),
            _maxExcerptCharsPerPage,
          );
          if (excerpt.isEmpty) {
            buffer.writeln('   No readable content extracted.');
            buffer.writeln();
            continue;
          }

          buffer.writeln('   Extracted context:');
          buffer.writeln(excerpt);
          if (page.truncated || excerpt.length < page.content.trim().length) {
            buffer.writeln('\n   [Context truncated]');
          }
          buffer.writeln();
        }
      }
    }

    return buffer.toString();
  } on TimeoutException {
    return 'Web search timed out. Please try again.';
  } catch (e) {
    return 'Web search failed: $e';
  }
}

bool _isLoopbackServer(String baseUrl) {
  final host = Uri.tryParse(baseUrl)?.host ?? '';
  return host == 'localhost' ||
      host == '::1' ||
      host == '[::1]' ||
      host.startsWith('127.');
}

/// Results of a free search in the Brave proxy's shape, or null when no
/// free provider answered (the caller then asks Brave).
Future<Map<String, dynamic>?> _keylessResults(
  KeylessSearch search,
  String query,
  int count,
) async {
  final free = await search(query, count);
  if (free == null || free.hits.isEmpty) return null;
  return <String, dynamic>{
    'provider': free.provider,
    'results': [for (final hit in free.hits) hit.toBraveResult()],
  };
}

/// Image search via server-side Brave Image Search proxy.
///
/// Returns real image URLs the model can then pass to `fetch_image` to
/// display the actual photo inline — this is the correct path when the
/// user wants pictures of real people, places, products or events.
/// Do NOT use `generate_image*` for that case; generated images are
/// AI interpretations, not real photos.
Future<String> executeImageSearch({
  required String? serverHttpUrl,
  required Map<String, String> serverHeaders,
  required Map<String, dynamic> args,
}) async {
  final query = args['query'] as String? ?? args['q'] as String? ?? '';
  if (query.isEmpty) {
    return 'Error: No image search query provided';
  }

  final searchCount = _coerceInt(
    args['count'],
    fallback: _defaultSearchCount,
    min: 1,
    max: _maxSearchCount,
  );
  final safesearchRaw = (args['safesearch'] as String? ?? 'strict')
      .toLowerCase();
  final safesearch = safesearchRaw == 'off' ? 'off' : 'strict';

  final baseUrl = serverHttpUrl;
  if (baseUrl == null || baseUrl.isEmpty) {
    return 'Error: Not connected to server';
  }

  try {
    final body = <String, dynamic>{
      'query': query,
      'count': searchCount,
      'safesearch': safesearch,
    };

    Map<String, dynamic>? data;
    final mux = await tryToolViaMultiplex(tool: 'brave_images', payload: body);
    if (mux.isError) {
      return 'Image search error: ${mux.error}';
    }
    if (mux.isOk) {
      data = mux.body;
    } else {
      final response = await http
          .post(
            Uri.parse('$baseUrl/v1/tools/brave/images'),
            headers: _buildJsonHeaders(serverHeaders),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode != 200) {
        final errorData = tryDecodeJsonObject(response.body);
        final error = errorData?['error']?.toString();
        return 'Image search error: ${error ?? 'HTTP ${response.statusCode}'}';
      }

      data = tryDecodeJsonObject(response.body);
    }
    if (data == null) {
      return 'Image search error: Invalid server response';
    }

    final results = data['results'] as List? ?? [];
    if (results.isEmpty) {
      return 'No image results found for: $query';
    }

    final buffer = StringBuffer(
      searchResultsHeader('Image search results for "$query":'),
    );
    for (int i = 0; i < results.length && i < searchCount; i++) {
      final r = results[i];
      if (r is! Map) continue;
      final result = Map<String, dynamic>.from(r);
      final title = result['title']?.toString() ?? '(untitled)';
      final imageUrl = result['image_url']?.toString() ?? '';
      final thumbnailUrl = result['thumbnail_url']?.toString() ?? '';
      final sourceUrl = result['source_url']?.toString() ?? '';
      final source = result['source']?.toString() ?? '';
      final width = result['width'];
      final height = result['height'];

      buffer.writeln('${i + 1}. $title');
      if (imageUrl.isNotEmpty) {
        buffer.writeln('   image_url: $imageUrl');
      }
      if (thumbnailUrl.isNotEmpty && thumbnailUrl != imageUrl) {
        buffer.writeln('   thumbnail_url: $thumbnailUrl');
      }
      if (sourceUrl.isNotEmpty) {
        buffer.writeln('   source_page: $sourceUrl');
      }
      if (source.isNotEmpty) {
        buffer.writeln('   source: $source');
      }
      if (width != null && height != null) {
        buffer.writeln('   size: ${width}x$height');
      }
      buffer.writeln();
    }

    buffer.writeln(
      'To display a picture to the user, pass one of the image_url values '
      'above to fetch_image. Do NOT call generate_image* for real photos — '
      'use fetch_image on an image_url from this list instead.',
    );

    return buffer.toString();
  } on TimeoutException {
    return 'Image search timed out. Please try again.';
  } catch (e) {
    return 'Image search failed: $e';
  }
}

/// News search via server-side Brave News Search proxy.
///
/// Returns recent articles with publisher, age and thumbnail so the model
/// can answer time-sensitive "latest / just released / breaking" queries
/// without crawling. Use the `freshness` hint when the user scopes a
/// timeframe (pd=24h, pw=week, pm=month, py=year).
Future<String> executeNewsSearch({
  required String? serverHttpUrl,
  required Map<String, String> serverHeaders,
  required Map<String, dynamic> args,
}) async {
  final query = args['query'] as String? ?? args['q'] as String? ?? '';
  if (query.isEmpty) {
    return 'Error: No news search query provided';
  }

  final searchCount = _coerceInt(
    args['count'],
    fallback: _defaultSearchCount,
    min: 1,
    max: _maxSearchCount,
  );

  final freshnessRaw = (args['freshness'] as String? ?? '')
      .trim()
      .toLowerCase();
  const freshnessPresets = {'pd', 'pw', 'pm', 'py'};
  String? freshness;
  if (freshnessPresets.contains(freshnessRaw)) {
    freshness = freshnessRaw;
  } else if (RegExp(r'^\d{4}-\d{2}-\d{2}to\d{4}-\d{2}-\d{2}$')
      .hasMatch(freshnessRaw)) {
    freshness = freshnessRaw;
  }

  String? country = (args['country'] as String? ?? '').trim();
  if (country.isEmpty || country.length != 2) country = null;
  country = country?.toUpperCase();

  String? searchLang = (args['search_lang'] as String? ?? '').trim();
  if (searchLang.isEmpty) searchLang = null;
  searchLang = searchLang?.toLowerCase();

  final baseUrl = serverHttpUrl;
  if (baseUrl == null || baseUrl.isEmpty) {
    return 'Error: Not connected to server';
  }

  try {
    final body = <String, dynamic>{'query': query, 'count': searchCount};
    if (freshness != null) body['freshness'] = freshness;
    if (country != null) body['country'] = country;
    if (searchLang != null) body['search_lang'] = searchLang;

    Map<String, dynamic>? data;
    final mux = await tryToolViaMultiplex(tool: 'brave_news', payload: body);
    if (mux.isError) {
      return 'News search error: ${mux.error}';
    }
    if (mux.isOk) {
      data = mux.body;
    } else {
      final response = await http
          .post(
            Uri.parse('$baseUrl/v1/tools/brave/news'),
            headers: _buildJsonHeaders(serverHeaders),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode != 200) {
        final errorData = tryDecodeJsonObject(response.body);
        final error = errorData?['error']?.toString();
        return 'News search error: ${error ?? 'HTTP ${response.statusCode}'}';
      }

      data = tryDecodeJsonObject(response.body);
    }
    if (data == null) {
      return 'News search error: Invalid server response';
    }

    final results = data['results'] as List? ?? [];
    if (results.isEmpty) {
      return 'No news results found for: $query';
    }

    final buffer = StringBuffer(
      searchResultsHeader('News results for "$query":'),
    );
    for (int i = 0; i < results.length && i < searchCount; i++) {
      final r = results[i];
      if (r is! Map) continue;
      final result = Map<String, dynamic>.from(r);
      final title = result['title']?.toString() ?? '(untitled)';
      final url = result['url']?.toString() ?? '';
      final description = result['description']?.toString() ?? '';
      final age = result['age']?.toString() ?? '';
      final pageAge = result['page_age']?.toString() ?? '';
      final publisher = result['publisher']?.toString() ?? '';
      final thumbnailUrl = result['thumbnail_url']?.toString() ?? '';
      final breaking = result['breaking'] == true;

      buffer.writeln('${i + 1}. $title${breaking ? '  [BREAKING]' : ''}');
      if (publisher.isNotEmpty || age.isNotEmpty || pageAge.isNotEmpty) {
        final metaBits = <String>[
          if (publisher.isNotEmpty) publisher,
          if (age.isNotEmpty) age,
          if (pageAge.isNotEmpty && pageAge != age) pageAge,
        ];
        buffer.writeln('   ${metaBits.join(' · ')}');
      }
      if (url.isNotEmpty) {
        buffer.writeln('   $url');
      }
      if (description.isNotEmpty) {
        buffer.writeln('   $description');
      }
      if (thumbnailUrl.isNotEmpty) {
        buffer.writeln('   thumbnail_url: $thumbnailUrl');
      }
      buffer.writeln();
    }

    buffer.writeln(
      'Call web_crawl on a url above if you need the full article text.',
    );

    return buffer.toString();
  } on TimeoutException {
    return 'News search timed out. Please try again.';
  } catch (e) {
    return 'News search failed: $e';
  }
}

/// Read one page with the same device preference as search excerpts.
Future<String> executeWebCrawl({
  required String? serverHttpUrl,
  required Map<String, String> serverHeaders,
  required Map<String, dynamic> args,
  PageReader deviceReader = readDevicePage,
}) async {
  final url = args['url'];
  if (url is! String || url.isEmpty) return 'Error: No URL provided';
  final rawOffset = args['offset'];
  final offset = switch (rawOffset) {
    final num n => n.toInt(),
    final String s => int.tryParse(s.trim()) ?? 0,
    _ => 0,
  };
  final page = await _crawlForContext(
    baseUrl: serverHttpUrl,
    serverHeaders: serverHeaders,
    url: url,
    maxChars: webCrawlPartChars(url),
    deviceReader: deviceReader,
    timeout: const Duration(seconds: 60),
    offset: offset < 0 ? 0 : offset,
  );
  if (page.error case final error?) return 'Crawl error: $error';
  if (page.content.isEmpty) {
    return page.offset > 0
        ? 'No more content at $url after character ${page.offset}.'
        : 'No content found at: $url';
  }
  return formatWebCrawlResult(
    url: url,
    content: page.content,
    truncated: page.truncated,
    offset: page.offset,
    totalChars: page.totalChars,
    nextOffset: page.nextOffset,
  );
}

/// Characters of a page one `web_crawl` call returns for [url]. A longer
/// page is read in parts with `offset`.
///
/// Every tool result is cut to head + tail before the model sees it
/// ([capToolResultForModel], same numbers in the api_server). A part that
/// was bigger lost its middle: of the old 8000 characters the model saw the
/// first 4096 and the last 1024. A part therefore fills the cap exactly,
/// minus the header and the paging note around it.
int webCrawlPartChars(String url) {
  final cap =
      kToolResultHeadCodePoints +
      kToolResultPrunedMarker.runes.length +
      kToolResultTailCodePoints;
  final frame = formatWebCrawlResult(
    url: url,
    content: '',
    truncated: true,
    offset: 9999999,
    totalChars: 9999999,
    nextOffset: 9999999,
  ).runes.length;
  // Margin for characters outside the Basic Multilingual Plane, which the
  // device reader counts twice.
  return (cap - frame - 64).clamp(1000, cap);
}

/// The text `web_crawl` hands the model. The first line stays
/// `Content from <url>` (the source chips parse it); the fetched page is
/// marked as untrusted data before it starts. A part of a longer page ends
/// with the offset of the next part, so the model can read on.
String formatWebCrawlResult({
  required String url,
  required String content,
  required bool truncated,
  int offset = 0,
  int? totalChars,
  int? nextOffset,
}) {
  final end = offset + content.length;
  final of = totalChars == null ? '' : ' of $totalChars';
  final String note;
  if (truncated && nextOffset != null) {
    note =
        '\n\n[Part: characters $offset-$end$of. More text follows. To read '
        'it, call web_crawl again with the same url and offset: $nextOffset.]';
  } else if (truncated) {
    note = '\n\n[Content truncated]';
  } else if (offset > 0) {
    note = '\n\n[Part: characters $offset-$end$of. End of page.]';
  } else {
    note = '';
  }
  return 'Content from $url\n$kUntrustedWebContentNotice\n\n'
      '$content$note';
}
