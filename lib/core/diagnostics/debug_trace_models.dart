// lib/core/diagnostics/debug_trace_models.dart
//
// The records the debug panel shows (docs/FEATURES.md, "Debug panel"). Plain
// data, no Flutter: the service fills them, the panel reads them.
import 'dart:collection';
import 'dart:math' as math;

/// How bad an entry is. Drives the colour of its row, nothing else.
enum DebugLevel { info, warn, error }

/// What an entry of the log is about.
enum DebugKind { request, frame, tool, error, connection, timing, save, http }

/// One line of the panel's log: a frame, a reconnect, an error.
class DebugEntry {
  DebugEntry({
    required this.seq,
    required this.at,
    required this.kind,
    required this.label,
    this.chatId,
    this.detail,
    this.level = DebugLevel.info,
  });

  /// Increases by one per entry, so a list can key its rows.
  final int seq;
  final DateTime at;
  final DebugKind kind;
  final String label;
  final String? chatId;

  /// Short, truncated text. Never message content beyond a preview.
  final String? detail;
  final DebugLevel level;

  /// The entry as one line of text, for the clipboard.
  String toLine() {
    final String stamp = formatClock(at);
    final String chat = chatId == null ? '' : ' [${shortId(chatId)}]';
    final String more = detail == null ? '' : ' - $detail';
    return '$stamp ${level.name.toUpperCase()} ${kind.name}$chat $label$more';
  }
}

/// One point on a turn's timeline: "socket write", "first content".
class DebugMark {
  DebugMark({
    required this.label,
    required this.at,
    this.pass,
    this.detail,
    this.level = DebugLevel.info,
    this.duration,
    this.server = false,
  });

  final String label;
  final DateTime at;

  /// The pass of the tool loop this mark belongs to (1 = first request).
  final int? pass;
  final String? detail;
  final DebugLevel level;

  /// A span (a tool call, the host's run) rather than a point.
  final Duration? duration;

  /// Measured by the server or the host, not by this device. Its [at] is
  /// where the client placed it; [duration] is the server's number.
  final bool server;
}

/// One tool call of a turn, client tool or host tool.
class DebugToolSpan {
  DebugToolSpan({
    required this.id,
    required this.name,
    required this.startedAt,
    this.args,
    this.pass,
  });

  final String id;
  final String name;
  final DateTime startedAt;

  /// The arguments, summarised and with secrets masked.
  final String? args;
  final int? pass;
  DateTime? endedAt;
  Duration? reported;
  bool failed = false;
  String? resultPreview;

  bool get running => endedAt == null && reported == null;

  Duration? get duration => reported ?? endedAt?.difference(startedAt);
}

/// Where a turn is now. The "Now" section reads it.
enum DebugTurnState {
  connecting,
  waiting,
  thinking,
  writing,
  tool,
  done,
  saved,
  error,
}

/// One turn: from "send pressed" to the last save. Several requests (tool
/// loop passes) and tool calls can belong to it.
class DebugTurn {
  DebugTurn({
    required this.id,
    required this.chatId,
    required this.startedAt,
    required this.route,
  });

  /// The largest number of marks a turn keeps. A runaway turn (a loop of
  /// hundreds of passes) stops growing here; [droppedMarks] counts the rest.
  static const int maxMarks = 300;

  /// The largest number of tool calls a turn keeps.
  static const int maxTools = 120;

  final int id;
  String chatId;
  final DateTime startedAt;

  /// `hosted` (chuk_chat, multiplex socket) or `agents` (host relay).
  final String route;
  final List<DebugMark> marks = <DebugMark>[];
  final List<DebugToolSpan> tools = <DebugToolSpan>[];
  int droppedMarks = 0;

  DebugTurnState state = DebugTurnState.connecting;
  DateTime lastActivity = DateTime.now();
  int passes = 0;
  String? purpose;
  String? requestedModel;
  String? requestedProvider;
  String? model;
  String? provider;
  Map<String, dynamic>? usage;
  double? tps;
  int contentChars = 0;
  int reasoningChars = 0;
  int heartbeats = 0;
  int errors = 0;
  String? lastError;

  /// Per pass: the labels of the "first …" marks already set, so a mark like
  /// "first content" is set once per pass.
  final Set<String> _firsts = <String>{};

  bool get open =>
      state != DebugTurnState.saved && state != DebugTurnState.error;

  /// Adds [mark] unless the turn is full.
  void addMark(DebugMark mark) {
    lastActivity = mark.at;
    if (marks.length >= maxMarks) {
      droppedMarks++;
      return;
    }
    marks.add(mark);
  }

