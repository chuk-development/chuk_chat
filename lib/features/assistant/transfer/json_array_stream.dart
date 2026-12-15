/// Reads the elements of one big JSON array one at a time.
///
/// An export's `conversations.json` can be hundreds of MB. `jsonDecode` of
/// the whole file would hold the text and the decoded tree in memory at once.
/// This reader scans the text as it streams in and decodes one element (one
/// conversation) at a time, so the memory it needs is the size of the largest
/// single element.
///
/// Two shapes are read:
///  * a top-level array (`[ {...}, {...} ]`): ChatGPT, Claude, Gemini,
///    DeepSeek;
///  * a top-level object whose key [arrayKey] holds the array
///    (`{"conversations": [ ... ]}`): Grok.
///
/// Only object and array elements are returned; a scalar element is skipped.
library;

import 'dart:async';
import 'dart:convert';

/// An element larger than this is skipped (with [JsonArrayStats.skipped]),
/// so one broken element cannot take all memory. 64 M characters.
const int kMaxJsonElementChars = 64 * 1024 * 1024;

class JsonArrayStats {
  int elements = 0;
  int skipped = 0;
}

/// Splits [text] (the file as a stream of string chunks) into the decoded
/// elements of its array. With [arrayKey] set, a top-level object is
/// expected, and the array under that key (one level deep) is read.
Stream<Object?> jsonArrayElements(
  Stream<String> text, {
  String? arrayKey,
  JsonArrayStats? stats,
  int maxElementChars = kMaxJsonElementChars,
}) async* {
  final _Splitter splitter = _Splitter(arrayKey, maxElementChars);
  await for (final String chunk in text) {
    for (final String raw in splitter.add(chunk)) {
      Object? value;
      try {
        value = jsonDecode(raw);
      } on FormatException {
        stats?.skipped++;
        continue;
      }
      stats?.elements++;
      yield value;
    }
    if (splitter.skipped > 0) {
      stats?.skipped += splitter.skipped;
      splitter.skipped = 0;
    }
  }
}

/// Bytes in, elements out: UTF-8 decode, then [jsonArrayElements]. A BOM at
/// the start is dropped.
Stream<Object?> jsonArrayElementsFromBytes(
  Stream<List<int>> bytes, {
  String? arrayKey,
  JsonArrayStats? stats,
}) {
  bool first = true;
  final Stream<String> text = utf8.decoder.bind(bytes).map((String s) {
    if (first && s.isNotEmpty) {
      first = false;
      if (s.startsWith('﻿')) return s.substring(1);
    }
    return s;
  });
  return jsonArrayElements(text, arrayKey: arrayKey, stats: stats);
}

class _Splitter {
  _Splitter(this.arrayKey, this.maxElementChars);

  final String? arrayKey;
  final int maxElementChars;
  int skipped = 0;

  int _depth = 0;
  bool _inString = false;
  bool _escape = false;

  /// The depth at which elements of the target array sit (1 for a top-level
  /// array, 2 for an array under a key of the top object). 0 = not inside
  /// the target array (yet, or any more).
  int _elementDepth = 0;
  bool _done = false;

  // The current element: its text so far.
  StringBuffer? _element;
  int _elementLength = 0;
  bool _tooLong = false;

  // Key tracking in the top object (arrayKey mode).
  StringBuffer? _keyBuffer;
  String? _lastKey;
  bool _expectKey = false;

  List<String> add(String chunk) {
    final List<String> out = <String>[];
    if (_done) return out;
    int start = -1; // where the element begins inside this chunk
    if (_element != null) start = 0;
    final int n = chunk.length;
    for (int i = 0; i < n; i++) {
      final int c = chunk.codeUnitAt(i);
      if (_inString) {
        final StringBuffer? key = _keyBuffer;
        if (key != null && !(c == 0x22 && !_escape)) key.writeCharCode(c);
        if (_escape) {
          _escape = false;
        } else if (c == 0x5C) {
          _escape = true;
        } else if (c == 0x22) {
          _inString = false;
          if (_keyBuffer != null) {
            _lastKey = _keyBuffer.toString();
            _keyBuffer = null;
          }
        }
        continue;
      }
      switch (c) {
        case 0x22: // "
          _inString = true;
          if (arrayKey != null &&
              _elementDepth == 0 &&
              _depth == 1 &&
              _expectKey) {
            _keyBuffer = StringBuffer();
          }
        case 0x7B || 0x5B: // { [
          if (_elementDepth == 0 && !_done) {
            if (arrayKey == null && _depth == 0 && c == 0x5B) {
              _elementDepth = 1;
            } else if (arrayKey != null &&
                _depth == 1 &&
                c == 0x5B &&
                _lastKey == arrayKey) {
              _elementDepth = 2;
            }
          } else if (_depth == _elementDepth && _element == null) {
            _element = StringBuffer();
            _elementLength = 0;
            _tooLong = false;
            start = i;
          }
          _depth++;
          if (arrayKey != null && _depth == 1 && c == 0x7B) _expectKey = true;
        case 0x7D || 0x5D: // } ]
          _depth--;
          if (_element != null && _depth == _elementDepth) {
            _finishElement(chunk, start, i + 1, out);
            start = -1;
          } else if (_elementDepth > 0 && _depth == _elementDepth - 1) {
            // The target array closed: nothing more to read.
            _elementDepth = 0;
            _done = true;
            return out;
          }
        case 0x3A: // :
          if (arrayKey != null && _depth == 1) _expectKey = false;
        case 0x2C: // ,
          if (arrayKey != null && _depth == 1) _expectKey = true;
      }
    }
    if (_element != null && start >= 0) {
      _append(chunk, start, n);
    }
    return out;
  }

  void _append(String chunk, int from, int to) {
    if (_tooLong) return;
    _elementLength += to - from;
    if (_elementLength > maxElementChars) {
      _tooLong = true;
      _element = StringBuffer(); // drop what we had, keep the marker
      return;
    }
    _element?.write(chunk.substring(from, to));
  }

  void _finishElement(String chunk, int from, int to, List<String> out) {
    _append(chunk, from, to);
    if (_tooLong) {
      skipped++;
    } else {
      out.add(_element.toString());
    }
    _element = null;
    _tooLong = false;
  }
}
