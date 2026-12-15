part of '../markdown/markdown_message.dart';

class _CardsBlock extends StatefulWidget {
  const _CardsBlock({required this.spec, required this.s, this.onFollowUp});

  final CardsSpec spec;
  final _AnswerBlockStyle s;

  /// Sends a card's `ask:` button as the reader's next message.
  final ValueChanged<String>? onFollowUp;

  @override
  State<_CardsBlock> createState() => _CardsBlockState();
}

class _CardsBlockState extends State<_CardsBlock> {
  PageController? _controller;
  double _controllerWidth = 0;
  int _page = 0;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<AnswerCard> cards = widget.spec.cards;
    if (cards.isEmpty) return const SizedBox.shrink();
    _inheritedFamily = DefaultTextStyle.of(context).style.fontFamily;
    _anyImage = cards.any(
      (AnswerCard c) => c.image.isNotEmpty || c.thumb.isNotEmpty,
    );
    // Options with text and no picture are a list: a carousel hides all but
    // one and cuts their text. Priced items stay cards, their page can still
    // give a photo.
    if (!_anyImage && !cards.any((AnswerCard c) => c.price.isNotEmpty)) {
      return _stackedCards(cards);
    }
    _anyImage = true;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double w = c.maxWidth;
        // Never wider than the column itself: below 233 px the 200 px floor
        // would make the card wider than its page and the content overflow.
        final double cardWidth = (w * 0.86)
            .clamp(200.0, 340.0)
            .toDouble()
            .clamp(0.0, w)
            .toDouble();
        if (_controller == null || (w - _controllerWidth).abs() > 24) {
          // The previous frame's PageView still holds this controller; the
          // detach happens after it is replaced, so dispose only then.
          final PageController? old = _controller;
          if (old != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
          }
          _page = _page.clamp(0, cards.length - 1);
          _controller = PageController(
            initialPage: _page,
            viewportFraction: (cardWidth / w).clamp(0.4, 1.0),
          );
          _controllerWidth = w;
        }
        final TextScaler scaler = MediaQuery.textScalerOf(context);
        // What the card content really gets: the page minus the 5 px page
        // padding on each side and the 12 px card padding (+2 slack).
        final double innerWidth = cardWidth - 10 - 26;
        _page = _page.clamp(0, cards.length - 1);
        final double height = _carouselHeight(cards, innerWidth, scaler);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              height: height,
              child: ScrollConfiguration(
                // A mouse drags too: by default only touch does, and a
                // carousel on the desktop then does not move at all.
                behavior: ScrollConfiguration.of(context)
                    .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                child: PageView.builder(
                  controller: _controller,
                  itemCount: cards.length,
                  // padEnds would shrink the pages under our feet; the 5 px
                  // page padding below is the only inset, so the card width
                  // and the height estimate stay the same numbers.
                  padEnds: false,
                  onPageChanged: (int page) => setState(() => _page = page),
                  itemBuilder: (BuildContext context, int index) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: _card(cards[index], innerWidth),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (cards.length > 1 || widget.spec.label.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              _indicator(cards.length),
            ],
          ],
        );
      },
    );
  }

  Widget _stackedCards(List<AnswerCard> cards) {
    final _AnswerBlockStyle s = widget.s;
    return _ModuleCard(
      s: s,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (widget.spec.label.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _moduleHead('', widget.spec.label, s),
            ),
          for (int i = 0; i < cards.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: 16),
            _stackedCard(cards[i]),
          ],
        ],
      ),
    );
  }

  /// One option of the list: every line of its text stays readable.
  Widget _stackedCard(AnswerCard card) {
    final _AnswerBlockStyle s = widget.s;
    final String host = statusDomain(card.url);
    final Widget titleRow = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (host.isNotEmpty) ...<Widget>[
          SelectionContainer.disabled(
            child: FaviconImage(
              host: host,
              size: 22,
              borderRadius: 6,
              fallbackColor: s.muted,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            card.title,
            style: _styleFor(
              s.baseFontSize * 1.05,
              FontWeight.w700,
              1.3,
            ).copyWith(color: s.textColor),
          ),
        ),
        if (card.url.isNotEmpty) ...<Widget>[
          const SizedBox(width: 8),
          SelectionContainer.disabled(
            child: HugeIcon(HugeIcons.arrowRight01, size: 16, color: s.muted),
          ),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (card.url.isEmpty)
          titleRow
        else
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _openBlockUrl(context, card.url),
            child: titleRow,
          ),
        if (card.badge.isNotEmpty) ...<Widget>[
          const SizedBox(height: 6),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _TagChip(tag: card.badge, s: s),
          ),
        ],
        for (final String line in <String>[
          card.subtitle,
          card.location,
          card.rating,
          ...card.metas,
        ])
          if (line.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                line,
                style: _styleFor(
                  s.baseFontSize * 0.9,
                  FontWeight.w400,
                  1.35,
                ).copyWith(color: s.muted),
              ),
            ),
        if (card.body.isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          s.markdown(
            card.body,
            color: s.secondary,
            fontSize: s.baseFontSize * 0.95,
          ),
        ],
        if (card.chips.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final String chip in card.chips) _cardChip(chip, 280),
            ],
          ),
        ],
        for (final CardSpecItem spec in card.specs.take(4))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _cardSpec(spec),
          ),
        if (card.ask.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _askButton(card, height: 36),
          ),
        ],
      ],
    );
  }

  /// True when the carousel shows a picture slot on its cards.
  bool _anyImage = false;

  bool _hasImageSlot(AnswerCard card) =>
      _anyImage &&
      (card.image.isNotEmpty || card.thumb.isNotEmpty || card.url.isNotEmpty);

  /// A short amount is drawn big. A long one (`ab 2.618 € (Go2 Air) / 3.570 €
  /// (Pro)`) is a sentence and keeps text size, on up to two lines.
  double _priceSize(String price) =>
      widget.s.baseFontSize * (price.length <= 18 ? 1.5 : 1.02);

  /// Every part of a card is ellipsised to a fixed line count, so the height
  /// is computable: no card overflows, no PageView needs a different height.
  double _carouselHeight(
    List<AnswerCard> cards,
    double innerWidth,
    TextScaler scaler,
  ) {
    final _AnswerBlockStyle s = widget.s;
    // Line height of a block part: font size scaled, times its height factor.
    double lh(double fontSize, double heightFactor) =>
        scaler.scale(fontSize) * heightFactor;

    double maxCard = 120;
    for (final AnswerCard card in cards) {
      double h = 26; // vertical card padding, plus rounding slack
      if (_hasImageSlot(card)) {
        h += innerWidth * 0.55 + 12;
      }
      final double titleSize = s.baseFontSize * 1.24;
      h +=
          _lineCount(
                card.title,
                _styleFor(titleSize, FontWeight.w700, 1.25),
                innerWidth,
                scaler,
                cap: 2,
              ) *
              lh(titleSize, 1.25) +
          6;
      if (!_hasImageSlot(card) && card.badge.isNotEmpty) {
        h += lh(s.baseFontSize * 0.84, 1.25) + 8 + 10;
      }
      if (card.subtitle.isNotEmpty) {
        h += lh(s.baseFontSize * 0.95, 1.3) + 3;
      }
      if (card.location.isNotEmpty) {
        h += lh(s.baseFontSize * 0.92, 1.35) + 4;
      }
      if (card.rating.isNotEmpty) {
        h += lh(s.baseFontSize * 0.9, 1.35) + 4;
      }
      for (int i = 0; i < card.metas.take(3).length; i++) {
        h += lh(s.baseFontSize * 0.9, 1.35) + 2;
      }
      if (card.body.isNotEmpty) {
        h +=
            _lineCount(
                  stripInlineEmphasis(card.body),
                  _styleFor(s.baseFontSize * 0.92, FontWeight.w400, 1.35),
                  innerWidth,
                  scaler,
                  cap: 3,
                ) *
                lh(s.baseFontSize * 0.92, 1.35) +
            4;
      }
      if (card.chips.isNotEmpty) {
        final int rows = _chipRowCount(card.chips, innerWidth, scaler);
        final double chipHeight = lh(s.baseFontSize * 0.86, 1.2) + 14;
        h += rows * chipHeight + (rows - 1) * 8 + 10;
      }
      if (card.specs.isNotEmpty) {
        final int rows = (card.specs.take(4).length + 1) ~/ 2;
        final double specHeight = lh(s.baseFontSize * 0.86, 1.25) * 2 + 20;
        h += rows * specHeight + (rows - 1) * 8 + 10;
      }
      if (card.price.isNotEmpty) {
        final double size = _priceSize(card.price);
        h +=
            _lineCount(
                  card.price,
                  _styleFor(size, FontWeight.w800, 1.2),
                  innerWidth,
                  scaler,
                  cap: 2,
                ) *
                lh(size, 1.2) +
            10;
      }
      if (card.url.isNotEmpty || card.ask.isNotEmpty) {
        h += 46 + 12;
      }
      h += 10; // slack for descender leading and border rounding
      if (h > maxCard) maxCard = h;
    }
    return maxCard;
  }

  /// The family a card's text really renders in. With no prose family the
  /// Text widgets inherit the theme's; the height estimate must measure with
  /// that same family, or its TextPainters (engine default font) wrap titles
  /// and chips that fit on screen and the carousel gets a tall empty band.
  String? _inheritedFamily;

  TextStyle _styleFor(double size, FontWeight weight, double height) =>
      TextStyle(
        fontSize: size,
        fontWeight: weight,
        height: height,
        fontFamily: widget.s.fontFamily ?? _inheritedFamily,
      );

  int _lineCount(
    String text,
    TextStyle style,
    double maxWidth,
    TextScaler scaler, {
    required int cap,
  }) {
    if (text.isEmpty) return 1;
    final TextPainter tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: cap,
      textScaler: scaler,
    )..layout(maxWidth: maxWidth);
    final int lines = tp.computeLineMetrics().length;
    tp.dispose();
    return lines.clamp(1, cap);
  }

  int _chipRowCount(List<String> chips, double innerWidth, TextScaler scaler) {
    final TextStyle style = _styleFor(
      widget.s.baseFontSize * 0.86,
      FontWeight.w500,
      1.2,
    );
    double x = 0;
    int rows = 1;
    for (final String chip in chips) {
      final TextPainter tp = TextPainter(
        text: TextSpan(text: chip, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        textScaler: scaler,
      )..layout();
      final double chipWidth = tp.width + 22;
      tp.dispose();
      if (x == 0) {
        x = chipWidth;
      } else if (x + 8 + chipWidth <= innerWidth) {
        x += 8 + chipWidth;
      } else {
        rows++;
        x = chipWidth;
      }
    }
    return rows;
  }

  Widget _card(AnswerCard card, double innerWidth) {
    final _AnswerBlockStyle s = widget.s;

    final List<Widget> children = <Widget>[
      if (_hasImageSlot(card)) ...<Widget>[
        _cardImage(card, innerWidth),
        const SizedBox(height: 12),
      ] else if (card.badge.isNotEmpty) ...<Widget>[
        // No photo to sit on: the badge becomes the card's tag chip
        // ("Aktionstage": "Termin noch nicht bestätigt").
        _TagChip(tag: card.badge, s: s),
        const SizedBox(height: 10),
      ],
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Text(
          card.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _styleFor(
            s.baseFontSize * 1.24,
            FontWeight.w700,
            1.25,
          ).copyWith(color: s.textColor),
        ),
      ),
    ];
    if (card.subtitle.isNotEmpty) {
      children.addAll(<Widget>[
        const SizedBox(height: 3),
        _line(card.subtitle, null, s.baseFontSize * 0.95, 1.3, s.secondary),
      ]);
    }
    if (card.location.isNotEmpty) {
      children.addAll(<Widget>[
        const SizedBox(height: 4),
        _line(
          card.location,
          HugeIcons.mapPin,
          s.baseFontSize * 0.92,
          1.35,
          s.secondary,
        ),
      ]);
    }
    if (card.rating.isNotEmpty) {
      children.addAll(<Widget>[
        const SizedBox(height: 4),
        _line(card.rating, HugeIcons.star, s.baseFontSize * 0.9, 1.35, s.muted),
      ]);
    }
    for (final String meta in card.metas.take(3)) {
      children.addAll(<Widget>[
        const SizedBox(height: 2),
        _line(meta, null, s.baseFontSize * 0.9, 1.35, s.muted),
      ]);
    }
    if (card.body.isNotEmpty) {
      children.addAll(<Widget>[
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            stripInlineEmphasis(card.body),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: _styleFor(
              s.baseFontSize * 0.92,
              FontWeight.w400,
              1.35,
            ).copyWith(color: s.secondary),
          ),
        ),
      ]);
    }
    if (card.chips.isNotEmpty) {
      children.addAll(<Widget>[
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final String chip in card.chips) _cardChip(chip, innerWidth),
          ],
        ),
      ]);
    }
    if (card.specs.isNotEmpty) {
      final double specWidth = (innerWidth - 8) / 2;
      children.addAll(<Widget>[
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final CardSpecItem spec in card.specs.take(4))
              SizedBox(width: specWidth, child: _cardSpec(spec)),
          ],
        ),
      ]);
    }
    if (card.price.isNotEmpty) {
      children.addAll(<Widget>[
        const SizedBox(height: 10),
        SelectionContainer.disabled(child: _price(card.price)),
      ]);
    }
    final bool hasOpen = card.url.isNotEmpty;
    final bool hasAsk = card.ask.isNotEmpty;
    if (hasOpen || hasAsk) {
      children.addAll(<Widget>[
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            if (hasOpen) Expanded(child: _cardButton(card)),
            if (hasOpen && hasAsk) const SizedBox(width: 10),
            if (hasAsk) Expanded(child: _askButton(card)),
          ],
        ),
      ]);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        // A flat tinted surface, no outline (the Figma recommendation card).
        color: s.dark
            ? s.textColor.withValues(alpha: 0.07)
            : s.accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  /// One fact line, with an optional leading icon one line high.
  Widget _line(
    String text,
    HugeIconData? icon,
    double fontSize,
    double height,
    Color color,
  ) {
    final Widget label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _styleFor(
        fontSize,
        FontWeight.w400,
        height,
      ).copyWith(color: color),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: icon == null
          ? label
          : Row(
              children: <Widget>[
                SelectionContainer.disabled(
                  child: HugeIcon(icon, size: fontSize * 1.05, color: color),
                ),
                const SizedBox(width: 6),
                Expanded(child: label),
              ],
            ),
    );
  }

  /// `248 CHF / Nacht` → the amount big, the unit after it small and muted.
  Widget _price(String price) {
    final _AnswerBlockStyle s = widget.s;
    String value = price;
    String unit = '';
    final double size = _priceSize(price);
    for (final String sep in const <String>[' / ', ' · ', ' pro ', ' per ']) {
      final int at = price.indexOf(sep);
      // `248 CHF / Nacht` has a unit; `2.618 € / 3.570 €` has a second price.
      if (at > 0 && !RegExp(r'\d').hasMatch(price.substring(at))) {
        value = price.substring(0, at);
        unit = price.substring(at);
        break;
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Text.rich(
        TextSpan(
          children: <InlineSpan>[
            TextSpan(
              text: value,
              style: _styleFor(
                size,
                FontWeight.w800,
                1.2,
              ).copyWith(color: s.textColor),
            ),
            if (unit.isNotEmpty)
              TextSpan(
                text: unit,
                style: _styleFor(
                  s.baseFontSize * 0.9,
                  FontWeight.w400,
                  1.2,
                ).copyWith(color: s.muted),
              ),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _cardSpec(CardSpecItem spec) {
    final _AnswerBlockStyle s = widget.s;
    final HugeIconData? icon = _blockIcon(spec.icon);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: s.chipFill,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            SizedBox(
              height: s.baseFontSize * 0.86 * 1.25,
              child: Center(
                child: SelectionContainer.disabled(
                  child: HugeIcon(icon, size: 16, color: s.accent),
                ),
              ),
            ),
            const SizedBox(width: 7),
          ],
          Expanded(
            child: Text(
              spec.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _styleFor(
                s.baseFontSize * 0.86,
                FontWeight.w500,
                1.25,
              ).copyWith(color: s.textColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardImage(AnswerCard card, double innerWidth) {
    final _AnswerBlockStyle s = widget.s;
    final Widget placeholder = Container(
      alignment: Alignment.center,
      color: s.tileFill,
      child: SelectionContainer.disabled(
        child: HugeIcon(HugeIcons.image01, size: 28, color: s.muted),
      ),
    );
    return SelectionContainer.disabled(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          width: double.infinity,
          height: innerWidth * 0.55,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              placeholder,
              _CardImage(
                urls: <String>[
                  card.image,
                  card.thumb,
                ].where(_isPublicImageUrl).toList(growable: false),
                pageUrl: _isPublicImageUrl(card.url) ? card.url : '',
                // A product photo must show the whole product; a hotel photo
                // is a scene and fills its frame.
                fit:
                    card.price.isNotEmpty &&
                        !RegExp(r'/\s*[^\d\s]').hasMatch(card.price)
                    ? BoxFit.contain
                    : BoxFit.cover,
                fillColor: s.tileFill,
                iconColor: s.muted,
                displayWidth: innerWidth,
                displayHeight: innerWidth * 0.55,
              ),
              if (card.badge.isNotEmpty)
                Positioned(
                  left: 10,
                  top: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: s.backgroundColor,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    constraints: BoxConstraints(maxWidth: innerWidth - 20),
                    child: Text(
                      card.badge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _styleFor(
                        s.baseFontSize * 0.82,
                        FontWeight.w600,
                        1.2,
                      ).copyWith(color: s.textColor),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cardChip(String label, double innerWidth) {
    final _AnswerBlockStyle s = widget.s;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      constraints: BoxConstraints(maxWidth: innerWidth - 4),
      decoration: BoxDecoration(
        color: s.chipFill,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _styleFor(
          s.baseFontSize * 0.86,
          FontWeight.w500,
          1.2,
        ).copyWith(color: s.textColor),
      ),
    );
  }

  Widget _cardButton(AnswerCard card) {
    final _AnswerBlockStyle s = widget.s;
    return _pillButton(
      label: card.action.isEmpty ? 'Open' : card.action,
      fill: s.accent,
      fg: s.onAccent,
      onTap: () => _openBlockUrl(context, card.url),
    );
  }

  /// The tonal second button ("Vergleichen"): sends `ask: title` as the
  /// reader's next message, so the model knows which card was meant.
  Widget _askButton(AnswerCard card, {double height = 46}) {
    final _AnswerBlockStyle s = widget.s;
    final ValueChanged<String>? send = widget.onFollowUp;
    return _pillButton(
      height: height,
      label: card.ask,
      fill: s.accent.withValues(alpha: s.dark ? 0.24 : 0.16),
      fg: s.dark ? s.textColor : s.accent,
      onTap: send == null ? null : () => send('${card.ask}: ${card.title}'),
    );
  }

  Widget _pillButton({
    required String label,
    required Color fill,
    required Color fg,
    required VoidCallback? onTap,
    double height = 46,
  }) {
    final _AnswerBlockStyle s = widget.s;
    return SizedBox(
      height: height,
      child: Material(
        color: fill,
        borderRadius: BorderRadius.circular(height / 2),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Semantics(
            button: true,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _styleFor(
                    s.baseFontSize * 0.95,
                    FontWeight.w700,
                    1.2,
                  ).copyWith(color: fg),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _indicator(int count) {
    final _AnswerBlockStyle s = widget.s;
    return Row(
      children: <Widget>[
        Expanded(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              for (int i = 0; i < count; i++)
                if (count > 1)
                  GestureDetector(
                    onTap: () => _controller?.animateToPage(
                      i,
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                    ),
                    child: SelectionContainer.disabled(
                      child: Container(
                        width: i == _page ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: i == _page
                              ? s.accent
                              : s.accent.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
        // Shrinks before it overflows a narrow column (the dots take a third).
        Expanded(
          flex: 2,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: SelectionContainer.disabled(
              child: Text(
                widget.spec.label.isEmpty
                    ? '${_page + 1} / $count'
                    : '${_page + 1} / $count ${widget.spec.label}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: s.muted,
                  fontSize: s.baseFontSize * 0.86,
                  height: 1.2,
                  fontFamily: s.fontFamily,
                ),
              ),
            ),
          ),
        ),
        if (count > 1) ...<Widget>[
          const SizedBox(width: 4),
          _pageArrow(HugeIcons.arrowLeft01, _page - 1, count),
          const SizedBox(width: 4),
          _pageArrow(HugeIcons.arrowRight01, _page + 1, count),
        ],
      ],
    );
  }

  /// A real button: 32 px, dimmed and inert at the end of the row.
  Widget _pageArrow(HugeIconData icon, int target, int count) {
    final _AnswerBlockStyle s = widget.s;
    final bool enabled = target >= 0 && target < count;
    final MaterialLocalizations l = MaterialLocalizations.of(context);
    return SelectionContainer.disabled(
      child: Material(
        color: s.tileFill,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          enabled: enabled,
          excludeSemantics: true,
          label: target < _page ? l.previousPageTooltip : l.nextPageTooltip,
          child: InkWell(
            onTap: enabled
                ? () => _controller?.animateToPage(
                    target,
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                  )
                : null,
            child: SizedBox(
              width: 32,
              height: 32,
              child: Center(
                child: HugeIcon(
                  icon,
                  size: 16,
                  color: enabled ? s.textColor : s.muted.withValues(alpha: 0.4),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Width of one rendered text line, for the carousel's height estimate.

// ---------------------------------------------------------------------------
// card image loading
