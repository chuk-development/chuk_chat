// lib/features/settings/diagnostics/debug_panel.dart
//
// The owner's debug panel (docs/FEATURES.md, "Debug panel"): what runs now,
// a timing waterfall per turn, tool calls, errors, the two links and the raw
// log, for the chat on screen. It listens on [DebugTrace] by itself, so an
// event rebuilds the panel and never the chat.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:chuk_chat/shared/feedback/app_notification.dart';
import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/features/chat/storage/chat_storage_service.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_models.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/core/diagnostics/renderer_info.dart';
import 'package:chuk_chat/shared/components/components.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

/// Monospace numbers and ids: the app's bundled mono font.
const String _mono = 'JetBrains Mono';

/// The panel itself. [trace] defaults to the app's instance; [chatId] pins
/// the chat (tests), else the panel follows the selected chat.
class DebugPanel extends StatefulWidget {
  const DebugPanel({
    super.key,
    this.trace,
    this.chatId,
    this.onClose,
    this.renderer,
  });

  final DebugTrace? trace;
  final String? chatId;
  final VoidCallback? onClose;

  /// A fixed renderer (tests). Null: [loadRendererInfo].
  final RendererInfo? renderer;

  @override
  State<DebugPanel> createState() => _DebugPanelState();
}

class _DebugPanelState extends State<DebugPanel> {
  bool _thisChat = true;
  int? _pickedTurn;
  final Set<String> _collapsed = <String>{'log'};
  RendererInfo? _renderer;

  DebugTrace get _trace => widget.trace ?? DebugTrace.instance;

  @override
  void initState() {
    super.initState();
    _renderer = widget.renderer;
    if (_renderer == null) {
      unawaited(
        loadRendererInfo().then((info) {
          if (mounted) setState(() => _renderer = info);
        }),
      );
    }
  }

