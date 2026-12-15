// lib/features/chat/messages/growing_text_scan.dart
//
// Regex scans for a text that grows at its end: a streaming answer is handed
// to the chat bubble whole on every UI flush (about every 33 ms). Scanning
// the whole answer each time costs O(n) per flush and O(n^2) per answer; at
// 30 KB a case-insensitive tag search alone took about 1 ms per flush
// (CHAT-228). These scans remember where the last text was settled and only
// read on from there when the new text starts with the old one. Any other
// text is scanned whole, so a result never differs from a full scan.

/// One remembered scan: the text and where a later scan may start.
class _Seen<T> {
  _Seen(this.text, this.result, this.resumeAt);
  final String text;
  final T result;
  final int resumeAt;
}

/// Finds the remembered scan whose text [text] extends (or equals).
_Seen<T>? _base<T>(List<_Seen<T>> seen, String text) {
  for (final _Seen<T> s in seen) {
    if (identical(s.text, text)) return s;
    final int len = s.text.length;
    if (len > text.length) continue;
    if (len > 0 &&
        (s.text.codeUnitAt(len - 1) != text.codeUnitAt(len - 1) ||
            s.text.codeUnitAt(len >> 1) != text.codeUnitAt(len >> 1))) {
      continue;
    }
    if (text.startsWith(s.text)) return s;
  }
  return null;
}

void _remember<T>(List<_Seen<T>> seen, _Seen<T> entry, _Seen<T>? replaces) {
  if (replaces != null) seen.remove(replaces);
  seen.insert(0, entry);
  if (seen.length > 4) seen.removeLast();
}

/// `pattern.hasMatch(text)` for a [pattern] of the form
/// `<\s*(name|name…)\b`: an opening `<`, whitespace, then a word.
///
/// Every match starts at a `<` and holds no other `<`, so a match in a
/// longer text that the shorter one did not have starts at or after the
/// shorter text's last `<`.
class GrowingTagStartScan {
  GrowingTagStartScan(this.pattern);

  final RegExp pattern;
  final List<_Seen<bool>> _seen = <_Seen<bool>>[];

  bool hasMatch(String text) {
    final _Seen<bool>? base = _base(_seen, text);
    int from = 0;
    if (base != null) {
      // A match that ended before the end of the old text stays a match;
      // one that reached its end may lose its `\b` and is checked again.
      if (base.result && base.resumeAt < 0) {
        if (!identical(base.text, text)) {
          _remember(_seen, _Seen<bool>(text, true, -1), base);
        }
        return true;
      }
      if (base.text.length == text.length) return base.result;
      from = base.resumeAt;
    }
    final Match? m = pattern.allMatches(text, from).firstOrNull;
    final _Seen<bool> entry;
    if (m != null) {
      entry = _Seen<bool>(text, true, m.end < text.length ? -1 : m.start);
    } else {
      final int lastLt = text.lastIndexOf('<');
      entry = _Seen<bool>(text, false, lastLt < 0 ? text.length : lastLt);
    }
    _remember(_seen, entry, base);
    return entry.result;
  }
}

/// `pattern.allMatches(text)` for a block [pattern] whose every match starts
/// with a match of [opener] (the block's opening tag), such as
/// `<chart>…</chart>`.
///
/// A match found in the old text stays as it is, unless an opening tag
/// before it was left without a match (it may find its closing tag in the
/// longer text and swallow what follows). So a later scan starts at the
/// first such opening tag, or else at the end of the last match.
class GrowingBlockScan {
  GrowingBlockScan(this.pattern, this.opener);

  final RegExp pattern;
  final RegExp opener;
  final List<_Seen<List<RegExpMatch>>> _seen = <_Seen<List<RegExpMatch>>>[];

  List<RegExpMatch> allMatches(String text) {
    final _Seen<List<RegExpMatch>>? base = _base(_seen, text);
    if (base != null && base.text.length == text.length) return base.result;
    final List<RegExpMatch> kept = <RegExpMatch>[];
    int from = 0;
    if (base != null) {
      from = base.resumeAt;
      for (final RegExpMatch m in base.result) {
        if (m.start >= from) break;
        kept.add(m);
      }
    }
    final List<RegExpMatch> found = <RegExpMatch>[
      ...kept,
      ...pattern.allMatches(text, from),
    ];
    _remember(
      _seen,
      _Seen<List<RegExpMatch>>(text, found, _resumeAt(text, found)),
      base,
    );
    return found;
  }

  /// The first opening tag outside every match, or the end of the last
  /// match.
  int _resumeAt(String text, List<RegExpMatch> matches) {
    int gapStart = 0;
    for (final RegExpMatch m in matches) {
      final Match? o = opener.allMatches(text, gapStart).firstOrNull;
      if (o != null && o.start < m.start) return o.start;
      gapStart = m.end;
    }
    final Match? o = opener.allMatches(text, gapStart).firstOrNull;
    return o?.start ?? gapStart;
  }
}

/// `pattern.hasMatch(text)` for a [pattern] whose matches are at most
/// [maxLength] characters long and stay matches when text is appended (no
/// look-ahead, no `\b` or `$` at the end), such as a plain word.
class GrowingWordScan {
  GrowingWordScan(this.pattern, this.maxLength);

  final RegExp pattern;
  final int maxLength;
  final List<_Seen<bool>> _seen = <_Seen<bool>>[];

  bool hasMatch(String text) {
    final _Seen<bool>? base = _base(_seen, text);
    if (base != null && (base.result || base.text.length == text.length)) {
      if (!identical(base.text, text)) {
        _remember(_seen, _Seen<bool>(text, base.result, 0), base);
      }
      return base.result;
    }
    // A new match ends in the new part, so it starts at most
    // maxLength - 1 characters before it.
    final int from = base == null
        ? 0
        : (base.text.length - maxLength + 1).clamp(0, text.length);
    final bool found = pattern.allMatches(text, from).isNotEmpty;
    _remember(_seen, _Seen<bool>(text, found, 0), base);
    return found;
  }
}
