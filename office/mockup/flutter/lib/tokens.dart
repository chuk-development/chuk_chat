import 'package:flutter/widgets.dart';

/// Design contract: office/mockup/DESIGN.md, section "Tokens".
/// Values copied from office/mockup/web/src/index.css.
class Pal {
  const Pal({
    required this.dark,
    required this.background,
    required this.foreground,
    required this.muted,
    required this.mutedForeground,
    required this.border,
    required this.primary,
    required this.primaryForeground,
    required this.accent,
    required this.canvas,
    required this.ring,
  });

  final bool dark;
  final Color background;
  final Color foreground;
  final Color muted;
  final Color mutedForeground;
  final Color border;
  final Color primary;
  final Color primaryForeground;
  final Color accent;
  final Color canvas;
  final Color ring;

  Color get input => border;

  /// `dark:bg-input/30` used by inputs, selects and outline buttons.
  Color get inputBg =>
      dark ? border.withValues(alpha: 0.3) : const Color(0x00000000);

  /// Outline buttons: `bg-background`, dark `bg-input/30`.
  Color get outlineBg => dark
      ? Color.alphaBlend(border.withValues(alpha: 0.3), background)
      : background;

  static const light = Pal(
    dark: false,
    background: Color(0xFFFFFFFF),
    foreground: Color(0xFF09090B),
    muted: Color(0xFFF4F4F5),
    mutedForeground: Color(0xFF71717A),
    border: Color(0xFFE4E4E7),
    primary: Color(0xFF18181B),
    primaryForeground: Color(0xFFFAFAFA),
    accent: Color(0xFFF4F4F5),
    canvas: Color(0xFFF4F4F5),
    ring: Color(0xFFA1A1AA),
  );

  static const darkPal = Pal(
    dark: true,
    background: Color(0xFF09090B),
    foreground: Color(0xFFFAFAFA),
    muted: Color(0xFF27272A),
    mutedForeground: Color(0xFFA1A1AA),
    border: Color(0xFF27272A),
    primary: Color(0xFFFAFAFA),
    primaryForeground: Color(0xFF18181B),
    accent: Color(0xFF27272A),
    canvas: Color(0xFF18181B),
    ring: Color(0xFF52525B),
  );
}

/// The document stays white in both themes, like Office.
class PageColors {
  static const page = Color(0xFFFFFFFF);
  static const foreground = Color(0xFF09090B);
  static const muted = Color(0xFF71717A);
  static const border = Color(0xFFE4E4E7);
  static const subtle = Color(0xFFF4F4F5);
}

const kRed = Color(0xFFDC2626);
const kGreen = Color(0xFF16A34A);
const kGreenText = Color(0xFF15803D);

/// Theme + type accent, handed down the tree.
class Office extends InheritedWidget {
  const Office({
    super.key,
    required this.pal,
    required this.accent,
    required super.child,
  });

  final Pal pal;
  final Color accent;

  static Office of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Office>()!;

  @override
  bool updateShouldNotify(Office oldWidget) =>
      pal != oldWidget.pal || accent != oldWidget.accent;
}

extension OfficeX on BuildContext {
  Pal get pal => Office.of(this).pal;
  Color get accent => Office.of(this).accent;
}

const kSans = 'packages/shadcn_ui/Geist';
const kMono = 'packages/shadcn_ui/GeistMono';

/// Text style with CSS-like line height (half-leading on both sides) and an
/// explicit `wght` axis, since both fonts are variable fonts.
TextStyle ts(
  double size, {
  double? lh,
  int weight = 400,
  Color? color,
  bool mono = false,
  double letterSpacing = 0,
  bool italic = false,
}) {
  final lineHeight = lh ?? size * 1.5;
  return TextStyle(
    fontFamily: mono ? kMono : kSans,
    fontSize: size,
    height: lineHeight / size,
    leadingDistribution: TextLeadingDistribution.even,
    fontWeight: FontWeight.values[(weight ~/ 100).clamp(1, 9) - 1],
    fontVariations: [FontVariation('wght', weight.toDouble())],
    color: color,
    letterSpacing: letterSpacing,
    fontStyle: italic ? FontStyle.italic : FontStyle.normal,
  );
}

/// Tailwind `text-xs`: 12px / 16px.
TextStyle xs({int weight = 400, Color? color, bool mono = false}) =>
    ts(12, lh: 16, weight: weight, color: color, mono: mono);

/// shadcn `shadow-sm`.
const kShadowSm = [
  BoxShadow(color: Color(0x1A000000), offset: Offset(0, 1), blurRadius: 3),
  BoxShadow(
    color: Color(0x1A000000),
    offset: Offset(0, 1),
    blurRadius: 2,
    spreadRadius: -1,
  ),
];

/// shadcn `shadow-xs`.
const kShadowXs = [
  BoxShadow(color: Color(0x0D000000), offset: Offset(0, 1), blurRadius: 2),
];

/// shadcn `shadow-md` (popovers).
const kShadowMd = [
  BoxShadow(
    color: Color(0x1A000000),
    offset: Offset(0, 4),
    blurRadius: 6,
    spreadRadius: -1,
  ),
  BoxShadow(
    color: Color(0x1A000000),
    offset: Offset(0, 2),
    blurRadius: 4,
    spreadRadius: -2,
  ),
];
