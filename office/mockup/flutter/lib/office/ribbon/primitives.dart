import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../tokens.dart';
import '../common.dart';

/*
 * Ribbon body: 92px high (1px bottom border), padding 6px 8px. Each group
 * is a 64px control area, a 2px gap and a 14px group label.
 */

class RibbonBody extends StatelessWidget {
  const RibbonBody({super.key, required this.groups});

  final List<Widget> groups;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      height: 92,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: pal.border)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      clipBehavior: Clip.hardEdge,
      child: OverflowBox(
        alignment: Alignment.topLeft,
        maxHeight: 80,
        maxWidth: double.infinity,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < groups.length; i++) ...[
              if (i > 0) const VLine(height: 64, margin: 6),
              groups[i],
            ],
          ],
        ),
      ),
    );
  }
}

class RibbonGroup extends StatelessWidget {
  const RibbonGroup({
    super.key,
    required this.label,
    required this.children,
    this.gap = 4,
  });

  final String label;
  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 64,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) SizedBox(width: gap),
                  children[i],
                ],
              ],
            ),
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 14,
            child: Text(
              label,
              softWrap: false,
              style: ts(11, lh: 14, color: context.pal.mutedForeground),
            ),
          ),
        ],
      ),
    );
  }
}

/// Two stacked rows of 28px controls (60px incl. 4px gap).
class Rows extends StatelessWidget {
  const Rows({super.key, required this.children, this.start = false});

  final List<Widget> children;

  /// `items-start` instead of stretch.
  final bool start;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          children[i],
        ],
      ],
    ),
  );
}

/// A row of controls with a 2px gap.
class RRow extends StatelessWidget {
  const RRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const SizedBox(width: 2),
        children[i],
      ],
    ],
  );
}

/// The `<span className="w-1" />` spacer inside a row (4px + the row gaps).
const rowSpacer = SizedBox(width: 4);

/// Three stacked compact rows (3 x 20px + 2 x 2px gaps = 64px).
class Stack3 extends StatelessWidget {
  const Stack3({super.key, required this.children, this.start = false});

  final List<Widget> children;
  final bool start;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 2),
          children[i],
        ],
      ],
    ),
  );
}