  void _toggle(String id) => setState(() {
    if (!_collapsed.remove(id)) _collapsed.add(id);
  });

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      appNotificationSnackBar(
        message: 'Copied',
        duration: const Duration(milliseconds: 900),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: ValueListenableBuilder<String?>(
        valueListenable: ChatStorageService.selectedChatIdNotifier,
        builder: (context, selected, _) => ListenableBuilder(
          listenable: _trace,
          builder: (context, _) => _body(context, widget.chatId ?? selected),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, String? selectedChat) {
    final String? scope = _thisChat ? selectedChat : null;
    final List<DebugTurn> turns = _trace.turns(chatId: scope);
    DebugTurn? turn;
    for (final DebugTurn t in turns) {
      if (t.id == _pickedTurn) turn = t;
    }
    turn ??= turns.isEmpty ? null : turns.first;
    final List<DebugEntry> errors = _trace.errors(chatId: scope);
    final List<DebugEntry> log = _trace.entries(chatId: scope);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(
          thisChat: _thisChat,
          chatLabel: selectedChat == null
              ? 'No chat open'
              : 'Chat ${shortId(selectedChat)}',
          onScope: (v) => setState(() {
            _thisChat = v;
            _pickedTurn = null;
          }),
          onClear: () {
            _trace.clear();
            setState(() => _pickedTurn = null);
          },
          onClose: widget.onClose,
        ),
        _RendererStrip(info: _renderer),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
            children: [
              _Section(
                id: 'now',
                title: 'Now',
                collapsed: _collapsed.contains('now'),
                onToggle: _toggle,
                child: _NowView(turn: turn),
              ),
              _Section(
                id: 'waterfall',
                title: 'Waterfall',
                trailing: turn == null ? null : '${turn.spanMs} ms',
                collapsed: _collapsed.contains('waterfall'),
                onToggle: _toggle,
                onCopy: turn == null ? null : () => _copy(turn?.toText() ?? ''),
                child: _WaterfallView(
                  turns: turns,
                  turn: turn,
                  onPick: (id) => setState(() => _pickedTurn = id),
                  onCopyLine: _copy,
                ),
              ),
              _Section(
                id: 'tools',
                title: 'Tools',
                trailing: turn == null ? null : '${turn.tools.length}',
                collapsed: _collapsed.contains('tools'),
                onToggle: _toggle,
                child: _ToolsView(turn: turn, onCopy: _copy),
              ),
              _Section(
                id: 'errors',
                title: 'Errors',
                trailing: '${errors.length}',
                alert: errors.isNotEmpty,
                collapsed: _collapsed.contains('errors'),
                onToggle: _toggle,
                child: _EntryList(
                  entries: errors,
                  empty: 'No errors',
                  max: 60,
                  onCopy: _copy,
                ),
              ),
              _Section(
                id: 'connection',
                title: 'Connection',
                collapsed: _collapsed.contains('connection'),
                onToggle: _toggle,
                child: _ConnectionView(trace: _trace),
              ),
              _Section(
                id: 'log',
                title: 'Log',
                trailing: '${log.length}',
                collapsed: _collapsed.contains('log'),
                onToggle: _toggle,
                child: _EntryList(
                  entries: log,
                  empty: 'Nothing yet. Send a message.',
                  max: 150,
                  onCopy: _copy,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// -----------------------------------------------------------------------------
// Header and renderer
// -----------------------------------------------------------------------------

class _Header extends StatelessWidget {
  const _Header({
    required this.thisChat,
    required this.chatLabel,
    required this.onScope,
    required this.onClear,
    this.onClose,
  });

  final bool thisChat;
  final String chatLabel;
  final ValueChanged<bool> onScope;
  final VoidCallback onClear;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
      child: Row(
        children: [
          Text('Debug', style: pageHeaderTitleStyle(theme)),
          const SizedBox(width: 10),
          _ScopeChip(
            label: chatLabel,
            selected: thisChat,
            onTap: () => onScope(true),
          ),
          const SizedBox(width: 4),
          _ScopeChip(
            label: 'All',
            selected: !thisChat,
            onTap: () => onScope(false),
          ),
          const Spacer(),
          ExpressiveIconButton(
            icon: Icons.delete_outline,
            size: 36,
            tooltip: 'Clear',
            onTap: onClear,
          ),
          if (onClose != null) ...[
            const SizedBox(width: 4),
            ExpressiveIconButton(
              icon: Icons.close,
              size: 36,
              tooltip: 'Hide panel',
              onTap: onClose,
            ),
          ],
        ],
      ),
    );
  }
}

class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final MaterialYouTokens m3 = theme.m3;
    return StateSurface(
      borderRadius: BorderRadius.circular(kRadiusSm),
      color: m3.surfaceContainerHigh,
      selected: selected,
      selectedColor: m3.selectedFill,
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          color: selected ? m3.onSelectedFill : m3.onSurfaceVariant,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    );
  }
}

/// The renderer on top. A CPU renderer is a red line: the app then runs
/// slow on every frame and nobody sees why.
class _RendererStrip extends StatelessWidget {
  const _RendererStrip({required this.info});

  final RendererInfo? info;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final MaterialYouTokens m3 = theme.m3;
    final RendererInfo? i = info;
    final bool soft = i?.software ?? false;
    final String text = i == null
        ? 'Renderer: reading…'
        : soft
        ? 'SOFTWARE RENDERING (${i.renderer}): the app draws on the CPU'
        : 'Renderer: ${i.renderer}${i.vendor == null ? '' : ' · ${i.vendor}'}';
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: soft ? cs.errorContainer : m3.surfaceContainerLow,
        borderRadius: BorderRadius.circular(kRadiusMd),
      ),
      child: Row(
        children: [
          AppIcon(
            soft ? Icons.warning_amber_rounded : Icons.memory_outlined,
            size: 16,
            color: soft ? cs.onErrorContainer : m3.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: soft ? null : _mono,
                fontWeight: soft ? FontWeight.w800 : FontWeight.w500,
                color: soft ? cs.onErrorContainer : m3.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Section frame
// -----------------------------------------------------------------------------

class _Section extends StatelessWidget {
  const _Section({
    required this.id,
    required this.title,
    required this.collapsed,
    required this.onToggle,
    required this.child,
    this.trailing,
    this.alert = false,
    this.onCopy,
  });

  final String id;
  final String title;
  final bool collapsed;
  final ValueChanged<String> onToggle;
  final Widget child;
  final String? trailing;
  final bool alert;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final MaterialYouTokens m3 = theme.m3;
    final ColorScheme cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: m3.surfaceContainerLow,
          borderRadius: BorderRadius.circular(kRadiusLg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StateSurface(
              borderRadius: collapsed
                  ? BorderRadius.circular(kRadiusLg)
                  : const BorderRadius.vertical(
                      top: Radius.circular(kRadiusLg),
                    ),
              onTap: () => onToggle(id),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(
                children: [
                  AnimatedRotation(
                    turns: collapsed ? -0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: AppIcon(
                      Icons.expand_more,
                      size: 16,
                      color: m3.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    title,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  if (trailing != null)
                    Text(
                      trailing ?? '',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontFamily: _mono,
                        color: alert ? cs.error : m3.onSurfaceVariant,
                        fontWeight: alert ? FontWeight.w800 : FontWeight.w500,
                      ),
                    ),
                  if (onCopy != null) ...[
                    const SizedBox(width: 6),
                    _TinyIcon(icon: Icons.copy, tooltip: 'Copy', onTap: onCopy),
                  ],
                ],
              ),
            ),
            if (!collapsed)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: child,
              ),
          ],
        ),
      ),
    );
  }
}

class _TinyIcon extends StatelessWidget {
  const _TinyIcon({required this.icon, required this.onTap, this.tooltip});

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final MaterialYouTokens m3 = Theme.of(context).m3;
    final Widget body = StateSurface(
      borderRadius: BorderRadius.circular(kRadiusSm),
      onTap: onTap,
      padding: const EdgeInsets.all(5),
      child: AppIcon(icon, size: 14, color: m3.onSurfaceVariant),
    );
    final String? t = tooltip;
    return t == null ? body : Tooltip(message: t, child: body);
  }
}

// -----------------------------------------------------------------------------
// Now
// -----------------------------------------------------------------------------

class _NowView extends StatefulWidget {
  const _NowView({required this.turn});

