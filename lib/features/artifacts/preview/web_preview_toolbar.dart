// lib/features/artifacts/preview/web_preview_toolbar.dart
//
// The one toolbar row of a site tab in the preview deck (CHAT-296): back,
// forward and reload, the address field, then the picker, "open in
// browser" and close. The tab strip above already names the page, so there
// is no title row and no second address row.

import 'package:flutter/material.dart';

import 'package:chuk_chat/shared/theme/theme_extensions.dart';
import 'package:chuk_chat/shared/icons/huge_icon.dart';
import 'package:chuk_chat/features/artifacts/preview/preview_toolbar_button.dart';

/// Below this width the address field moves under the buttons.
const double kWebPreviewToolbarSplitWidth = 440;

class WebPreviewToolbar extends StatelessWidget {
  const WebPreviewToolbar({
    super.key,
    required this.address,
    required this.focusNode,
    required this.onSubmitted,
    required this.onClose,
    this.showAddress = true,
    this.autofocus = false,
    this.invalid = false,
    this.navigation = false,
    this.onBack,
    this.onForward,
    this.onReload,
    this.picker,
    this.onExternal,
  });

  final TextEditingController address;
  final FocusNode focusNode;

  /// Enter in the address field.
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClose;

  /// False while an agent request waits to open: only close is shown.
  final bool showAddress;
  final bool autofocus;

  /// The typed address is not an HTTP or HTTPS address.
  final bool invalid;

  /// Show back, forward and reload (a page is loaded).
  final bool navigation;
  final VoidCallback? onBack;
  final VoidCallback? onForward;
  final VoidCallback? onReload;

  /// The element picker toggle, if the page supports it.
  final Widget? picker;
  final VoidCallback? onExternal;

  static const Key addressKey = ValueKey('web-preview-address');

  @override
  Widget build(BuildContext context) {
    final de = Localizations.localeOf(context).languageCode == 'de';
    final theme = Theme.of(context);
    final nav = <Widget>[
      if (navigation) ...[
        PreviewToolbarButton(
          icon: HugeIcons.arrowLeft02,
          tooltip: de ? 'Zurück' : 'Back',
          onPressed: onBack,
        ),
        PreviewToolbarButton(
          icon: HugeIcons.arrowRight01,
          tooltip: de ? 'Vor' : 'Forward',
          onPressed: onForward,
        ),
        PreviewToolbarButton(
          icon: HugeIcons.refresh,
          tooltip: de ? 'Neu laden' : 'Reload',
          onPressed: onReload,
        ),
      ],
    ];
    final actions = <Widget>[
      ?picker,
      if (onExternal != null)
        PreviewToolbarButton(
          icon: HugeIcons.linkSquare02,
          tooltip: de ? 'Im Browser öffnen' : 'Open in browser',
          onPressed: onExternal,
        ),
      PreviewToolbarButton(
        icon: HugeIcons.cancel01,
        tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
        onPressed: onClose,
      ),
    ];
    final field = showAddress
        ? TextField(
            key: addressKey,
            controller: address,
            focusNode: focusNode,
            autofocus: autofocus,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onSubmitted: onSubmitted,
            onTap: () => address.selection = TextSelection(
              baseOffset: 0,
              extentOffset: address.text.length,
            ),
            style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              hintText: de
                  ? 'Webadresse oder localhost:3000'
                  : 'Web address or localhost:3000',
              errorText: invalid
                  ? (de
                        ? 'HTTP- oder HTTPS-Adresse eingeben'
                        : 'Enter an HTTP or HTTPS address')
                  : null,
              filled: true,
              fillColor: theme.colorScheme.onSurface.withValues(alpha: .05),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
            ),
          )
        : null;
    // Tooltips open upwards: below the bar the native page would cover them.
    return TooltipTheme(
      data: TooltipTheme.of(context).copyWith(preferBelow: false),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: theme.resolvedIconColor.withValues(alpha: 0.12),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: LayoutBuilder(
            builder: (_, size) {
              if (field == null) {
                return Row(children: [const Spacer(), ...actions]);
              }
              if (size.maxWidth < kWebPreviewToolbarSplitWidth) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(children: [...nav, const Spacer(), ...actions]),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
                      child: field,
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  ...nav,
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: field,
                    ),
                  ),
                  ...actions,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
