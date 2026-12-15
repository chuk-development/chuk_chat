// lib/features/chat/messages/answer_blocks/visual_answer_blocks.dart
//
// Part of markdown_message.dart: the visual answer modules — `::: bars`,
// `::: kpi`, `::: tiles`, `::: cards` and `::: ask`. The parse
// half lives in `lib/features/chat/messages/answer_blocks/answer_blocks_parser.dart`; the look follows the
// KI-Chat building-block design (soft accent-tinted module cards, flat fills,
// hairlines — no glow and no coloured shadow, docs/DESIGN.md §8). Like the
// static blocks in answer_blocks.dart, everything derives its colours from the
// surrounding message, so the modules read correctly in either theme.

part of '../markdown/markdown_message.dart';

// ---------------------------------------------------------------------------
// shared pieces

/// Icon aliases a model may write in a block (`| droplet`, `| wind`, ...).
/// One alias per idea; anything unmapped renders without an icon rather than
/// with a wrong one.
const Map<String, HugeIconData> _kBlockIcons = <String, HugeIconData>{
  'droplet': HugeIcons.droplet,
  'water': HugeIcons.droplet,
  'tropfen': HugeIcons.droplet,
  'wind': HugeIcons.fastWind,
  'temperature': HugeIcons.temperature,
  'temp': HugeIcons.temperature,
  'thermometer': HugeIcons.temperature,
  'sun': HugeIcons.sun01,
  'sonne': HugeIcons.sun01,
  'cloud': HugeIcons.cloud,
  'wolke': HugeIcons.cloud,
  'rain': HugeIcons.cloudLittleRain,
  'regen': HugeIcons.cloudLittleRain,
  'shower': HugeIcons.cloudAngledRain,
  'snow': HugeIcons.snow,
  'schnee': HugeIcons.snow,
  'storm': HugeIcons.cloudAngledZap,
  'gewitter': HugeIcons.cloudAngledZap,
  'partly': HugeIcons.sunCloud01,
  'fog': HugeIcons.cloudFog,
  'nebel': HugeIcons.cloudFog,
  'moon': HugeIcons.moon02,
  'mond': HugeIcons.moon02,
  'umbrella': HugeIcons.umbrella,
  'star': HugeIcons.star,
  'stern': HugeIcons.star,
  'heart': HugeIcons.favourite,
  'users': HugeIcons.userGroup,
  'user': HugeIcons.user02,
  'clock': HugeIcons.clock01,
  'uhr': HugeIcons.clock01,
  'time': HugeIcons.clock01,
  'calendar': HugeIcons.calendar01,
  'kalender': HugeIcons.calendar01,
  'battery': HugeIcons.batteryFull,
  'akku': HugeIcons.batteryFull,
  'cpu': HugeIcons.cpu,
  'chip': HugeIcons.cpu,
  'speed': HugeIcons.dashboardSpeed01,
  'gauge': HugeIcons.dashboardSpeed01,
  'euro': HugeIcons.euro,
  'dollar': HugeIcons.dollar01,
  'percent': HugeIcons.percent,
  'prozent': HugeIcons.percent,
  'download': HugeIcons.download01,
  'upload': HugeIcons.upload01,
  'shield': HugeIcons.shield01,
  'sicherheit': HugeIcons.shield01,
  'lock': HugeIcons.squareLock02,
  'check': HugeIcons.tick02,
  'fire': HugeIcons.fire,
  'feuer': HugeIcons.fire,
  'leaf': HugeIcons.leaf01,
  'mountain': HugeIcons.mountain,
  'berg': HugeIcons.mountain,
  'hotel': HugeIcons.hotel01,
  'bed': HugeIcons.bed,
  'cart': HugeIcons.shoppingCart01,
  'bag': HugeIcons.shoppingBag01,
  'truck': HugeIcons.deliveryTruck01,
  'plane': HugeIcons.airplane01,
  'flug': HugeIcons.airplane01,
  'train': HugeIcons.train01,
  'zug': HugeIcons.train01,
  'car': HugeIcons.car01,
  'auto': HugeIcons.car01,
  'bus': HugeIcons.bus01,
  'bike': HugeIcons.bicycle01,
  'boat': HugeIcons.boat,
  'wifi': HugeIcons.wifi01,
  'eye': HugeIcons.view,
  'pin': HugeIcons.mapPin,
  'ort': HugeIcons.mapPin,
  'location': HugeIcons.mapPin,
  'navigation': HugeIcons.navigation03,
  'compass': HugeIcons.compass01,
  'route': HugeIcons.route01,
  'flash': HugeIcons.flash,
  'bolt': HugeIcons.flash,
  'chart': HugeIcons.chartIncrease,
  'chart-up': HugeIcons.chartIncrease,
  'chart-down': HugeIcons.chartDecrease,
  'trend': HugeIcons.chartLineData01,
  'activity': HugeIcons.activity01,
  'pulse': HugeIcons.activity01,
  'timer': HugeIcons.timer01,
  'hourglass': HugeIcons.hourglass,
  'book': HugeIcons.bookOpen01,
  'buch': HugeIcons.bookOpen01,
  'school': HugeIcons.school,
  'work': HugeIcons.briefcase01,
  'home': HugeIcons.home01,
  'building': HugeIcons.building03,
  'hospital': HugeIcons.hospital01,
  'store': HugeIcons.store01,
  'coffee': HugeIcons.coffee01,
  'food': HugeIcons.restaurant01,
  'essen': HugeIcons.restaurant01,
  'pizza': HugeIcons.pizza01,
  'sunrise': HugeIcons.sunrise,
  'sunset': HugeIcons.sunset,
  'rocket': HugeIcons.rocket01,
  'target': HugeIcons.target01,
  'medal': HugeIcons.medal01,
  'crown': HugeIcons.crown,
  'gift': HugeIcons.gift,
  'wallet': HugeIcons.wallet01,
  'coins': HugeIcons.coins01,
  'piggy': HugeIcons.piggyBank,
  'card': HugeIcons.creditCard,
  'calculator': HugeIcons.calculator01,
  'ticket': HugeIcons.ticket01,
  'luggage': HugeIcons.luggage01,
  'tent': HugeIcons.tent,
  'fuel': HugeIcons.fuelStation,
  'parking': HugeIcons.parkingAreaSquare,
  'phone': HugeIcons.smartPhone01,
  'laptop': HugeIcons.laptop,
  'tv': HugeIcons.tv01,
  'camera': HugeIcons.camera01,
  'music': HugeIcons.musicNote01,
  'headphones': HugeIcons.headphones,
  'game': HugeIcons.gameController01,
  'fitness': HugeIcons.dumbbell01,
  'ball': HugeIcons.football,
  'tool': HugeIcons.wrench01,
  'bug': HugeIcons.bug01,
  'code': HugeIcons.sourceCode,
  'terminal': HugeIcons.terminal,
  'database': HugeIcons.database01,
  'server': HugeIcons.serverStack01,
  'rss': HugeIcons.rss,
  'news': HugeIcons.news,
  'art': HugeIcons.paintBrush01,
  'file': HugeIcons.fileText,
  'note': HugeIcons.note01,
  'key': HugeIcons.key01,
  'fingerprint': HugeIcons.fingerPrint,
  'brain': HugeIcons.aiBrain01,
  'ai': HugeIcons.aiBrain01,
  'ki': HugeIcons.aiBrain01,
  'sparkles': HugeIcons.sparkles,
  'robot': HugeIcons.robot01,
  'chat': HugeIcons.chatting01,
  'message': HugeIcons.message01,
  'mail': HugeIcons.mail01,
  'search': HugeIcons.search01,
  'suche': HugeIcons.search01,
  'filter': HugeIcons.filter,
  'layers': HugeIcons.layers01,
  'puzzle': HugeIcons.puzzle,
  'package': HugeIcons.package,
  'recycle': HugeIcons.recycle01,
  'plant': HugeIcons.plant01,
  'tree': HugeIcons.tree06,
  'flower': HugeIcons.flower,
  'cat': HugeIcons.cat,
  'baby': HugeIcons.baby01,
  'smile': HugeIcons.smile,
  'quote': HugeIcons.quoteDown,
  'idea': HugeIcons.idea01,
  'idea01': HugeIcons.idea01,
  'sound': HugeIcons.volumeHigh,
  'anc': HugeIcons.volumeMute01,
  'quiet': HugeIcons.volumeMute01,
  'mic': HugeIcons.mic01,
  'microphone': HugeIcons.mic01,
  'computer': HugeIcons.computer,
  'monitor': HugeIcons.computer,
  'wellness': HugeIcons.sparkles,
  'spa': HugeIcons.sparkles,
  'hike': HugeIcons.mountain,
  'wandern': HugeIcons.mountain,
  'bank': HugeIcons.bank,
  'help': HugeIcons.helpCircle,
  'info': HugeIcons.informationCircle,
  'warning': HugeIcons.alert02,
  'link': HugeIcons.link01,
  'flag': HugeIcons.flag01,
  'smoke': HugeIcons.cloudFog,
  'ruler': HugeIcons.ruler,
  'scale': HugeIcons.balanceScale,
  'tag': HugeIcons.tag01,
  'discount': HugeIcons.discount,
  'list': HugeIcons.checkList,
  'globe': HugeIcons.globe02,
  'video': HugeIcons.video01,
  'image': HugeIcons.image01,
};

