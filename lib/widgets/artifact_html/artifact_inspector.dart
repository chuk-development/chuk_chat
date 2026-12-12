import 'package:flutter/material.dart';

import 'package:chuk_chat/ui/expressive/motion.dart';
import 'package:chuk_chat/widgets/artifact_html/artifact_preview_controller.dart';
import 'package:chuk_chat/widgets/icons/huge_icon.dart';

/// Keep the action outside the viewport. A native GTK view is painted
/// above Flutter overlays, including menus and floating buttons.
class ArtifactInspector extends StatefulWidget {
  const ArtifactInspector({
    super.key,
    required this.controller,
    required this.onElementSelected,
    required Widget this.child,
  });

  final ArtifactPreviewController controller;
  final ValueChanged<ArtifactElement> onElementSelected;
  final Widget? child;

  const ArtifactInspector.button({
    super.key,
    required this.controller,
    required this.onElementSelected,
  }) : child = null;

  @override
  State<ArtifactInspector> createState() => _ArtifactInspectorState();
}

class _ArtifactInspectorState extends State<ArtifactInspector> {
  Object? _selection;
  String? _selector;

  @override
  void didUpdateWidget(ArtifactInspector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (_selection != null) oldWidget.controller.cancelPick();
      _selection = null;
      _selector = null;
    }
  }

  @override
  void dispose() {
    if (_selection != null) widget.controller.cancelPick();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_selection != null) {
      widget.controller.cancelPick();
      setState(() => _selection = null);
      return;
    }
    final selection = Object();
    setState(() {
      _selection = selection;
      _selector = null;
    });
    final element = await widget.controller.pick();
    if (!mounted || _selection != selection) return;
    setState(() {
      _selection = null;
      _selector = element?.selector;
    });
    if (element != null &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      widget.onElementSelected(element);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bool picking = _selection != null;
    final (label, hint) = switch (Localizations.localeOf(context)
        .languageCode) {
      'de' => ('Element auswählen', 'Auf ein Element tippen'),
      'es' => ('Elegir elemento', 'Toca un elemento'),
      'pt' => ('Selecionar elemento', 'Toque em um elemento'),
      'fr' => ('Choisir un élément', 'Touchez un élément'),
      _ => ('Select element', 'Tap an element on the page'),
    };
    final button = TooltipTheme(
      data: TooltipTheme.of(context).copyWith(preferBelow: false),
      child: ExpressiveIconButton(
        hugeIcon: picking ? HugeIcons.cancel01 : HugeIcons.cursor01,
        size: 36,
        color: picking ? theme.colorScheme.primary : null,
        onColor: picking ? theme.colorScheme.onPrimary : null,
        onTap: _toggle,
        tooltip: picking
            ? MaterialLocalizations.of(context).cancelButtonLabel
            : label,
      ),
    );
    final child = widget.child;
    if (child == null) return button;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              button,
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  picking ? hint : (_selector ?? label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium,
                ),
              ),
            ],
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
