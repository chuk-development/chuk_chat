part of '../markdown/markdown_message.dart';

/// A card image loaded through the public-only HTTP client, bytes kept in a
/// small LRU cache so scrolling a long answer back does not re-download.
///
/// `Image.network` would resolve and connect on its own, so a model-supplied
/// host name could end up knocked at a private address. Here the connection
/// itself is held to the checked address (DNS rebinding included), the
/// response must declare or start with an image, and oversized bodies are
/// dropped. On web no such client exists; there the browser's own rules
/// apply, as with every other remote image in the app.
class _CardImage extends StatefulWidget {
  const _CardImage({
    required this.urls,
    required this.pageUrl,
    required this.fit,
    required this.fillColor,
    required this.iconColor,
    this.displayWidth,
    this.displayHeight,
  });

  /// The frame the picture is drawn in (logical px); the picture is
  /// decoded for it at the screen's density, not at full size (CHAT-246).
  final double? displayWidth;
  final double? displayHeight;

  /// Image URLs to try in order, already checked by [_isPublicImageUrl].
  final List<String> urls;

  /// The page of the item. When every URL fails, its `og:image` is tried and
  /// its site logo is the last resort. Empty when the card has no link.
  final String pageUrl;
  final BoxFit fit;
  final Color fillColor;
  final Color iconColor;

  @override
  State<_CardImage> createState() => _CardImageState();
}

class _CardImageState extends State<_CardImage> {
  static final LruByteCache _cache = LruByteCache(
    maxSizeBytes: 20 * 1024 * 1024,
  );

  static const int _maxBytes = 8 * 1024 * 1024;

  /// A product page is read only far enough to reach its meta tags.
  static const int _maxPageBytes = 256 * 1024;

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64)',
  };

  Uint8List? _bytes;
  bool _failed = false;

  String get _key => '${widget.urls.join('|')}#${widget.pageUrl}';

  /// Waits for the URLs to stop changing: a streaming block rewrites them
  /// token by token, and each half URL would be a real request.
  Timer? _settle;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant _CardImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final String old = '${oldWidget.urls.join('|')}#${oldWidget.pageUrl}';
    if (_key != old) {
      _bytes = null;
      _failed = false;
      _schedule();
    }
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  void _schedule() {
    _settle?.cancel();
    final Uint8List? cached = _cache.get(_key);
    if (cached != null) {
      _bytes = cached;
      return;
    }
    _settle = Timer(const Duration(milliseconds: 400), _load);
  }

  Future<void> _load() async {
    final String key = _key;
    // A result that arrives after the urls changed must not land: a late
    // response from the old host must not paint into the new card.
    bool current() => mounted && _key == key;

    if (kIsWeb) {
      // No public-only client on the web build; the browser resolves and
      // fetches under its own rules, like every other remote image there.
      if (widget.urls.isEmpty && current()) setState(() => _failed = true);
      return;
    }
    final http.Client? client = publicOnlyHttpClient(isNonPublicIp);
    if (client == null) {
      if (current()) setState(() => _failed = true);
      return;
    }
    try {
      for (final String url in widget.urls) {
        final Uint8List? body = await _fetchImage(client, url);
        if (body != null) {
          _cache.put(key, body);
          if (current()) setState(() => _bytes = body);
          return;
        }
        if (!current()) return;
      }
      final String fromPage = await _imageOfPage(client);
      final Uint8List? body = fromPage.isEmpty || !_isPublicImageUrl(fromPage)
          ? null
          : await _fetchImage(client, fromPage);
      if (body != null) _cache.put(key, body);
      if (!current()) return;
      setState(() {
        _bytes = body;
        _failed = body == null;
      });
    } finally {
      client.close();
    }
  }

  /// The body of [url] when it is an image of a sane size, else null.
  Future<Uint8List?> _fetchImage(http.Client client, String url) async {
    final (Uint8List, String?)? body = await _fetch(client, url, _maxBytes);
    if (body == null) return null;
    return _looksLikeImage(body.$1, body.$2) ? body.$1 : null;
  }

  Future<String> _imageOfPage(http.Client client) async {
    final Uri? page = Uri.tryParse(widget.pageUrl);
    if (page == null || widget.pageUrl.isEmpty) return '';
    final (Uint8List, String?)? body = await _fetch(
      client,
      widget.pageUrl,
      _maxPageBytes,
      truncate: true,
    );
    if (body == null) return '';
    return extractPageImage(utf8.decode(body.$1, allowMalformed: true), page);
  }

  /// Reads [url] with [cap] enforced WHILE streaming: an endless body never
  /// fills memory. Past the cap the read fails, or stops with what it has
  /// when [truncate] is set. Null on any failure.
  Future<(Uint8List, String?)?> _fetch(
    http.Client client,
    String url,
    int cap, {
    bool truncate = false,
  }) async {
    try {
      final http.Request request = http.Request('GET', Uri.parse(url))
        ..headers.addAll(_headers);
      final http.StreamedResponse response = await client
          .send(request)
          .timeout(const Duration(seconds: 15));
      final int? declared = response.contentLength;
      if (response.statusCode != 200 ||
          (!truncate && declared != null && declared > cap)) {
        return null;
      }
      final BytesBuilder buffer = BytesBuilder(copy: false);
      await for (final List<int> chunk in response.stream.timeout(
        const Duration(seconds: 15),
      )) {
        buffer.add(chunk);
        if (buffer.length > cap) {
          if (truncate) break;
          return null;
        }
      }
      return (buffer.takeBytes(), response.headers['content-type']);
    } catch (_) {
      return null;
    }
  }

  /// Image bodies only: the declared type wins; else the magic bytes of the
  /// four formats a card thumbnail realistically has.
  bool _looksLikeImage(Uint8List bytes, String? contentType) {
    if (contentType != null &&
        contentType.toLowerCase().trim().startsWith('image/')) {
      return true;
    }
    if (bytes.lengthInBytes >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff) {
      return true; // JPEG
    }
    if (bytes.lengthInBytes >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47) {
      return true; // PNG
    }
    if (bytes.lengthInBytes >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return true; // GIF
    }
    if (bytes.lengthInBytes >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true; // WEBP (RIFF....WEBP)
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes case final bytes?) {
      return Image(
        image: DisplaySizeImage.forBox(
          MemoryImage(bytes),
          logicalWidth: widget.displayWidth,
          logicalHeight: widget.displayHeight,
          devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
          cover: widget.fit == BoxFit.cover,
        ),
        fit: widget.fit,
      );
    }
    if (kIsWeb && !_failed && widget.urls.isNotEmpty) {
      return Image.network(
        widget.urls.first,
        fit: widget.fit,
        errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
            _placeholder(),
      );
    }
    return _placeholder();
  }

  /// While loading the plain tile; after a failure the site's logo, so a
  /// shop that blocks every image still reads as that shop.
  Widget _placeholder() {
    final String host = _failed ? statusDomain(widget.pageUrl) : '';
    return Container(
      alignment: Alignment.center,
      color: widget.fillColor,
      child: SelectionContainer.disabled(
        child: host.isEmpty
            ? HugeIcon(HugeIcons.image01, size: 28, color: widget.iconColor)
            : FaviconImage(
                host: host,
                size: 48,
                borderRadius: 12,
                fallbackColor: widget.iconColor,
              ),
      ),
    );
  }
}