HugeIconData? _blockIcon(String name) {
  final String key = name.trim().toLowerCase();
  if (key.isEmpty) return null;
  return _kBlockIcons[key] ?? _kBlockIcons[key.replaceAll('_', '-')];
}

/// The soft module card every visual block sits in.
class _ModuleCard extends StatelessWidget {
  const _ModuleCard({required this.s, required this.child, this.padding});

  final _AnswerBlockStyle s;
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: s.cardFill,
        borderRadius: BorderRadius.circular(20),
      ),
      child: child,
    );
  }
}

/// The small label chip above a module title (`tag: …`).
class _TagChip extends StatelessWidget {
  const _TagChip({required this.tag, required this.s});

  final String tag;
  final _AnswerBlockStyle s;

  @override
  Widget build(BuildContext context) {
    return SelectionContainer.disabled(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: s.tileFill,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          tag,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: s.accent,
            fontSize: s.baseFontSize * 0.84,
            fontWeight: FontWeight.w700,
            height: 1.25,
            fontFamily: s.fontFamily,
          ),
        ),
      ),
    );
  }
}

/// Title + optional tag, the shared head of a module card.
Widget _moduleHead(String tag, String title, _AnswerBlockStyle s) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: <Widget>[
      if (tag.isNotEmpty) ...<Widget>[
        _TagChip(tag: tag, s: s),
        const SizedBox(height: 10),
      ],
      if (title.isNotEmpty)
        s.markdown(
          title,
          fontSize: s.baseFontSize * 1.32,
          fontWeight: FontWeight.w700,
          height: 1.25,
        ),
    ],
  );
}

