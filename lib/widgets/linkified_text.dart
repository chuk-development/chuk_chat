// lib/widgets/linkified_text.dart
//
// Plain text with its bare web addresses drawn as links. Used for the
// user's own messages: they are not markdown, but a pasted address must
// still open on a tap. Taps outside a link pass through to the gesture
// around the text (the bubble actions).
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:chuk_chat/widgets/mention_text.dart';

/// One piece of a text: plain, or an address with the [uri] it opens.
class LinkSegment {
  const LinkSegment(this.text, [this.uri]);

  final String text;
  final Uri? uri;

  bool get isLink => uri != null;
}

final RegExp _addressRe = RegExp(
  r'(?:https?://|www\.)[^\s<>"]+',
  caseSensitive: false,
);

/// Characters that end a sentence, not an address.
const String _trailing = '.,;:!?\'"*_~';

/// Splits [text] into plain and link segments. Only `http`, `https` and
/// `www.` addresses become links. Sentence punctuation after an address and
/// a closing bracket without its opening bracket stay plain text.
List<LinkSegment> splitLinks(String text) {
  final List<LinkSegment> out = <LinkSegment>[];
  int at = 0;
  for (final RegExpMatch m in _addressRe.allMatches(text)) {
    String address = m[0] ?? '';
    while (address.isNotEmpty) {
      final String last = address[address.length - 1];
      if (_trailing.contains(last)) {
        address = address.substring(0, address.length - 1);
        continue;
      }
      if (_closesUnopened(address, last)) {
        address = address.substring(0, address.length - 1);
        continue;
      }
      break;
    }
    final String href = address.toLowerCase().startsWith('www.')
        ? 'https://$address'
        : address;
    final Uri? uri = Uri.tryParse(href);
    if (uri == null || uri.host.isEmpty) continue;
    if (m.start > at) out.add(LinkSegment(text.substring(at, m.start)));
    out.add(LinkSegment(address, uri));
    at = m.start + address.length;
  }
  if (at < text.length) out.add(LinkSegment(text.substring(at)));
  return out;
}

bool _closesUnopened(String address, String last) {
  const Map<String, String> pairs = <String, String>{
    ')': '(',
    ']': '[',
    '}': '{',
  };
  final String? open = pairs[last];
  if (open == null) return false;
  final int opens = open.allMatches(address).length;
  final int closes = last.allMatches(address).length;
  return closes > opens;
}

/// [text] in [style], with each bare address underlined and tappable.
class LinkifiedText extends StatefulWidget {
  const LinkifiedText({
    super.key,
    required this.text,
    required this.style,
    this.onOpen,
    this.mentions = const <String>{},
  });

  final String text;
  final TextStyle style;

  /// Group handles to mark in the text (`mention_text.dart`). Empty: none.
  final Set<String> mentions;

  /// Opens a tapped address. Default: the system browser.
  final void Function(Uri uri)? onOpen;

  @override
  State<LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<LinkifiedText> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  void _clear() {
    for (final TapGestureRecognizer r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _open(Uri uri) {
    final void Function(Uri uri)? onOpen = widget.onOpen;
    if (onOpen != null) {
      onOpen(uri);
      return;
    }
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final List<LinkSegment> parts = splitLinks(widget.text);
    final Set<String> mentions = widget.mentions;
    if (!parts.any((LinkSegment p) => p.isLink)) {
      _clear();
      if (mentions.isNotEmpty && widget.text.contains('@')) {
        return Text.rich(
          TextSpan(
            style: widget.style,
            children: mentionSpans(widget.text, mentions, widget.style),
          ),
        );
      }
      return Text(widget.text, style: widget.style);
    }
    _clear();
    final TextStyle linkStyle = widget.style.copyWith(
      decoration: TextDecoration.underline,
      decorationColor: widget.style.color,
    );
    return Text.rich(
      TextSpan(
        style: widget.style,
        children: <InlineSpan>[
          for (final LinkSegment p in parts)
            if (p.uri case final Uri uri)
              TextSpan(
                text: p.text,
                style: linkStyle,
                mouseCursor: SystemMouseCursors.click,
                recognizer: (TapGestureRecognizer()..onTap = () => _open(uri))
                    .also(_recognizers.add),
              )
            else if (mentions.isEmpty)
              TextSpan(text: p.text)
            else
              ...mentionSpans(p.text, mentions, widget.style),
        ],
      ),
    );
  }
}

extension<T> on T {
  T also(void Function(T value) fn) {
    fn(this);
    return this;
  }
}