  /// Adds a "first …" mark once per pass. Returns true when it was new.
  bool addFirst(String label, DateTime at, {String? detail}) {
    if (!_firsts.add('$passes:$label')) return false;
    addMark(DebugMark(label: label, at: at, pass: passes, detail: detail));
    return true;
  }

  /// The turn's timeline with the gap before each mark, in order of time.
  /// The slowest gap is flagged, so the panel can colour the slow hop.
  List<DebugHop> hops() {
    final List<DebugMark> sorted = List<DebugMark>.of(marks)
      ..sort((a, b) => a.at.compareTo(b.at));
    final List<DebugHop> out = <DebugHop>[];
    DateTime previous = startedAt;
    int slowest = -1;
    int slowestMs = -1;
    for (final DebugMark mark in sorted) {
      final int offset = mark.at.difference(startedAt).inMilliseconds;
      // A server number explains a gap, it is not a gap of its own.
      final int gap = mark.server
          ? 0
          : math.max(0, mark.at.difference(previous).inMilliseconds);
      out.add(DebugHop(mark: mark, offsetMs: offset, gapMs: gap));
      if (!mark.server) {
        // A span (a tool call) costs its wait plus its own length, and the
        // next hop is counted from its end, not from its start.
        final Duration span = mark.duration ?? Duration.zero;
        final int cost = gap + span.inMilliseconds;
        if (cost > slowestMs) {
          slowestMs = cost;
          slowest = out.length - 1;
        }
        final DateTime end = mark.at.add(span);
        if (end.isAfter(previous)) previous = end;
      }
    }
    if (slowest >= 0 && slowestMs > 0) out[slowest].slowest = true;
    return out;
  }

  /// Total milliseconds from the start to the newest mark.
  int get spanMs {
    if (marks.isEmpty) return 0;
    DateTime last = startedAt;
    for (final DebugMark m in marks) {
      final DateTime end = m.duration == null
          ? m.at
          : m.at.add(m.duration ?? Duration.zero);
      if (end.isAfter(last)) last = end;
    }
    return last.difference(startedAt).inMilliseconds;
  }

  /// The waterfall as text, for the clipboard.
  String toText() {
    final StringBuffer b = StringBuffer()
      ..writeln(
        'turn #$id chat ${shortId(chatId)} route $route '
        'model ${model ?? requestedModel ?? '?'} '
        'provider ${provider ?? requestedProvider ?? '?'}',
      );
    for (final DebugHop hop in hops()) {
      final DebugMark m = hop.mark;
      final String dur = m.duration == null
          ? ''
          : ' (${m.duration?.inMilliseconds} ms)';
      b.writeln(
        '${hop.offsetMs.toString().padLeft(7)} ms  '
        '+${hop.gapMs.toString().padLeft(6)}  '
        '${m.pass == null ? '  ' : 'p${m.pass}'} ${m.label}$dur'
        '${m.detail == null ? '' : '  ${m.detail}'}'
        '${hop.slowest ? '  <- slowest' : ''}',
      );
    }
    if (usage != null) b.writeln('usage $usage');
    return b.toString();
  }
}

/// One row of a waterfall.
class DebugHop {
  DebugHop({required this.mark, required this.offsetMs, required this.gapMs});

  final DebugMark mark;

  /// Milliseconds from the turn's start.
  final int offsetMs;

  /// Milliseconds since the mark before it (0 for a server number).
  final int gapMs;
  bool slowest = false;
}

/// A queue with a fixed size: the oldest item leaves when a new one comes.
class DebugRing<T> extends IterableBase<T> {
  DebugRing(this.capacity) : assert(capacity > 0);

  final int capacity;
  final ListQueue<T> _items = ListQueue<T>();

  void add(T item) {
    if (_items.length >= capacity) _items.removeFirst();
    _items.add(item);
  }

  void removeWhere(bool Function(T item) test) => _items.removeWhere(test);

  void clear() => _items.clear();

  @override
  Iterator<T> get iterator => _items.iterator;

  @override
  int get length => _items.length;

  /// Newest first, for a list that shows the latest on top.
  List<T> newestFirst() => _items.toList().reversed.toList();
}

/// `HH:MM:SS.mmm`, local time.
String formatClock(DateTime at) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.'
      '${at.millisecond.toString().padLeft(3, '0')}';
}

/// The first 8 characters of an id: enough to tell chats apart.
String shortId(String? id) {
  if (id == null || id.isEmpty) return '-';
  return id.length <= 8 ? id : id.substring(0, 8);
}
