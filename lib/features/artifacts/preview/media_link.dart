/// A hint from the URL only. The viewer still checks the downloaded bytes.
enum MediaLink {
  image,
  pdf;

  static MediaLink? fromUrl(Uri url) {
    if (!url.isScheme('http') && !url.isScheme('https')) return null;
    final path = url.path.toLowerCase();
    final dot = path.lastIndexOf('.');
    if (dot < 0) return null;
    return switch (path.substring(dot + 1)) {
      'pdf' => pdf,
      'png' ||
      'jpg' ||
      'jpeg' ||
      'gif' ||
      'webp' ||
      'bmp' ||
      'avif' ||
      'ico' ||
      'apng' ||
      'jfif' => image,
      _ => null,
    };
  }
}
