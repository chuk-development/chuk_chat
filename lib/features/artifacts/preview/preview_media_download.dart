import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import 'package:chuk_chat/features/artifacts/preview/preview_actions.dart';
import 'package:chuk_chat/core/network/host_lookup.dart';
import 'package:chuk_chat/core/network/non_public_ip.dart';
import 'package:chuk_chat/core/files/public_download.dart';

/// One approved download, owned by a tab. No app credentials or persistent
/// cache. Closing the tab also stops the connection.
class PreviewMediaDownload {
  PreviewMediaDownload({http.Client? client, this.lookup = lookupHostAddresses})
    : _client = client ?? publicOnlyHttpClient(isNonPublicIp);

  final Future<List<String>> Function(String host) lookup;
  final http.Client? _client;

  Future<Uint8List> fetch(Uri url, {required bool pdf}) async {
    final client = _client;
    if (client == null || previewAddress(url.toString()) == null) {
      throw const DownloadFailure('unsupported web address');
    }
    // downloadPublicUrl checks DNS on every hop and bounds the stream even
    // without Content-Length. publicOnlyHttpClient also pins the connection.
    final response = await downloadPublicUrl(
      _MediaClient(client, pdf),
      url,
      lookup: lookup,
      maxBytes: (pdf ? 25 : 15) * 1024 * 1024,
      deadline: DateTime.now().add(const Duration(seconds: 45)),
    );
    final bytes = response.bytes;
    // URLs, file extensions and HTTP headers are all untrusted. In
    // particular, a server might return a login page with status 200.
    if (pdf) {
      if (bytes.length < 8 || String.fromCharCodes(bytes.take(5)) != '%PDF-') {
        throw const DownloadFailure('not a PDF');
      }
    } else {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final image = await ui.ImageDescriptor.encoded(buffer);
        try {
          if (image.width * image.height > 64000000) {
            throw const DownloadFailure('image too large');
          }
        } finally {
          image.dispose();
        }
      } finally {
        buffer.dispose();
      }
    }
    return bytes;
  }

  void close() => _client?.close();
}

/// Only accept direct media links. Never follow a downgrade after HTTPS.
class _MediaClient extends http.BaseClient {
  _MediaClient(this._inner, this._pdf);

  final http.Client _inner;
  final bool _pdf;
  bool _secure = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final uri = request.url;
    if (previewAddress(uri.toString()) == null ||
        (_secure && !uri.isScheme('https'))) {
      throw const DownloadFailure('unsupported redirect');
    }
    _secure = uri.isScheme('https');
    request.headers['Accept'] = _pdf ? 'application/pdf' : 'image/*';
    return _inner.send(request);
  }
}
