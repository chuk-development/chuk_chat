part of '../markdown/markdown_message.dart';

class _BarsBlock extends StatelessWidget {
  const _BarsBlock({required this.spec, required this.s});

  final BarsSpec spec;
  final _AnswerBlockStyle s;

  @override
  Widget build(BuildContext context) {
    if (spec.rows.isEmpty) {
      return spec.note.isEmpty
          ? const SizedBox.shrink()
          : _ModuleCard(s: s, child: _notePill());
    }
    final bool comparable = spec.isComparable;
    double max = 0;
    for (final BarRow row in spec.rows) {
      final double? v = row.value;
      if (v != null && v > max) max = v;
    }

    final List<Widget> children = <Widget>[
      if (spec.tag.isNotEmpty || spec.title.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _moduleHead(spec.tag, spec.title, s),
        ),
      for (int i = 0; i < spec.rows.length; i++) ...<Widget>[
        if (i > 0) const SizedBox(height: 14),
        comparable ? _row(spec.rows[i], max) : _factRow(spec.rows[i]),
      ],
      if (spec.note.isNotEmpty) ...<Widget>[
        const SizedBox(height: 12),
        _notePill(),
      ],
    ];

    return _ModuleCard(
      s: s,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  /// A row with prose as its value: no bar, and the label gets the full width.
  Widget _factRow(BarRow row) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        s.markdown(row.label, fontWeight: FontWeight.w600),
        if (row.valueText.isNotEmpty) ...<Widget>[
          const SizedBox(height: 2),
          s.markdown(row.valueText, fontSize: s.baseFontSize * 0.95),
        ],
        if (row.sub.isNotEmpty) ...<Widget>[
          const SizedBox(height: 2),
          s.markdown(row.sub, color: s.muted, fontSize: s.baseFontSize * 0.86),
        ],
      ],
    );
  }

  Widget _row(BarRow row, double max) {
    // A row without a parseable number gets no comparison bar at all — an
    // "N/A" must not read as "as big as the largest". Zero gets a zero bar.
    final value = row.value;
    final bool hasValue = value != null;
    double fraction = 0;
    if (value != null && max > 0) {
      fraction = value <= 0 ? 0.0 : (value / max).clamp(0.04, 1.0);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(child: s.markdown(row.label, fontWeight: FontWeight.w600)),
            if (row.valueText.isNotEmpty) ...<Widget>[
              const SizedBox(width: 8),
              SelectionContainer.disabled(
                child: Text(
                  row.valueText,
                  maxLines: 1,
                  style: TextStyle(
                    color: s.accent,
                    fontSize: s.baseFontSize * 0.95,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                    fontFamily: s.fontFamily,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        if (hasValue)
          SelectionContainer.disabled(
            child: Container(
              height: 9,
              decoration: BoxDecoration(
                color: s.tileFill,
                borderRadius: BorderRadius.circular(5),
              ),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: fraction,
                child: Container(
                  decoration: BoxDecoration(
                    color: s.accent,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ),
            ),
          ),
        if (row.sub.isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            row.sub,
            style: TextStyle(
              color: s.muted,
              fontSize: s.baseFontSize * 0.88,
              height: 1.35,
              fontFamily: s.fontFamily,
            ),
          ),
        ],
      ],
    );
  }

  Widget _notePill() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: s.tileFill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: s.markdown(spec.note, fontSize: s.baseFontSize * 0.94),
    );
  }
}

// ---------------------------------------------------------------------------
// share — parts of one whole: one 100 % bar in segments, a legend under it

class _ShareBlock extends StatelessWidget {
  const _ShareBlock({required this.spec, required this.s});

  final ShareSpec spec;
  final _AnswerBlockStyle s;

