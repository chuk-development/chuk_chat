/// `@mentions` in a group chat, drawn as what they are (CHAT-286).
///
/// A group routes a message by the `@handle` in it, so a handle is worth
/// seeing at a glance: in a sent message, in a member's answer and while it is
/// typed in the composer. Only handles of the group's members and the
/// broadcast spellings (`@all`, `@everyone`, `@room`) are marked; any other
/// `@word` (an address, a decorator, a stranger) stays plain text.
///
/// The mark is quiet: the text keeps its own colour, a little weight and a
/// soft tint behind it. It is not a link: there is no underline and no tap.
///
/// One rule for where a mention may stand, shared with the manager
/// (`parse_mentions`) and the picker ([activeMentionToken]): the `@` opens a
/// word, the handle is `[A-Za-z0-9-]`.
library;

import 'package:flutter/material.dart';

import 'package:chuk_chat/features/agents/models/agents_room.dart';
import 'package:chuk_chat/features/agents/rooms/room_mention_picker.dart'
    show MentionToken, activeMentionToken, kBroadcastAliases;

/// The handles a group marks: its members' and the broadcast spellings, all
/// lower case. Empty for no members, so a caller can test `isEmpty`.
Set<String> roomMentionHandles(List<AgentsRoomMember> members) {
  if (members.isEmpty) return const <String>{};
  return <String>{
    for (final AgentsRoomMember m in members)
      if (m.handle.isNotEmpty) m.handle.toLowerCase(),
    ...kBroadcastAliases,
  };
}

/// One stretch of a text: a mention (with its `@`) or plain text.
typedef MentionPart = ({String text, bool mention});

bool _isHandleChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x2D;

/// What may stand right before the `@` of a mention: nothing, white space or
/// an opening bracket or quote.
bool _opensWord(String text, int at) {
  if (at == 0) return true;
  final int c = text.codeUnitAt(at - 1);
  return c == 0x20 ||
      c == 0x09 ||
      c == 0x0A ||
      c == 0x0D ||
      c == 0x28 || // (
      c == 0x5B || // [
      c == 0x22 || // "
      c == 0x27 || // '
      c == 0x2A || // * (markdown emphasis around a handle)
      c == 0x5F; // _
}

/// The range of the known mention that starts at the `@` at [at], or null.
/// A handle may be followed by sentence punctuation ("@amber." or "@amber-"),
/// so a run that is not a handle as a whole is tried without its trailing
/// dashes.
(int, int)? mentionAt(String text, int at, Set<String> handles) {
  if (handles.isEmpty || at >= text.length || text.codeUnitAt(at) != 0x40) {
    return null;
  }
  if (!_opensWord(text, at)) return null;
  int end = at + 1;
  while (end < text.length && _isHandleChar(text.codeUnitAt(end))) {
    end++;
  }
  while (end > at + 1) {
    final String handle = text.substring(at + 1, end).toLowerCase();
    if (handles.contains(handle)) return (at, end);
    if (text.codeUnitAt(end - 1) != 0x2D) return null;
    end--;
  }
  return null;
}

/// Where the mentions of [handles] stand in [text], as `(start, end)`, in
/// order. Each range includes the `@`.
List<(int, int)> mentionRanges(String text, Set<String> handles) {
  if (handles.isEmpty || !text.contains('@')) return const <(int, int)>[];
  final List<(int, int)> out = <(int, int)>[];
  int i = text.indexOf('@');
  while (i >= 0) {
    final (int, int)? hit = mentionAt(text, i, handles);
    if (hit == null) {
      i = text.indexOf('@', i + 1);
      continue;
    }
    out.add(hit);
    i = text.indexOf('@', hit.$2);
  }
  return out;
}

