part of 'netflix_home_view.dart';

double _glassHeroInset(BuildContext context, double w, double h) {
  if (w <= 720) return 78;
  if (Theme.of(context).brightness == Brightness.light) return 44;
  return (h * .0325).clamp(22.0, 46.0);
}


class _GlassHero extends StatelessWidget {
  const _GlassHero({
    required this.width, required this.extent, required this.gutter, required this.bottom,
    required this.item, required this.siteName, required this.synopsis,
    required this.onTap, required this.resume, required this.onResume,
    required this.artwork, required this.controls,
  });

  final double width, extent, gutter, bottom;
  final VodItem item;
  final String? siteName;
  final String synopsis;
  final HistoryRecord? resume;
  final VoidCallback onTap;
  final VoidCallback? onResume;
  final Widget artwork;
  final Widget? controls;

  @override
  Widget build(BuildContext context) {
    final w = width;
    final stacked = w <= 720;
    final copyWidth = switch (w) {
      <= 575 => w - gutter * 2,
      <= 720 => w * .71,
      <= 850 => w * (resume == null ? .52 : .58),
      <= 979 => w * .44,
      <= 1180 => w * .39,
      _ => (w * .365).clamp(400.0, 700.0),
    };
    final copy = SizedBox(key: const ValueKey('hero-copy'), width: copyWidth, child: _intro(context));
    final controlInset = w <= 575 ? 19.0 : 16.0;
    // Use a minimum, not a forced height: increased text scale or wrapped
    // actions can push the rails down without covering the title bar.
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: extent),
      child: Stack(
        alignment: Alignment.bottomLeft,
        children: [
          Positioned.fill(child: artwork),
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, desktopTitleBarHeightOf(context) + 8, gutter,
                stacked && controls != null ? controlInset : bottom),
            child: stacked
                ? Column(
                    mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
                    children: [copy, if (controls != null) ...[
                      SizedBox(height: bottom - controlInset - 38), controls!,
                    ]],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [copy, if (controls != null) ...[
                      const SizedBox(width: 12),
                      Expanded(child: Align(alignment: Alignment.bottomRight, child: controls)),
                    ]],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _intro(BuildContext context) {
    final w = width;
    final small = w <= 575, large = w >= 1600, long = item.name.characters.length > 6;
    final titleSize = w <= 850
        ? (long ? 28.0 : small ? 36.0 : 38.0)
        : long ? (w * .031).clamp(29.0, 56.0) : (w * .041).clamp(44.0, 82.0);
    final blurbSize = small ? 13.0 : (w * .01055).clamp(14.0, 20.0);
    final site = (siteName ?? item.siteName ?? '').trim();
    final (label, icon) = _itemAction(item, siteName);
    final meta = _glassMetadata(item);
    final score = item.score?.trim() ?? '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _kicker(site),
        SizedBox(height: small ? 10 : w <= 720 ? 12 : large ? 20 : 14),
        Semantics(
          header: true, button: true,
          child: FocusOutline(
            color: AppPalette.dark.focus,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(10),
              child: Text(
                item.name, key: const ValueKey('hero-title'),
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white, fontSize: titleSize, height: 1.2,
                  fontWeight: const FontWeight(750), letterSpacing: titleSize * .04,
                  shadows: const [
                    Shadow(color: Color(0xB8040A16), blurRadius: 8, offset: Offset(0, 1)),
                    Shadow(color: Color(0x7A04102C), blurRadius: 20, offset: Offset(0, 2)),
                  ],
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: small ? 10 : w <= 720 ? 9 : large ? 16 : 12),
        if (meta.isNotEmpty || score.isNotEmpty) _spec(score, meta),
        SizedBox(height: large ? 17 : 12),
        Tooltip(
          message: synopsis, excludeFromSemantics: true,
          child: Text(
            synopsis, key: const ValueKey('hero-synopsis'),
            maxLines: 2, overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: blurbSize, height: w <= 720 ? 1.68 : 1.83,
              fontWeight: const FontWeight(450), letterSpacing: blurbSize * .02,
              color: const Color(0xFFE3ECF8), shadows: _textShadow,
            ),
          ),
        ),
        SizedBox(height: w <= 850 ? 14 : large ? 31 : 23),
        Wrap(
          spacing: w <= 850 ? 6 : 10, runSpacing: 8,
          children: [
            if (resume != null)
              _action('继续播放 ${resume!.episodeName}'.trim(), Icons.play_arrow_rounded, onResume!),
            _action(resume == null ? label : '详细信息', resume == null ? icon : Icons.info_outline_rounded,
                onTap, secondary: resume != null),
          ],
        ),
      ],
    );
  }

  static const _textShadow = [
    Shadow(color: Color(0xB8000000), blurRadius: 6, offset: Offset(0, 1)),
    Shadow(color: Color(0x7A000000), blurRadius: 16, offset: Offset(0, 2)),
  ];

  Widget _kicker(String site) {
    final small = width <= 575;
    final font = small ? 12.0 : (width * .0099).clamp(13.0, 18.0);
    const accent = Color(0xFFF4F6FA);
    return Row(
      spacing: small ? 8 : 12,
      children: [
        Container(
          padding: EdgeInsets.symmetric(horizontal: small ? 10 : 12, vertical: small ? 4 : 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: const Color(0x3DFFFFFF)),
            gradient: const LinearGradient(begin: Alignment(-1, -.35), end: Alignment(1, .35),
                colors: [Color(0x30FFFFFF), Color(0x14FFFFFF)]),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
            const Icon(Icons.auto_awesome_outlined, color: Color(0xFFFFD573), size: 15),
            Text('今日焦点', style: TextStyle(color: accent, fontSize: font * .97, height: 1.5,
                fontWeight: FontWeight.w600, letterSpacing: font * .055, shadows: _textShadow)),
          ]),
        ),
        if (site.isNotEmpty) Flexible(child: Text('来自 $site', maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: font, height: 1.5, color: const Color(0xFFE6E9F0), shadows: _textShadow))),
      ],
    );
  }

  Widget _spec(String score, String meta) {
    const gold = Color(0xFFFFCF69);
    return Row(
      children: [
        if (score.isNotEmpty) ...[
          const Icon(Icons.star_rounded, size: 18, color: gold, semanticLabel: '评分'),
          const SizedBox(width: 5),
        ],
        Flexible(child: Text.rich(
          TextSpan(children: [
            if (score.isNotEmpty) TextSpan(text: score, style: const TextStyle(color: gold)),
            if (score.isNotEmpty && meta.isNotEmpty) const TextSpan(text: '  ·  ', style: TextStyle(color: Color(0x80F5FAFF))),
            TextSpan(text: meta),
          ]),
          maxLines: 2, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: const Color(0xFFF5FAFF), height: 1.5,
            fontSize: width <= 575 ? 13 : (width * .011).clamp(14.0, 20.0),
            fontWeight: FontWeight.w500, fontFeatures: AppType.numbers, shadows: _textShadow),
        )),
      ],
    );
  }

  Widget _action(String label, IconData icon, VoidCallback tap, {bool secondary = false}) {
    final w = width;
    final height = w <= 575 ? 40.0 : (w * .034).clamp(44.0, 62.0);
    final padding = w <= 575 ? 13.0 : w <= 850 ? 16.0 : secondary ? 17.0 : (w * .021).clamp(25.0, 44.0);
    return LiquidGlass(
      artwork: true, primary: !secondary, interactive: true,
      child: FocusOutline(
        radius: AppRadii.pill, color: AppPalette.dark.focus,
        child: TextButton(
          onPressed: tap,
          style: TextButton.styleFrom(
            minimumSize: Size(40, height), padding: EdgeInsets.symmetric(horizontal: padding),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap, shape: const StadiumBorder(),
            foregroundColor: secondary ? Colors.white : GlassTokens.leadInk,
            backgroundColor: Colors.transparent,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: w <= 575 ? 6 : secondary ? 7 : 10,
            children: [Icon(icon, size: w <= 575 ? 18 : 21),
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: w <= 850 ? 14 : (w * .0116).clamp(15.0, 21.0),
                  height: 1.5, fontWeight: secondary ? FontWeight.w500 : const FontWeight(650))))]),
        ),
      ),
    );
  }
}

