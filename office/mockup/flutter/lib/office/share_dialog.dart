import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../tokens.dart';
import 'common.dart';

const _levels = ['Kann lesen', 'Kann kommentieren', 'Kann bearbeiten'];

class ShareDialog extends StatelessWidget {
  const ShareDialog({super.key, required this.docName});

  final String docName;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final t13 = ts(13, lh: 20, color: pal.foreground);
    final t13m = ts(13, lh: 20, weight: 500, color: pal.foreground);
    final mutedXs = xs(color: pal.mutedForeground);

    Widget person(String initials, String name, String mail, Widget trailing) =>
        Row(
          children: [
            PersonAvatar(initials, size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: t13m),
                  Text(mail, style: mutedXs),
                ],
              ),
            ),
            const SizedBox(width: 12),
            trailing,
          ],
        );

    return ShadDialog(
      radius: BorderRadius.circular(12),
      padding: const EdgeInsets.all(24),
      gap: 6,
      constraints: const BoxConstraints(maxWidth: 480, minWidth: 480),
      backgroundColor: pal.background,
      border: Border.all(color: pal.border),
      shadows: kShadowSm,
      closeIconPosition: const ShadPosition(top: 16, right: 16),
      closeIcon: Hover(
        onTap: () => Navigator.of(context).pop(),
        builder: (context, hovered) => Ico(
          LucideIcons.x,
          size: 16,
          stroke: 2,
          color: pal.foreground.withValues(alpha: hovered ? 1 : 0.7),
        ),
      ),
      title: Text(
        '„$docName“ teilen',
        style: ts(16, lh: 24, weight: 600, color: pal.foreground),
      ),
      titleTextAlign: TextAlign.left,
      descriptionTextAlign: TextAlign.left,
      description: Text(
        'Nur Personen mit dem Link und dem Schlüssel können das Dokument öffnen. Unser Server sieht den Inhalt nie.',
        style: ts(13, lh: 20, color: pal.mutedForeground),
      ),
      child: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _Field(placeholder: 'Namen oder E-Mail hinzufügen'),
                ),
                const SizedBox(width: 8),
                const Btn('Einladen', height: 36, padX: 16),
              ],
            ),
            const SizedBox(height: 20),
            Text('Personen mit Zugriff', style: mutedXs),
            const SizedBox(height: 8),
            person(
              'DU',
              'Du',
              'du@beispiel.de',
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Text(
                  'Besitzer',
                  style: ts(13, color: pal.mutedForeground),
                ),
              ),
            ),
            const SizedBox(height: 8),
            person(
              'AB',
              'Anna Berg',
              'anna.berg@muster.de',
              const _Access('Kann bearbeiten'),
            ),
            const SizedBox(height: 20),
            Container(height: 1, color: pal.border),
            const SizedBox(height: 20),
            Text('Link', style: t13m),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _Field(
                    value: 'docs.chuk.chat/d/8f3k2q#k=••••••',
                    mono: true,
                  ),
                ),
                const SizedBox(width: 8),
                const Btn(
                  'Kopieren',
                  outline: true,
                  height: 36,
                  padX: 12,
                  icon: LucideIcons.copy,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Jeder mit dem Link', style: t13),
                const _Access('Kann lesen'),
              ],
            ),
            const SizedBox(height: 12 + 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Passwort verlangen', style: t13m),
                      const SizedBox(height: 2),
                      Text(
                        'Der Schlüssel wird mit dem Passwort geschützt.',
                        style: mutedXs,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: _Switch(initial: true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _Field(
              value: 'geheim-2027',
              obscure: true,
              trailing: const IconBtn(
                LucideIcons.eye,
                label: 'Passwort anzeigen',
              ),
            ),
            const SizedBox(height: 12 + 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Ablaufdatum', style: t13m),
                const _Switch(initial: false),
              ],
            ),
            const SizedBox(height: 20 + 4),
            Row(
              children: [
                Ico(LucideIcons.lock, size: 14, color: pal.mutedForeground),
                const SizedBox(width: 6),
                Text('Ende-zu-Ende verschlüsselt', style: mutedXs),
                const Spacer(),
                Btn(
                  'Fertig',
                  height: 36,
                  padX: 16,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// shadcn Input, 36px high, 13px text (12px mono for the link).
class _Field extends StatelessWidget {
  const _Field({
    this.placeholder,
    this.value,
    this.mono = false,
    this.obscure = false,
    this.trailing,
  });

  final String? placeholder;
  final String? value;
  final bool mono;
  final bool obscure;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final style = mono
        ? xs(mono: true, color: pal.foreground)
        : ts(13, lh: 20, color: pal.foreground);
    return SizedBox(
      height: 36,
      child: ShadInput(
        initialValue: value,
        readOnly: value != null && !obscure,
        obscureText: obscure,
        obscuringCharacter: '•',
        placeholder: placeholder == null
            ? null
            : Text(
                placeholder!,
                style: ts(13, lh: 20, color: pal.mutedForeground),
              ),
        style: style,
        padding: EdgeInsets.fromLTRB(
          12,
          trailing != null ? 3 : (mono ? 9 : 7),
          trailing == null ? 12 : 4,
          trailing != null ? 3 : (mono ? 9 : 7),
        ),
        crossAxisAlignment: CrossAxisAlignment.center,
        constraints: const BoxConstraints.tightFor(height: 36),
        decoration: ShadDecoration(
          color: pal.dark
              ? Color.alphaBlend(pal.inputBg, pal.background)
              : pal.background,
          border: ShadBorder.all(
            color: pal.border,
            radius: BorderRadius.circular(8),
            width: 1,
          ),
          focusedBorder: ShadBorder.all(
            color: pal.ring,
            radius: BorderRadius.circular(8),
            width: 1,
          ),
          disableSecondaryBorder: true,
          shadows: kShadowXs,
        ),
        trailing: trailing,
      ),
    );
  }
}

class _Access extends StatelessWidget {
  const _Access(this.value);

  final String value;

  @override
  Widget build(BuildContext context) {
    // SelectTrigger size sm: h-8, px-3, 13px text, 16px chevron.
    return RibbonSelectLike(value: value);
  }
}

/// The share dialog's access select (shadcn Select, 150 x 32).
class RibbonSelectLike extends StatelessWidget {
  const RibbonSelectLike({super.key, required this.value});

  final String value;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final style = ts(13, lh: 20, color: pal.foreground);
    return ShadSelect<String>(
      initialValue: value,
      minWidth: 148,
      maxWidth: 148,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: ShadDecoration(
        color: pal.inputBg,
        border: ShadBorder.all(
          color: pal.border,
          radius: BorderRadius.circular(8),
          width: 1,
        ),
        focusedBorder: ShadBorder.all(
          color: pal.ring,
          radius: BorderRadius.circular(8),
          width: 1,
        ),
        disableSecondaryBorder: true,
      ),
      trailing: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Ico(
          LucideIcons.chevronDown,
          size: 16,
          stroke: 2,
          color: pal.mutedForeground.withValues(alpha: 0.5),
        ),
      ),
      selectedOptionBuilder: (context, v) => SizedBox(
        height: 30,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(v, style: style),
        ),
      ),
      options: [
        for (final o in _levels)
          ShadOption<String>(
            value: o,
            child: Text(o, style: style),
          ),
      ],
    );
  }
}

/// shadcn Switch: 32 x 18.4, thumb 16.
class _Switch extends StatefulWidget {
  const _Switch({required this.initial});

  final bool initial;

  @override
  State<_Switch> createState() => _SwitchState();
}

class _SwitchState extends State<_Switch> {
  late bool value = widget.initial;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return ShadSwitch(
      value: value,
      onChanged: (v) => setState(() => value = v),
      width: 32,
      height: 18.4,
      margin: 1,
      checkedTrackColor: pal.primary,
      uncheckedTrackColor: pal.dark
          ? pal.border.withValues(alpha: 0.8)
          : pal.border,
      thumbColor: pal.dark
          ? (value ? pal.primaryForeground : pal.foreground)
          : pal.background,
      duration: Duration.zero,
      decoration: const ShadDecoration(
        disableSecondaryBorder: true,
        shadows: kShadowXs,
      ),
    );
  }
}