  /// Segment shades from the accent. The theme may be one grey, so the
  /// segments are told apart by shade and by the gap between them, and the
  /// legend dot repeats the shade. The rest is the empty track itself.
  Color _shade(int i) {
    if (i == spec.restIndex) return s.tileFill;
    const List<double> alphas = <double>[1, 0.72, 0.52, 0.38, 0.28, 0.2];
    return s.accent.withValues(alpha: alphas[i % alphas.length]);
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> legend = <Widget>[];
    for (int i = 0; i < spec.rows.length; i++) {
      if (i > 0) legend.add(const SizedBox(height: 10));
      legend.add(_legendRow(i));
    }
    return _ModuleCard(
      s: s,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (spec.tag.isNotEmpty || spec.title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _moduleHead(spec.tag, spec.title, s),
            ),
          SelectionContainer.disabled(child: _bar()),
          const SizedBox(height: 14),
          ...legend,
          if (spec.note.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            s.markdown(
              spec.note,
              color: s.muted,
              fontSize: s.baseFontSize * 0.9,
            ),
          ],
        ],
      ),
    );
  }

  Widget _bar() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(7),
      child: Container(
        height: 22,
        color: s.tileFill,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints c) {
            final List<Widget> parts = <Widget>[];
            for (int i = 0; i < spec.rows.length; i++) {
              if (i == spec.restIndex) continue;
              final double w = c.maxWidth * spec.fraction(i);
              if (w <= 0) continue;
              parts.add(
                Container(
                  width: w,
                  decoration: BoxDecoration(
                    color: _shade(i),
                    // A hairline of background between two segments keeps
                    // neighbours of a similar shade apart.
                    border: Border(
                      right: BorderSide(color: s.backgroundColor, width: 2),
                    ),
                  ),
                ),
              );
            }
            return Row(children: parts);
          },
        ),
      ),
    );
  }

  Widget _legendRow(int i) {
    final BarRow row = spec.rows[i];
    final bool rest = i == spec.restIndex;
    final double lineHeight = s.baseFontSize * 1.35;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // The dot box is one text line high, so the dot sits on the middle
        // of the first line.
        SizedBox(
          height: lineHeight,
          child: Center(
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: _shade(i),
                shape: BoxShape.circle,
                border: rest ? Border.all(color: s.hairline) : null,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Plain text, not Markdown: its line box must be exactly
              // [lineHeight] so the dot and the value line up with it.
              Text(
                row.label.replaceAll('**', ''),
                style: TextStyle(
                  color: rest ? s.secondary : s.textColor,
                  fontSize: s.baseFontSize,
                  fontWeight: rest ? FontWeight.w500 : FontWeight.w600,
                  height: 1.35,
                  fontFamily: s.fontFamily,
                ),
              ),
              if (row.sub.isNotEmpty)
                Text(
                  row.sub,
                  style: TextStyle(
                    color: s.muted,
                    fontSize: s.baseFontSize * 0.86,
                    height: 1.35,
                    fontFamily: s.fontFamily,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          height: lineHeight,
          child: Center(
            child: Text(
              row.valueText,
              maxLines: 1,
              style: TextStyle(
                color: rest ? s.secondary : s.accent,
                fontSize: s.baseFontSize * 0.95,
                fontWeight: FontWeight.w700,
                height: 1.0,
                fontFamily: s.fontFamily,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// kpi — stat tiles

class _KpiBlock extends StatelessWidget {
  const _KpiBlock({required this.spec, required this.s});

  final KpiSpec spec;
  final _AnswerBlockStyle s;

  @override
  Widget build(BuildContext context) {
    if (spec.tiles.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const double gap = 10;
        // The LayoutBuilder wraps the module card, whose padding takes 28 of
        // the width — the tiles must fit inside it.
        final double tileWidth = ((c.maxWidth - 28 - gap) / 2).clamp(
          90.0,
          260.0,
        );
        final List<Widget> children = <Widget>[
          if (spec.tag.isNotEmpty || spec.title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _moduleHead(spec.tag, spec.title, s),
            ),
          Wrap(
            spacing: gap,
            runSpacing: gap,
            children: <Widget>[
              for (final KpiTile tile in spec.tiles)
                SizedBox(width: tileWidth, child: _tile(tile)),
            ],
          ),
        ];
        return _ModuleCard(
          s: s,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: children,
          ),
        );
      },
    );
  }

  Widget _tile(KpiTile tile) {
    final HugeIconData? icon = _blockIcon(tile.icon);
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: s.tileFill,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            SelectionContainer.disabled(
              child: HugeIcon(icon, size: 21, color: s.accent),
            ),
            const SizedBox(height: 9),
          ],
          SelectionContainer.disabled(
            child: Text(
              tile.value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: s.textColor,
                fontSize: s.baseFontSize * 1.42,
                fontWeight: FontWeight.w800,
                height: 1.15,
                fontFamily: s.fontFamily,
              ),
            ),
          ),
          if (tile.label.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              tile.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: s.muted,
                fontSize: s.baseFontSize * 0.9,
                height: 1.3,
                fontFamily: s.fontFamily,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// tiles — icon tiles

class _TilesBlock extends StatelessWidget {
  const _TilesBlock({required this.spec, required this.s});

  final TilesSpec spec;
  final _AnswerBlockStyle s;

  /// A grid cell narrower than this cannot hold a label beside nothing but
  /// its icon; the block then lays its tiles out as rows.
  static const double _minGridCell = 96;

  /// Labels longer than this are not tile labels but sentences.
  static const int _maxGridLabel = 18;

  @override
  Widget build(BuildContext context) {
    if (spec.tiles.isEmpty) return const SizedBox.shrink();
    final List<_TileView> tiles = spec.tiles.map(_TileView.from).toList();
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        const double gap = 10;
        // Inside the module card: its padding takes 28 of the width.
        final double inner = c.maxWidth - 28;
        final int perRow = tiles.length == 1
            ? 1
            : (tiles.length == 2 || tiles.length == 4 ? 2 : 3);
        final double cell = (inner - gap * (perRow - 1)) / perRow;
        // Centred icon tiles only work for short labels. Anything with a
        // subline or a long label reads as a list, so it is drawn as one:
        // icon left, text beside it, every row on the same left edge.
        // Large text needs the same room a longer label does.
        final double scale = MediaQuery.textScalerOf(context).scale(1);
        final bool asRows =
            cell < _minGridCell * scale ||
            tiles.any(
              (_TileView t) =>
                  t.sub.isNotEmpty || t.label.length * scale > _maxGridLabel,
            );
        return _ModuleCard(
          s: s,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (spec.tag.isNotEmpty || spec.title.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _moduleHead(spec.tag, spec.title, s),
                ),
              if (asRows)
                for (int i = 0; i < tiles.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: 12),
                  _row(tiles[i]),
                ]
              else
                for (int r = 0; r < tiles.length; r += perRow) ...<Widget>[
                  if (r > 0) const SizedBox(height: gap),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      for (int i = r; i < r + perRow; i++) ...<Widget>[
                        if (i > r) const SizedBox(width: gap),
                        Expanded(
                          child: i < tiles.length
                              ? _cell(tiles[i])
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                ],
            ],
          ),
        );
      },
    );
  }

  Widget _iconChip(HugeIconData icon, double size) {
    return SelectionContainer.disabled(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: s.tileFill,
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: HugeIcon(icon, size: size * 0.46, color: s.accent),
      ),
    );
  }

  TextStyle get _labelStyle => TextStyle(
    color: s.textColor,
    fontSize: s.baseFontSize * 0.95,
    fontWeight: FontWeight.w600,
    height: 1.3,
    fontFamily: s.fontFamily,
  );

  TextStyle get _subStyle => TextStyle(
    color: s.muted,
    fontSize: s.baseFontSize * 0.87,
    height: 1.35,
    fontFamily: s.fontFamily,
  );

  /// One tile as a list row: icon chip, then label over subline.
  Widget _row(_TileView tile) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (tile.icon case final icon?) ...<Widget>[
          _iconChip(icon, 40),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Padding(
            // Centre a one-line label on the 40 px chip.
            padding: EdgeInsets.only(top: tile.icon != null ? 2 : 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(tile.label, style: _labelStyle),
                if (tile.sub.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(tile.sub, style: _subStyle),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// One tile as a grid cell: icon chip over a short centred label.
  Widget _cell(_TileView tile) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (tile.icon case final icon?) ...<Widget>[
          _iconChip(icon, 52),
          const SizedBox(height: 8),
        ],
        Text(
          tile.label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: _labelStyle,
        ),
      ],
    );
  }
}

/// A tile as it is drawn. The model sometimes writes the subline where the
/// icon name belongs (`Name | long text | shield`); a slot that is not a known
/// icon but reads like text is moved back into the subline.
class _TileView {
  const _TileView(this.label, this.icon, this.sub);

  factory _TileView.from(IconTile t) {
    HugeIconData? icon = _blockIcon(t.icon);
    final List<String> sub = <String>[];
    if (icon == null && t.icon.contains(' ')) {
      sub.add(t.icon);
    }
    if (t.sub.isNotEmpty) {
      // `long text · shield`: the trailing word may be the icon.
      final List<String> parts = t.sub.split(' · ');
      final HugeIconData? tail = icon == null ? _blockIcon(parts.last) : null;
      if (tail != null) {
        icon = tail;
        parts.removeLast();
      }
      sub.addAll(parts.where((String p) => p.isNotEmpty));
    }
    return _TileView(t.label, icon, sub.join(' · '));
  }

  final String label;
  final HugeIconData? icon;
  final String sub;
}