/// [text] cut into plain stretches and mentions of [handles], in order.
/// Without a mention the result is the whole text as one plain part.
List<MentionPart> splitMentions(String text, Set<String> handles) {
  final List<(int, int)> ranges = mentionRanges(text, handles);
  if (ranges.isEmpty) return <MentionPart>[(text: text, mention: false)];
  final List<MentionPart> out = <MentionPart>[];
  int plainFrom = 0;
  for (final (int a, int b) in ranges) {
    if (a > plainFrom) {
      out.add((text: text.substring(plainFrom, a), mention: false));
    }
    out.add((text: text.substring(a, b), mention: true));
    plainFrom = b;
  }
  if (plainFrom < text.length) {
    out.add((text: text.substring(plainFrom), mention: false));
  }
  return out;
}

/// The mark on a mention, over [base]: its own colour, a little weight and a
/// soft tint of that colour behind it. Works on the page and on a filled
/// bubble alike, because the tint is taken from the text colour.
TextStyle mentionStyle(TextStyle base, {Color? color}) {
  final Color ink = color ?? base.color ?? const Color(0xFF000000);
  return base.copyWith(
    color: ink,
    fontWeight: FontWeight.w700,
    backgroundColor: ink.withValues(alpha: 0.14),
  );
}

/// [text] as spans, every mention of [handles] in [mentionStyle].
List<InlineSpan> mentionSpans(
  String text,
  Set<String> handles,
  TextStyle style,
) => <InlineSpan>[
  for (final MentionPart p in splitMentions(text, handles))
    TextSpan(text: p.text, style: p.mention ? mentionStyle(style) : null),
];

/// A composer controller that marks the mentions while they are typed. The
/// text itself is untouched: what is sent is what was typed.
class MentionTextEditingController extends TextEditingController {
  MentionTextEditingController({super.text, Set<String>? handles})
    : _handles = handles ?? const <String>{};

  Set<String> _handles;

  /// The handles to mark. Setting new ones redraws the field.
  Set<String> get handles => _handles;
  set handles(Set<String> value) {
    if (_sameSet(value, _handles)) return;
    _handles = value;
    notifyListeners();
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (_handles.isEmpty || !text.contains('@')) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final List<(int, int)> marks = _marks();
    if (marks.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    // The keyboard's composing word keeps its underline, also where it runs
    // through a mention (a phone keyboard composes the word being typed).
    final TextRange composing =
        withComposing &&
            value.isComposingRangeValid &&
            !value.composing.isCollapsed
        ? value.composing
        : TextRange.empty;
    final Set<int> cuts = <int>{0, text.length};
    for (final (int a, int b) in marks) {
      cuts
        ..add(a)
        ..add(b);
    }
    if (composing.isValid) {
      cuts
        ..add(composing.start)
        ..add(composing.end);
    }
    final List<int> at = cuts.toList()..sort();
    final TextStyle base = style ?? const TextStyle();
    final List<InlineSpan> spans = <InlineSpan>[];
    for (int i = 0; i + 1 < at.length; i++) {
      final int a = at[i];
      final int b = at[i + 1];
      if (b <= a) continue;
      final bool mention = marks.any(((int, int) m) => a >= m.$1 && b <= m.$2);
      final bool composed =
          composing.isValid && a >= composing.start && b <= composing.end;
      TextStyle? piece = mention ? mentionStyle(base) : null;
      if (composed) {
        piece = (piece ?? const TextStyle()).copyWith(
          decoration: TextDecoration.underline,
        );
      }
      spans.add(TextSpan(text: text.substring(a, b), style: piece));
    }
    return TextSpan(style: style, children: spans);
  }

  /// The ranges to mark: every finished mention of a member, and the one the
  /// caret is typing while it can still become one (`@`, `@wa` for
  /// `@wahlradar`), so the handle is marked from its first letter.
  List<(int, int)> _marks() {
    final List<(int, int)> out = <(int, int)>[
      for (final (int, int) r in mentionRanges(text, _handles)) r,
    ];
    final TextSelection sel = selection;
    if (!sel.isValid || !sel.isCollapsed) return out;
    final MentionToken? typing = activeMentionToken(text, sel.baseOffset);
    if (typing == null) return out;
    final String q = typing.query.toLowerCase();
    final bool open = _handles.any((String h) => h.startsWith(q));
    final bool known = out.any(((int, int) r) => r.$1 == typing.start);
    if (open && !known) out.add((typing.start, typing.end));
    return out;
  }
}