class _GlassCarousel extends StatelessWidget {
  const _GlassCarousel({required this.width, required this.index, required this.dots, required this.buttons});
  final double width;
  final int index;
  final List<Widget> dots, buttons;

  static double buttonSize(double w) => w <= 395 ? 32 : w <= 850 ? 36 : (w * .0315).clamp(39.0, 56.0);

  @override
  Widget build(BuildContext context) {
    final small = width <= 575, compact = width <= 850;
    final gap = small ? 3.0 : width <= 1180 ? 6.0 : (width * .0073).clamp(7.0, 15.0);
    final strip = Padding(
      key: const ValueKey('hero-thumb-strip'),
      padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 6),
      child: Row(mainAxisSize: MainAxisSize.min, children: dots),
    );
    final counter = Padding(
      padding: width <= 1180 ? const EdgeInsets.symmetric(horizontal: 4) : const EdgeInsets.only(left: 6, right: 8),
      child: Text.rich(TextSpan(children: [
        TextSpan(text: '${index + 1}', style: TextStyle(color: Colors.white, fontSize: compact ? 13 : 16, fontWeight: FontWeight.w700)),
        TextSpan(text: ' / ${dots.length}'),
      ]), style: TextStyle(color: const Color(0xFFD5E1F3), fontSize: compact ? 12 : 14,
          fontWeight: FontWeight.w500, fontFeatures: AppType.numbers,
          shadows: const [Shadow(color: Colors.black, offset: Offset(0, 1), blurRadius: 5)])),
    );
    return Wrap(
      key: const ValueKey('hero-controls'), spacing: gap, runSpacing: 8,
      alignment: small ? WrapAlignment.spaceBetween : WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FittedBox(fit: BoxFit.scaleDown, child: strip),
        counter,
        Row(mainAxisSize: MainAxisSize.min, spacing: gap, children: buttons),
      ],
    );
  }
}