/// Large button: icon 20px above, 12px label below (max 2 lines).
class LargeButton extends StatelessWidget {
  const LargeButton({
    super.key,
    required this.icon,
    required this.label,
    this.tooltip,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final String? tooltip;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Tip(
      label: tooltip ?? label.replaceAll('\n', ' '),
      child: Hover(
        onTap: () {},
        builder: (context, hovered) => Container(
          height: 60,
          constraints: const BoxConstraints(minWidth: 56),
          padding: const EdgeInsets.only(left: 6, right: 6, top: 8),
          decoration: BoxDecoration(
            color: active || hovered ? pal.accent : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Ico(icon, size: 20, stroke: 1.6, color: pal.foreground),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: ts(12, lh: 14, color: pal.foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small icon button, 28x28 (or 28x20 when compact, for 3-row stacks).
class SmallIcon extends StatelessWidget {
  const SmallIcon({
    super.key,
    required this.icon,
    required this.label,
    this.active = false,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (!compact) return IconBtn(icon, label: label, active: active);
    final pal = context.pal;
    return Tip(
      label: label,
      child: Hover(
        onTap: () {},
        builder: (context, hovered) => Container(
          width: 28,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: hovered ? pal.accent : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Ico(icon, size: 16, color: pal.foreground),
        ),
      ),
    );
  }
}

/// Small labeled button: 28px high (20px when compact), icon 16px + 12px label.
class SmallLabeled extends StatelessWidget {
  const SmallLabeled({
    super.key,
    required this.icon,
    required this.label,
    this.compact = false,
    this.chevron = false,
  });

  final IconData icon;
  final String label;
  final bool compact;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Hover(
      onTap: () {},
      builder: (context, hovered) => Container(
        height: compact ? 20 : 28,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: hovered ? pal.accent : null,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Ico(icon, size: 16, color: pal.foreground),
            const SizedBox(width: 6),
            Text(label, softWrap: false, style: xs(color: pal.foreground)),
            if (chevron) ...[
              const SizedBox(width: 6),
              SizedBox.square(
                dimension: 10,
                child: CustomPaint(painter: _ChevronTiny(pal.mutedForeground)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// `<path d="M2.5 4 5 6.5 7.5 4" />` in a 10x10 box, stroke 1.25.
class _ChevronTiny extends CustomPainter {
  _ChevronTiny(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(2.5, 4)
        ..lineTo(5, 6.5)
        ..lineTo(7.5, 4),
      p,
    );
  }

  @override
  bool shouldRepaint(_ChevronTiny old) => old.color != color;
}

/// Icon with a 3px color bar under it (font color, highlight).
class ColorIcon extends StatelessWidget {
  const ColorIcon({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Tip(
      label: label,
      child: Hover(
        onTap: () {},
        builder: (context, hovered) => Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: hovered ? pal.accent : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Ico(icon, size: 16, color: pal.foreground),
              const SizedBox(height: 1),
              Container(
                width: 16,
                height: 3,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// shadcn Select, 28px high, 12px text.
class RibbonSelect extends StatelessWidget {
  const RibbonSelect({
    super.key,
    required this.value,
    required this.options,
    required this.width,
    required this.label,
    this.height = 28,
    this.fontSize = 12,
    this.padX = 8,
    this.chevron = 14,
    this.borderless = false,
    this.gap = 8,
  });

  final String value;
  final List<String> options;
  final double width;
  final String label;
  final double height;
  final double fontSize;
  final double padX;
  final double chevron;
  final bool borderless;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final style = ts(
      fontSize,
      lh: fontSize == 12 ? 16 : 20,
      color: pal.foreground,
    );
    final inner = borderless ? width : width - 2;
    return ShadSelect<String>(
      initialValue: value,
      minWidth: width == 0 ? 0 : inner,
      maxWidth: width == 0 ? double.infinity : inner,
      padding: EdgeInsets.symmetric(horizontal: padX),
      decoration: ShadDecoration(
        color: borderless ? null : (pal.dark ? pal.inputBg : null),
        border: borderless
            ? ShadBorder.none
            : ShadBorder.all(
                color: pal.border,
                radius: BorderRadius.circular(8),
                width: 1,
              ),
        focusedBorder: borderless
            ? ShadBorder.none
            : ShadBorder.all(
                color: pal.ring,
                radius: BorderRadius.circular(8),
                width: 1,
              ),
        disableSecondaryBorder: true,
      ),
      trailing: Padding(
        padding: EdgeInsets.only(left: gap),
        child: Ico(
          LucideIcons.chevronDown,
          size: chevron,
          stroke: 2,
          color: pal.mutedForeground.withValues(alpha: 0.5),
        ),
      ),
      selectedOptionBuilder: (context, v) => SizedBox(
        height: borderless ? height : height - 2,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            v,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: style,
          ),
        ),
      ),
      options: [
        for (final o in options)
          ShadOption<String>(
            value: o,
            child: Text(o, style: style),
          ),
      ],
    );
  }
}

/// Toggle group of icon buttons (single choice), 28x28 each, 2px gap.
/// Like the web (radix ToggleGroup in a ribbon row), the selected item
/// carries no background; only the plain `active` icon buttons do.
class IconToggleGroup extends StatefulWidget {
  const IconToggleGroup({super.key, required this.items, required this.value});

  final List<(IconData, String, String)> items;
  final String value;

  @override
  State<IconToggleGroup> createState() => _IconToggleGroupState();
}

class _IconToggleGroupState extends State<IconToggleGroup> {
  late String value = widget.value;

  @override
  Widget build(BuildContext context) => RRow(
    children: [
      for (final (icon, label, v) in widget.items)
        IconBtn(icon, label: label, onTap: () => setState(() => value = v)),
    ],
  );
}
