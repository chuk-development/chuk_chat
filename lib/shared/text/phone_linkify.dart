// lib/shared/text/phone_linkify.dart
//
// Turns bare phone numbers in AI markdown into `tel:` links so a tap opens
// the dialer instead of the number sitting there as dead text.
//
// The model writes numbers as prose ("**+41 61 317 40 00**"), not as markdown
// links, so the renderer has to find them. The scan skips every region where a
// digit run is not a phone number: fenced code, inline code, existing links,
// autolinks and bare URLs.
//
// Only international numbers (leading `+`) are linked. A national form like
// "061 317 40 00" is indistinguishable from an order number or a grouped
// amount ("12 000 000 000"), and a wrong dialer link is worse than plain text.

/// One pass over the text. Each alternative is a region copied through
/// untouched, except the last one — the phone number itself.
///
/// Order matters: the skip regions come first, so a number inside a code
/// span or an existing link is consumed by that alternative and never
/// reaches the phone branch.
final RegExp _scanPattern = RegExp(
  // Fenced code blocks.
  r'```[\s\S]*?```'
  r'|~~~[\s\S]*?~~~'
  // Inline code span.
  r'|`[^`\n]*`'
  // Markdown link or image — including one that is already `tel:`.
  r'|!?\[[^\]\n]*\]\([^)\n]*\)'
  // Whole visual-output block (<map>…</map>, <chart>…</chart>, …). The JSON
  // between the tags holds phone values that must NOT become link syntax, or
  // the block stops parsing. Skip the tag AND its body in one go.
  r'|<(map|chart|image|weather|news|email|diff)\b[^>]*>[\s\S]*?</\1>'
  // Autolink or raw tag.
  r'|<[^>\s]+>'
  // Bare URL.
  r'|(?:https?://|www\.)\S+'
  // Phone number: `+`, country code, then digits and the usual separators,
  // ending on a digit. A right boundary keeps `+1234567beta` from linking its
  // numeric head as a number.
  r'|(?<phone>(?<![\w+./-])\+\d[\d ()./-]{4,20}\d)(?![\w])',
  multiLine: true,
);

/// Digit count of a dialable international number, per E.164.
const int _minDigits = 7;
const int _maxDigits = 15;

/// Rewrites every bare phone number in [markdown] as `[display](tel:+…)`.
///
/// The display text stays exactly as written, so grouping like
/// `+41 61 317 40 00` survives; only the `tel:` target is normalised to
/// digits with a leading `+`.
String linkifyPhoneNumbers(String markdown) {
  // Cheap bail-out: no international prefix, nothing to link.
  if (!markdown.contains('+')) return markdown;

  final buffer = StringBuffer();
  var lastEnd = 0;

  for (final match in _scanPattern.allMatches(markdown)) {
    buffer.write(markdown.substring(lastEnd, match.start));
    lastEnd = match.end;

    final phone = match.namedGroup('phone');
    if (phone == null) {
      // A skip region — copy it through unchanged.
      buffer.write(match[0]);
      continue;
    }

    final uri = telUriForDisplay(phone);
    if (uri == null) {
      buffer.write(phone);
      continue;
    }
    buffer
      ..write('[')
      ..write(phone)
      ..write('](')
      ..write(uri)
      ..write(')');
  }

  buffer.write(markdown.substring(lastEnd));
  return buffer.toString();
}

/// Normalises a written number to a `tel:` URI, or returns `null` when the
/// digit run is not a plausible phone number (too short or too long).
String? telUriForDisplay(String display) {
  final digits = display.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length < _minDigits || digits.length > _maxDigits) return null;
  return 'tel:+$digits';
}

/// Openers of the skip regions that can run over a line end.
final RegExp _spanningOpener = RegExp(
  r'```|~~~|<(?:map|chart|image|weather|news|email|diff)\b',
);

/// Whether the scan of [linkifyPhoneNumbers] over [markdown] ends with no
/// region still open: every fence (```` ``` ````, `~~~`) and visual block
/// tag the scan reaches is closed inside [markdown].
///
/// The incremental Markdown render (CHAT-228) renders a growing answer in
/// chunks. Text that ends in a line break and passes this check links the
/// same numbers alone as at the start of a longer text: only these regions
/// can reach over a line end, and none is waiting for its end. Pure check,
/// no rewrite; it reads the same scan as [linkifyPhoneNumbers].
bool phoneLinkScanIsSettled(String markdown) {
  int cursor = 0;
  bool openerAt(int from, int to) {
    // An opener the scan tried (not inside an earlier match) in [from, to].
    for (final Match o in _spanningOpener.allMatches(markdown, from)) {
      if (o.start > to) return false;
      return true;
    }
    return false;
  }

  for (final RegExpMatch m in _scanPattern.allMatches(markdown)) {
    // Positions the scan passed without a match: an opener there found no
    // closer.
    if (m.start > cursor && openerAt(cursor, m.start - 1)) return false;
    final String hit = m[0] ?? '';
    final bool spanning =
        hit.length >= 6 && (hit.startsWith('```') || hit.startsWith('~~~'));
    if (!spanning && m.group(1) == null) {
      // A match that is not a closed region, starting on an opener: the
      // region's own pattern failed there, for want of its end.
      final Match? o = _spanningOpener.matchAsPrefix(markdown, m.start);
      if (o != null) return false;
    }
    cursor = m.end;
  }
  return !(cursor < markdown.length && openerAt(cursor, markdown.length - 1));
}
