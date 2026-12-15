// lib/features/settings/diagnostics/debug_panel_host.dart
//
// Places the debug panel next to the app shell (docs/FEATURES.md, "Debug
// panel"). Off: the shell as it is, nothing else. On, in a window at least
// [DebugPanelHost.dockBreakpoint] wide: the shell moves left and the panel
// is docked on the right. Narrower (a small window, a phone): a small tab at
// the right edge opens the panel over the shell.
//
// The shell sits under one [GlobalKey], so turning the panel on or off, or
// resizing across the breakpoint, moves it without rebuilding its state.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/constants.dart';
import 'package:chuk_chat/core/diagnostics/debug_trace_service.dart';
import 'package:chuk_chat/shared/components/components.dart';
import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/features/settings/diagnostics/debug_panel.dart';
import 'package:chuk_chat/shared/icons/icon_map.dart';

class DebugPanelHost extends StatefulWidget {
  const DebugPanelHost({super.key, required this.child, this.trace});

  /// From this window width on the panel is docked.
  static const double dockBreakpoint = 1400;

  /// The docked panel's width.
  static const double panelWidth = 420;

  final Widget child;

  /// Tests pass their own bus; the app uses [DebugTrace.instance].
  final DebugTrace? trace;

  @override
  State<DebugPanelHost> createState() => _DebugPanelHostState();
}

class _DebugPanelHostState extends State<DebugPanelHost> {
  final GlobalKey _shellKey = GlobalKey(debugLabel: 'debug-panel-shell');
  bool _hiddenWide = false;
  bool _overlayOpen = false;

  DebugTrace get _trace => widget.trace ?? DebugTrace.instance;

  @override
  void initState() {
    super.initState();
    if (widget.trace == null) DebugTrace.instance.restore();
  }

  @override
  Widget build(BuildContext context) {
    final Widget shell = KeyedSubtree(key: _shellKey, child: widget.child);
    return ValueListenableBuilder<bool>(
      valueListenable: _trace.enabled,
      child: shell,
      builder: (context, on, shell) {
        final Widget body = shell ?? const SizedBox.shrink();
        if (!on) return body;
        return LayoutBuilder(
          builder: (context, c) => _layout(context, c, body),
        );
      },
    );
  }

  Widget _layout(BuildContext context, BoxConstraints c, Widget shell) {
    final double w = c.maxWidth;
    final bool wide = w >= DebugPanelHost.dockBreakpoint;
    if (wide && !_hiddenWide) {
      final MediaQueryData mq = MediaQuery.of(context);
      final double shellWidth = w - DebugPanelHost.panelWidth - 1;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: shellWidth,
            // The shell lays out by the window size it reads; give it its
            // own share, so its breakpoints see the width it really has.
            child: MediaQuery(
              data: mq.copyWith(size: Size(shellWidth, mq.size.height)),
              child: shell,
            ),
          ),
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: Theme.of(context).m3.outlineVariant,
          ),
          SizedBox(
            width: DebugPanelHost.panelWidth,
            child: DebugPanel(
              trace: widget.trace,
              onClose: () => setState(() => _hiddenWide = true),
            ),
          ),
        ],
      );
    }
    final bool open = wide ? false : _overlayOpen;
    final double overlayWidth = math.min(DebugPanelHost.panelWidth, w - 24);
    return Stack(
      children: [
        Positioned.fill(child: shell),
        if (open)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: overlayWidth,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: Theme.of(context).m3.outlineVariant),
                ),
              ),
              child: SafeArea(
                left: false,
                child: DebugPanel(
                  trace: widget.trace,
                  onClose: () => setState(() => _overlayOpen = false),
                ),
              ),
            ),
          )
        else
          Positioned(
            right: 0,
            top: c.maxHeight * 0.42,
            child: _EdgeTab(
              onTap: () => setState(() {
                if (wide) {
                  _hiddenWide = false;
                } else {
                  _overlayOpen = true;
                }
              }),
            ),
          ),
      ],
    );
  }
}

/// The small tab at the right edge that brings the panel back.
class _EdgeTab extends StatelessWidget {
  const _EdgeTab({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final MaterialYouTokens m3 = Theme.of(context).m3;
    return Tooltip(
      message: 'Debug panel',
      child: Material(
        type: MaterialType.transparency,
        child: StateSurface(
          key: const ValueKey<String>('debug-panel-edge-tab'),
          borderRadius: const BorderRadius.horizontal(
            left: Radius.circular(kRadiusMd),
          ),
          color: m3.surfaceContainerHigh,
          onTap: onTap,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
          child: AppIcon(
            Icons.bug_report_outlined,
            size: 18,
            color: m3.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