/// Opens an https(s) URL from a block, behind the same confirmation the
/// Markdown link tap uses (markdown_message `_onTapLink`): the reader sees
/// the destination before anything leaves the app. Anything but http(s) is
/// dropped, mirroring the bubble's own card handling (message_bubble/cards.dart).
Future<void> _openBlockUrl(BuildContext context, String url) async {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null) return;
  if (!const <String>{'http', 'https'}.contains(uri.scheme.toLowerCase())) {
    return;
  }
  if (await _confirmExternalLink(context, url) && await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Markdown and visual answers share the same destination check. Only the
/// external action authorises launching the platform browser.
Future<bool> _confirmExternalLink(BuildContext context, String url) async {
  final openTab = mediaTabAction(context, url);
  final de = Localizations.localeOf(context).languageCode == 'de';
  final bool? external = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      title: Text(de ? 'Link öffnen' : 'Open Link'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (openTab == null) ...[
            Text(
              de
                  ? 'Möchtest du die App verlassen und diesen Link öffnen?'
                  : 'Do you really want to leave the app and open:',
            ),
            const SizedBox(height: 12),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SelectableText(url),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(
            MaterialLocalizations.of(dialogContext).cancelButtonLabel,
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(
            openTab == null
                ? (de ? 'Öffnen' : 'Open')
                : (de ? 'Extern öffnen' : 'Open externally'),
          ),
        ),
        if (openTab != null)
          TextButton(
            onPressed: () {
              Navigator.of(dialogContext).pop(false);
              openTab();
            },
            child: Text(openInTabLabel(dialogContext)),
          ),
      ],
    ),
  );
  return external == true;
}