  final DebugTurn? turn;

  @override
  State<_NowView> createState() => _NowViewState();
}

class _NowViewState extends State<_NowView> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant _NowView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  /// Ticks the elapsed time only while a turn runs.
  void _syncTicker() {
    final bool running = _running(widget.turn);
    if (running && _tick == null) {
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!mounted) return;
        if (!_running(widget.turn)) {
          _tick?.cancel();
          _tick = null;
        }
        setState(() {});
      });
    } else if (!running) {
      _tick?.cancel();
      _tick = null;
    }
  }

  static bool _running(DebugTurn? t) =>
      t != null &&
      t.state != DebugTurnState.done &&
      t.state != DebugTurnState.saved &&
      t.state != DebugTurnState.error;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final MaterialYouTokens m3 = theme.m3;
    final DebugTurn? t = widget.turn;
    if (t == null) {
      return _Muted('Idle. No request in this chat yet.');
    }
    final bool running = _running(t);
    final int elapsed = running
        ? DateTime.now().difference(t.startedAt).inMilliseconds
        : t.spanMs;
    final Color stateColor = switch (t.state) {
      DebugTurnState.error => cs.error,
      DebugTurnState.done || DebugTurnState.saved => m3.success,
      _ => cs.primary,
    };
    String runningTool = '';
    for (final DebugToolSpan s in t.tools) {
      if (s.running) runningTool = s.name;
    }
    final Map<String, dynamic>? u = t.usage;
    final String tokens = u == null
        ? '-'
        : [
            if (u['prompt_tokens'] != null) 'in ${u['prompt_tokens']}',
            if (u['completion_tokens'] != null) 'out ${u['completion_tokens']}',
            if (_cached(u) != null) 'cached ${_cached(u)}',
            if (u['total_tokens'] != null && u['prompt_tokens'] == null)
              'total ${u['total_tokens']}',
          ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: stateColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              t.state == DebugTurnState.tool && runningTool.isNotEmpty
                  ? 'tool: $runningTool'
                  : t.state.name,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: stateColor,
              ),
            ),
            const Spacer(),
            Text(
              '${(elapsed / 1000).toStringAsFixed(1)} s',
              style: theme.textTheme.titleSmall?.copyWith(fontFamily: _mono),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _KeyValue('turn', '#${t.id} · ${t.route} · pass ${t.passes}'),
        _KeyValue(
          'model',
          t.model ?? t.requestedModel ?? '-',
          strong: t.model != null,
        ),
        _KeyValue(
          'provider',
          t.provider ?? t.requestedProvider ?? '-',
          strong: t.provider != null,
        ),
        _KeyValue(
          'stream',
          '${t.contentChars} chars'
              '${t.reasoningChars > 0 ? ' · ${t.reasoningChars} reasoning' : ''}'
              '${t.heartbeats > 0 ? ' · ${t.heartbeats} beats' : ''}'
              '${t.tps == null ? '' : ' · ${t.tps?.toStringAsFixed(1)} tok/s'}',
        ),
        _KeyValue('tokens', tokens),
        if (t.lastError != null)
          _KeyValue('error', t.lastError ?? '', color: cs.error),
      ],
    );
  }

  static Object? _cached(Map<String, dynamic> u) {
    final Object? details = u['prompt_tokens_details'];
    if (details is Map && details['cached_tokens'] != null) {
      return details['cached_tokens'];
    }
    return u['cached_tokens'];
  }
}

