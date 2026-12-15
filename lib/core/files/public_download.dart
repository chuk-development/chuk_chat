import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:chuk_chat/shared/text/format_bytes.dart';
import 'package:chuk_chat/core/network/non_public_ip.dart';

class DownloadFailure implements Exception {
  const DownloadFailure(this.reason);
  final String reason;
}

class PublicDownload {
  const PublicDownload(
    this.uri,
    this.bytes,
    this.contentType,
    this.disposition,
  );
  final Uri uri;
  final Uint8List bytes;
  final String? contentType;
  final String? disposition;
}

const int _maxRedirects = 5;

/// Longest pause between two parts of a response.
const Duration _idleTimeout = Duration(seconds: 30);

/// GETs [start] and reads at most [maxBytes] of the body before [deadline].
///
/// Redirects are followed by hand, so every hop goes through
/// [_checkPublicHost]: the model picks the URLs, and an injected page could
/// otherwise point the app at the user's router or a local service. The body
/// is read as a stream and dropped the moment it passes [maxBytes], so an
/// endless response cannot fill the phone's memory. A response that is not
/// read is cancelled, not drained.
Future<PublicDownload> downloadPublicUrl(
  http.Client client,
  Uri start, {
  required int maxBytes,
  required Future<List<String>> Function(String host) lookup,
  required DateTime deadline,
  bool webPage = false,
}) async {
  Duration left() {
    final d = deadline.difference(DateTime.now());
    if (d <= Duration.zero) throw const DownloadFailure('timed out');
    return d < _idleTimeout ? d : _idleTimeout;
  }

  var uri = start;
  for (var hop = 0; ; hop++) {
    if (!uri.hasAuthority ||
        !(uri.isScheme('https') || uri.isScheme('http')) ||
        uri.authority.contains('@') ||
        uri.host.contains('%') ||
        (webPage &&
            (uri.hasPort ||
                (start.isScheme('https') && !uri.isScheme('https'))))) {
      throw const DownloadFailure('unsupported web address');
    }
    await _checkPublicHost(uri, lookup, left());
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(
        webPage
            ? const {
                'User-Agent': 'ChukChat/1.0',
                'Accept':
                    'text/html,text/plain,text/markdown,application/xhtml+xml',
              }
            : const {
                'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64)',
                'Accept': '*/*',
              },
      );
    final response = await client.send(request).timeout(left());
    final status = response.statusCode;
    if (status >= 300 && status < 400) {
      await _discard(response);
      final location = response.headers['location'];
      if (location == null || location.isEmpty) {
        throw DownloadFailure('HTTP $status without a target');
      }
      if (hop >= _maxRedirects) {
        throw const DownloadFailure('too many redirects');
      }
      uri = uri.resolve(location);
      if (uri.scheme != 'http' && uri.scheme != 'https') {
        throw const DownloadFailure('redirect to a non-http(s) URL');
      }
      continue;
    }
    if (status != 200) {
      await _discard(response);
      throw DownloadFailure('HTTP $status');
    }
    final declared = response.contentLength;
    if (declared != null && declared > maxBytes) {
      await _discard(response);
      throw DownloadFailure('${formatBytes(declared)}, too large');
    }
    final builder = BytesBuilder(copy: false);
    final iterator = StreamIterator(response.stream);
    try {
      while (await iterator.moveNext().timeout(left())) {
        builder.add(iterator.current);
        if (builder.length > maxBytes) {
          throw const DownloadFailure('too large');
        }
      }
    } on TimeoutException {
      throw const DownloadFailure('timed out');
    } finally {
      await iterator.cancel();
    }
    if (builder.isEmpty) throw const DownloadFailure('empty response');
    return PublicDownload(
      uri,
      builder.takeBytes(),
      response.headers['content-type'],
      response.headers['content-disposition'],
    );
  }
}

/// Drops a response body without reading it.
Future<void> _discard(http.StreamedResponse response) async {
  try {
    await response.stream.listen(null).cancel();
  } catch (_) {}
}

/// Refuses hosts on the user's own machine or network: loopback, private
/// ranges, link-local (cloud metadata), carrier-grade NAT (Tailscale) and
/// names that resolve there. On web there is no DNS access, so only
/// literal addresses and local names are caught.
Future<void> _checkPublicHost(
  Uri uri,
  Future<List<String>> Function(String host) lookup,
  Duration timeout,
) async {
  final host = uri.host.toLowerCase();
  if (host.isEmpty) throw const DownloadFailure('no host');
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    throw const DownloadFailure('local address not allowed');
  }
  final literal = _parseIp(host);
  if (literal != null) {
    if (isNonPublicIp(literal)) {
      throw const DownloadFailure('local address not allowed');
    }
    return;
  }
  final List<String> addresses;
  try {
    addresses = await lookup(host).timeout(timeout);
  } catch (_) {
    throw const DownloadFailure('host not found');
  }
  if (addresses.isEmpty) throw const DownloadFailure('host not found');
  for (final a in addresses) {
    final ip = _parseIp(a);
    if (ip == null || isNonPublicIp(ip)) {
      throw const DownloadFailure('local address not allowed');
    }
  }
}

/// The address bytes of an IPv4 or IPv6 literal, or null for a name.
List<int>? _parseIp(String host) {
  var h = host;
  if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
  final zone = h.indexOf('%');
  if (zone >= 0) h = h.substring(0, zone);
  try {
    return Uri.parseIPv4Address(h);
  } on FormatException {
    // Not IPv4; try IPv6 below.
  }
  if (!h.contains(':')) return null;
  try {
    return Uri.parseIPv6Address(h);
  } on FormatException {
    return null;
  }
}
