import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:highlight/highlight_core.dart' as hi;
import 'package:chuk_chat/features/chat/messages/highlight_registry.dart'
    as highlight_registry;

/// Code blocks up to this many characters are highlighted on the UI isolate
/// (well under a millisecond for a typical answer's snippet); longer ones in
/// a background isolate.
const int inlineHighlightMaxChars = 3000;

List<hi.Node> parseHighlightNodes(Map<String, dynamic> args) {
  // The isolate has its own registry. Unknown languages and failed parses
  // fall back to the original text without invoking automatic detection.
  final code = args['code'];
  final language = args['language'];
  if (code is! String ||
      code.isEmpty ||
      language is! String ||
      language.isEmpty ||
      args['skipHighlighting'] == true ||
      mostlyNonAsciiCode(code)) {
    return [];
  }
  try {
    if (!highlight_registry.isKnownLanguage(language)) return [];
    highlight_registry.registerLanguageWithEmbeds(hi.highlight, language);
    return hi.highlight
            .parse(code, language: language, autoDetection: false)
            .nodes ??
        [];
  } catch (_) {
    return [];
  }
}

/// Top-level helper for checking if text is mostly non-ASCII (for isolate use)
bool mostlyNonAsciiCode(String text) {
  if (text.isEmpty) return false;

  int nonAsciiCount = 0;
  int totalChars = 0;

  for (final int codeUnit in text.runes) {
    // Skip whitespace and common punctuation
    if (codeUnit <= 32 ||
        (codeUnit >= 33 && codeUnit <= 47) ||
        (codeUnit >= 58 && codeUnit <= 64) ||
        (codeUnit >= 91 && codeUnit <= 96) ||
        (codeUnit >= 123 && codeUnit <= 126)) {
      continue;
    }
    totalChars++;
    // Non-ASCII is anything above 127
    if (codeUnit > 127) {
      nonAsciiCount++;
    }
  }

  // If more than 50% of meaningful characters are non-ASCII, skip highlighting
  return totalChars > 0 && (nonAsciiCount / totalChars) > 0.5;
}

// Helper to convert nodes to spans (Main thread)
List<TextSpan> highlightSpans(
  List<hi.Node>? nodes,
  Map<String, TextStyle> theme,
  TextStyle baseStyle,
) {
  if (nodes == null || nodes.isEmpty) {
    return <TextSpan>[];
  }

  final List<TextSpan> spans = <TextSpan>[];
  try {
    for (final hi.Node node in nodes) {
      try {
        spans.addAll(_collectSpans(node, theme, baseStyle, null));
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Error converting node: $e');
        }
        // Skip problematic nodes
        continue;
      }
    }
  } catch (e) {
    if (kDebugMode) {
      debugPrint('Error in highlightSpans: $e');
    }
    return <TextSpan>[];
  }
  return spans;
}

List<TextSpan> _collectSpans(
  hi.Node? node,
  Map<String, TextStyle> theme,
  TextStyle baseStyle,
  TextStyle? parentThemeStyle,
) {
  if (node == null) {
    return <TextSpan>[];
  }

  try {
    final String className = node.className ?? '';

    // Embedded grammars add wrappers such as "javascript" and "css".
    // Inherit the surrounding colour for wrappers and unknown token types.
    final TextStyle? themeStyle = theme[className] ?? parentThemeStyle;

    final TextStyle effectiveStyle = (themeStyle != null
        ? baseStyle.merge(themeStyle)
        : baseStyle);

    if (node.value?.isNotEmpty ?? false) {
      return <TextSpan>[TextSpan(text: node.value, style: effectiveStyle)];
    }

    final List<hi.Node>? children = node.children;
    if (children == null || children.isEmpty) {
      return <TextSpan>[];
    }

    final List<TextSpan> childSpans = <TextSpan>[];
    for (final hi.Node child in children) {
      try {
        childSpans.addAll(
          _collectSpans(
            child,
            theme,
            baseStyle,
            themeStyle ?? parentThemeStyle,
          ),
        );
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Error collecting child spans: $e');
        }
        // Skip problematic child nodes
        continue;
      }
    }

    if (childSpans.isEmpty) {
      return <TextSpan>[];
    }

    return <TextSpan>[TextSpan(children: childSpans, style: effectiveStyle)];
  } catch (error) {
    if (kDebugMode) {
      debugPrint('Error in _collectSpans: $error');
    }
    // Return a safe fallback span
    final String fallbackText = node.value ?? '';
    return fallbackText.isNotEmpty
        ? <TextSpan>[TextSpan(text: fallbackText, style: baseStyle)]
        : <TextSpan>[];
  }
}