class _KeyValue extends StatelessWidget {
  const _KeyValue(this.k, this.v, {this.strong = false, this.color});

  final String k;
  final String v;
  final bool strong;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final MaterialYouTokens m3 = theme.m3;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              k,
              style: theme.textTheme.bodySmall?.copyWith(
                color: m3.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              v,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: _mono,
                fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.m3.onSurfaceVariant,
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Waterfall
// -----------------------------------------------------------------------------

class _WaterfallView extends StatelessWidget {
  const _WaterfallView({
    required this.turns,
    required this.turn,
    required this.onPick,
    required this.onCopyLine,
  });

  final List<DebugTurn> turns;
  final DebugTurn? turn;
  final ValueChanged<int> onPick;
  final ValueChanged<String> onCopyLine;

  @override
  Widget build(BuildContext context) {
    final DebugTurn? t = turn;
    if (t == null) return const _Muted('No turn yet.');
    final List<DebugHop> hops = t.hops();
    final int total = t.spanMs <= 0 ? 1 : t.spanMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (turns.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final DebugTurn other in turns.take(8))
                  _ScopeChip(
                    label: '#${other.id} ${_secs(other.spanMs)}',
                    selected: other.id == t.id,
                    onTap: () => onPick(other.id),
                  ),
              ],
            ),
          ),
        for (final DebugHop hop in hops)
          _HopRow(
            hop: hop,
            total: total,
            onTap: () => onCopyLine(_hopLine(hop)),
          ),
        if (t.droppedMarks > 0) _Muted('${t.droppedMarks} more marks not kept'),
      ],
    );
  }

  static String _secs(int ms) =>
      ms < 1000 ? '$ms ms' : '${(ms / 1000).toStringAsFixed(1)} s';

  static String _hopLine(DebugHop hop) {
    final DebugMark m = hop.mark;
    return '${hop.offsetMs} ms +${hop.gapMs} ms '
        '${m.pass == null ? '' : 'p${m.pass} '}${m.label}'
        '${m.duration == null ? '' : ' (${m.duration?.inMilliseconds} ms)'}'
        '${m.detail == null ? '' : ' ${m.detail}'}';
  }
}

class _HopRow extends StatelessWidget {
  const _HopRow({required this.hop, required this.total, required this.onTap});