/// Whether a card may load an image from [url] at all. HTTPS only, and hosts
/// that name the local machine or a private network are refused — including
/// CGNAT (100.64/10) and digit-only hosts (`https://2130706433/`): the model
/// must not be able to make the app knock on loopback or LAN addresses just
/// by rendering an answer. A name that resolves to a private address is
/// caught by the fetch tools' public-only client, not here; this static
/// filter is the cheap first gate.
bool _isPublicImageUrl(String url) {
  final Uri? uri = Uri.tryParse(url);
  if (uri == null || !uri.scheme.toLowerCase().startsWith('https')) {
    return false;
  }
  final String host = uri.host.toLowerCase();
  // No dot: a half-typed streaming URL or a name on the local network.
  if (!host.contains('.')) return false;
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local')) {
    return false;
  }
  // An IPv6 literal (Uri.host keeps the colons, brackets gone) or anything
  // else with a colon in the host is never a public image host; the
  // connect-time check in the loader is the second gate either way.
  if (host.contains(':')) return false;
  final RegExp ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');
  final RegExpMatch? m = ipv4.firstMatch(host);
  if (m != null) {
    final List<int> octets = m
        .groups(const <int>[1, 2, 3, 4])
        .map((String? g) => int.parse(g!))
        .toList(growable: false);
    if (octets.any((int o) => o > 255)) return false;
    final int a = octets[0];
    final int b = octets[1];
    if (a == 127 || a == 10 || a == 0) return false;
    if (a == 169 && b == 254) return false;
    if (a == 172 && b >= 16 && b <= 31) return false;
    if (a == 192 && b == 168) return false;
    if (a == 100 && b >= 64 && b <= 127) return false;
    if (a == 198 && (b == 18 || b == 19)) return false;
    if (a >= 224) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// ask — follow-up chips

class _AskBlock extends StatelessWidget {
  const _AskBlock({
    required this.spec,
    required this.s,
    required this.onFollowUp,
  });

  final AskSpec spec;
  final _AnswerBlockStyle s;
  final ValueChanged<String>? onFollowUp;

  @override
  Widget build(BuildContext context) {
    if (spec.chips.isEmpty && spec.question.isEmpty && spec.buttons.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (final String b in spec.buttons) ...<Widget>[
          _button(b),
          const SizedBox(height: 10),
        ],
        if (spec.question.isNotEmpty) s.markdown(spec.question),
        if (spec.chips.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (int i = 0; i < spec.chips.length; i++)
                _chip(spec.chips[i], _blockIcon(spec.iconAt(i))),
            ],
          ),
        ],
      ],
    );
  }

  /// A filled, full-width action ("Aktuelle Werte abrufen").
  Widget _button(String label) {
    return SizedBox(
      height: 46,
      child: Material(
        color: s.accent,
        borderRadius: BorderRadius.circular(23),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onFollowUp == null ? null : () => onFollowUp!(label),
          child: Semantics(
            button: true,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: s.onAccent,
                    fontSize: s.baseFontSize * 0.95,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    fontFamily: s.fontFamily,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String label, HugeIconData? icon) {
    final TextStyle style = TextStyle(
      color: s.textColor,
      fontSize: s.baseFontSize * 0.95,
      fontWeight: FontWeight.w600,
      height: 1.25,
      fontFamily: s.fontFamily,
    );
    final Widget text = Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onFollowUp == null ? null : () => onFollowUp!(label),
        child: Semantics(
          button: true,
          child: Container(
            padding: EdgeInsets.fromLTRB(icon == null ? 14 : 12, 9, 14, 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: s.textColor.withValues(alpha: 0.24)),
            ),
            child: icon == null
                ? text
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SizedBox(
                        height: s.baseFontSize * 0.95 * 1.25,
                        child: Center(
                          child: SelectionContainer.disabled(
                            child: HugeIcon(icon, size: 17, color: s.accent),
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(child: text),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Legacy ::: status responses use the same table as new Markdown answers.
// Keep the original payload intact, including any collapsed footer.

final RegExp _offerExpiry = RegExp(
  r'^(?:((?:gültig )?bis)|(?:valid )?(?:until|through))\s+(?=\d)',
  caseSensitive: false,
);

ParsedTable _statusTable(List<StatusItem> items, bool germanLocale) {
  final bool offers = items.every(
    (item) =>
        item.date.isEmpty &&
        item.amount.isNotEmpty &&
        _offerExpiry.hasMatch(item.statusLabel),
  );
  // Keep the offer headings in the reply's language when moving “bis”
  // or “until” out of the individual rows and into the date heading.
  final bool de = offers
      ? _offerExpiry.firstMatch(items.first.statusLabel)?.group(1) != null
      : germanLocale;
  final bool detail = items.any((item) => item.detail.isNotEmpty);
  final bool status = items.any((item) => item.statusLabel.isNotEmpty);
  final bool date = items.any((item) => item.date.isNotEmpty);
  final bool amount = items.any((item) => item.amount.isNotEmpty);
  final bool action = items.any((item) => item.actionLabel.isNotEmpty);

  String link(String label, String url) {
    if (url.isEmpty || chukCellLink(label) != null) return label;
    // The inline table parser ends a link at the first closing parenthesis.
    final String href = url.replaceAll('(', '%28').replaceAll(')', '%29');
    return '[$label]($href)';
  }

  String name(StatusItem item) {
    if (item.actionUrl.isNotEmpty) {
      return item.actionLabel.isEmpty
          ? link(item.title, item.actionUrl)
          : item.title;
    }
    return item.domain.isEmpty
        ? item.title
        : link(item.title, 'https://${item.domain}');
  }

  return ParsedTable(
    header: <String>[
      if (offers) de ? 'Händler' : 'Shop' else 'Name',
      if (detail) offers ? (de ? 'Angebot' : 'Offer') : 'Details',
      if (status) offers ? (de ? 'Gültig bis' : 'Valid until') : 'Status',
      if (date) de ? 'Datum' : 'Date',
      if (amount)
        offers ? (de ? 'Preis' : 'Price') : (de ? 'Betrag' : 'Amount'),
      if (action) de ? 'Aktion' : 'Action',
    ],
    rows: <List<String>>[
      for (final item in items)
        <String>[
          name(item),
          if (detail) item.detail,
          if (status)
            offers
                ? item.statusLabel.replaceFirst(_offerExpiry, '')
                : item.statusLabel,
          if (date) item.date,
          if (amount) item.amount,
          if (action)
            item.actionLabel.isEmpty
                ? ''
                : link(item.actionLabel, item.actionUrl),
        ],
    ],
    alignments: <TextAlign>[
      TextAlign.left,
      if (detail) TextAlign.left,
      if (status) offers ? TextAlign.right : TextAlign.left,
      if (date) TextAlign.right,
      if (amount) TextAlign.right,
      if (action) TextAlign.left,
    ],
  );
}

class _StatusBlock extends StatefulWidget {
  const _StatusBlock({required this.spec, required this.s});

  final StatusSpec spec;
  final _AnswerBlockStyle s;

  @override
  State<_StatusBlock> createState() => _StatusBlockState();
}

class _StatusBlockState extends State<_StatusBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final StatusSpec spec = widget.spec;
    final _AnswerBlockStyle s = widget.s;
    final bool de = Localizations.localeOf(context).languageCode == 'de';
    final items = <StatusItem>[...spec.items, if (_expanded) ...spec.moreItems];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (spec.title.isNotEmpty)
          s.markdown(
            spec.title,
            fontWeight: FontWeight.w700,
            fontSize: s.baseFontSize * 1.1,
          ),
        if (spec.summary.isNotEmpty)
          s.markdown(
            spec.summary,
            color: s.muted,
            fontSize: s.baseFontSize * 0.88,
          ),
        if (items.isNotEmpty)
          ChukTableClassic(
            table: _statusTable(items, de),
            textColor: s.textColor,
            accentColor: s.accent,
            fontFamily: s.fontFamily,
            onTapLink: (url) => _openBlockUrl(context, url),
          ),
        if (spec.moreItems.isNotEmpty)
          Semantics(
            expanded: _expanded,
            child: TextButton.icon(
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: AnimatedRotation(
                turns: _expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 180),
                child: HugeIcon(
                  HugeIcons.arrowDown01,
                  size: 18,
                  color: s.secondary,
                ),
              ),
              label: Text(spec.moreLabel),
            ),
          )
        else if (spec.moreLabel.isNotEmpty)
          s.markdown(spec.moreLabel, color: s.muted),
      ],
    );
  }
}