class _GlassPip extends StatefulWidget {
  const _GlassPip({required this.width, required this.active, required this.label, required this.onTap});
  final double width;
  final bool active;
  final String label;
  final VoidCallback onTap;
  @override
  State<_GlassPip> createState() => _GlassPipState();
}

class _GlassPipState extends State<_GlassPip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final w = widget.width;
    final step = switch (w) {
      <= 575 => (w * .05).clamp(24.0, 32.0),
      _ => 32.0,
    };
    final dot = w <= 575 ? 5.0 : 6.0;
    final selected = w <= 575 ? 20.0 : w <= 979 ? 24.0 : 30.0;
    return TweenAnimationBuilder<double>(
      duration: AppMotion.durationOf(context, const Duration(milliseconds: 400)),
      curve: GlassTokens.spring,
      tween: Tween(end: widget.active ? 1.0 : 0.0),
      builder: (_, t, _) => SizedBox(
        width: ui.lerpDouble(step, w <= 979 ? 30 : 40, t), height: 38,
        child: Tooltip(
          message: widget.label, excludeFromSemantics: true,
          child: FocusOutline(
            radius: AppRadii.xs, color: AppPalette.dark.focus,
            child: InkWell(
              onTap: widget.onTap,
              onHover: (v) => setState(() => _hover = v),
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    color: widget.active || _hover ? Colors.white : const Color(0x78FFFFFF),
                    boxShadow: widget.active ? const [BoxShadow(color: Color(0x66FFFFFF), blurRadius: 8)] : null,
                  ),
                  child: SizedBox(height: dot, width: ui.lerpDouble(dot, selected, t)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