  final DebugHop hop;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final MaterialYouTokens m3 = theme.m3;
    final DebugMark m = hop.mark;
    final bool error = m.level == DebugLevel.error;
    final Color barColor = error
        ? cs.error
        : hop.slowest
        ? m3.warning
        : m.server
        ? cs.tertiary
        : cs.primary;
    // The bar: a span from its start for its length, a point as the gap that
    // led to it.
    final int durMs = m.duration?.inMilliseconds ?? 0;
    final double start = m.duration != null
        ? hop.offsetMs.toDouble()
        : (hop.offsetMs - hop.gapMs).toDouble();
    final double len = m.duration != null
        ? durMs.toDouble()
        : hop.gapMs.toDouble();
    final double fStart = (start / total).clamp(0.0, 1.0);
    final double fLen = (len / total).clamp(0.0, 1.0 - fStart);
    final TextStyle? small = theme.textTheme.bodySmall?.copyWith(
      fontSize: 11.5,
      height: 1.2,
    );
    final String right = m.duration != null ? '${durMs}ms' : '+${hop.gapMs}';
    return StateSurface(
      borderRadius: BorderRadius.circular(kRadiusXs),
      onTap: onTap,
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: Text(
              m.pass == null ? '' : 'p${m.pass}',
              style: small?.copyWith(
                fontFamily: _mono,
                color: m3.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            flex: 5,
            child: Padding(
              padding: EdgeInsets.only(left: m.server ? 10 : 0),
              child: Text(
                m.detail == null ? m.label : '${m.label} · ${m.detail}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small?.copyWith(
                  color: error
                      ? cs.error
                      : m.server
                      ? m3.onSurfaceVariant
                      : null,
                  fontWeight: hop.slowest ? FontWeight.w800 : FontWeight.w500,
                  fontStyle: m.server ? FontStyle.italic : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 3,
            child: SizedBox(
              height: 8,
              child: LayoutBuilder(
                builder: (context, c) => Stack(
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: m3.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(kRadiusXs),
                        ),
                      ),
                    ),
                    Positioned(
                      left: c.maxWidth * fStart,
                      top: 0,
                      bottom: 0,
                      width: (c.maxWidth * fLen).clamp(2.0, c.maxWidth),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: BorderRadius.circular(kRadiusXs),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            width: 62,
            child: Text(
              right,
              textAlign: TextAlign.right,
              style: small?.copyWith(
                fontFamily: _mono,
                fontWeight: hop.slowest ? FontWeight.w800 : FontWeight.w400,
                color: hop.slowest ? m3.warning : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Tools, entries, connection
// -----------------------------------------------------------------------------

class _ToolsView extends StatelessWidget {
  const _ToolsView({required this.turn, required this.onCopy});

  final DebugTurn? turn;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final MaterialYouTokens m3 = theme.m3;
    final List<DebugToolSpan> tools = turn?.tools ?? const <DebugToolSpan>[];
    if (tools.isEmpty) return const _Muted('No tool calls in this turn.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final DebugToolSpan s in tools)
          StateSurface(
            borderRadius: BorderRadius.circular(kRadiusXs),
            onTap: () => onCopy(
              '${s.name} ${s.args ?? ''} '
              '${s.running ? 'running' : (s.failed ? 'error' : 'ok')} '
              '${s.duration?.inMilliseconds ?? '-'} ms '
              '${s.resultPreview ?? ''}',
            ),
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: s.running
                          ? cs.primary
                          : s.failed
                          ? cs.error
                          : m3.success,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (s.args != null && (s.args ?? '').isNotEmpty)
                        Text(
                          s.args ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: _mono,
                            fontSize: 11,
                            color: m3.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                Text(
                  s.running
                      ? 'running'
                      : '${s.duration?.inMilliseconds ?? '-'} ms',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: _mono,
                    color: s.failed ? cs.error : null,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _EntryList extends StatelessWidget {
  const _EntryList({
    required this.entries,
    required this.empty,
    required this.max,
    required this.onCopy,
  });

  final List<DebugEntry> entries;
  final String empty;
  final int max;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final MaterialYouTokens m3 = theme.m3;
    if (entries.isEmpty) return _Muted(empty);
    final TextStyle? mono = theme.textTheme.bodySmall?.copyWith(
      fontFamily: _mono,
      fontSize: 11,
      height: 1.25,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final DebugEntry e in entries.take(max))
          StateSurface(
            key: ValueKey<int>(e.seq),
            borderRadius: BorderRadius.circular(kRadiusXs),
            onTap: () => onCopy(e.toLine()),
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${formatClock(e.at)} ',
                    style: mono?.copyWith(color: m3.onSurfaceVariant),
                  ),
                  TextSpan(
                    text: e.label,
                    style: mono?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: switch (e.level) {
                        DebugLevel.error => cs.error,
                        DebugLevel.warn => m3.warning,
                        DebugLevel.info => null,
                      },
                    ),
                  ),
                  if (e.detail != null)
                    TextSpan(
                      text: '  ${e.detail}',
                      style: mono?.copyWith(color: m3.onSurfaceVariant),
                    ),
                ],
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        if (entries.length > max)
          _Muted('${entries.length - max} older lines hidden'),
      ],
    );
  }
}

class _ConnectionView extends StatelessWidget {
  const _ConnectionView({required this.trace});

  final DebugTrace trace;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final MaterialYouTokens m3 = theme.m3;
    Color colorOf(String state) => switch (state) {
      'ready' || 'paired' => m3.success,
      'lost' || 'failed' || 'error' || 'closed' => cs.error,
      'unknown' || 'none' || 'idle' => m3.onSurfaceVariant,
      _ when state.startsWith('n/a') => m3.onSurfaceVariant,
      _ => m3.warning,
    };
    String since(DateTime? at) => at == null ? '' : ' since ${formatClock(at)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _KeyValue(
          'socket',
          '${trace.multiplexState}${since(trace.multiplexSince)}'
              '${trace.multiplexDetail == null ? '' : ' · ${trace.multiplexDetail}'}',
          strong: true,
          color: colorOf(trace.multiplexState),
        ),
        _KeyValue(
          'relay',
          '${trace.relayState}${since(trace.relaySince)}'
              '${trace.relayDetail == null ? '' : ' · ${trace.relayDetail}'}',
          strong: true,
          color: colorOf(trace.relayState),
        ),
        _KeyValue('reconnects', '${trace.reconnects}'),
      ],
    );
  }
}
