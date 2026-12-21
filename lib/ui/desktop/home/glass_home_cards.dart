part of 'netflix_home_view.dart';

String _glassMetadata(VodItem item, {bool poster = false}) {
  final year = item.year?.trim() ?? '';
  final area = item.area?.trim() ?? '';
  final genre = item.typeName?.trim() ?? '';
  final remarks = item.remarks?.trim() ?? '';
  final origin = {if (year.isNotEmpty) year, if (area.isNotEmpty) area};
  // Some feeds put both year and country in remarks instead of area.
  if (area.isEmpty && remarks.contains('/')) {
    origin.addAll(remarks.split('/').map((s) => s.trim()).where((s) => s.isNotEmpty).take(2));
  }
  return [
    if (origin.isNotEmpty) origin.join(' / '),
    if ((!poster || origin.isEmpty) && genre.isNotEmpty && !origin.contains(genre)) genre,
    if (origin.isEmpty && genre.isEmpty && !remarks.startsWith('更新至')) remarks,
  ].join(' · ');
}

class _GlassCardData {
  const _GlassCardData(this.width, this.caption, {this.tag, this.note});

  factory _GlassCardData.poster(double width, VodItem item) {
    final remarks = item.remarks?.trim() ?? '';
    return _GlassCardData(width, _glassMetadata(item, poster: true),
      tag: remarks.startsWith('更新至') || remarks.endsWith('集') ? remarks : null);
  }

  final double width;
  final String caption;
  final String? tag, note;

  double get titleSize => width <= 575 ? 13 : (width * .0108).clamp(14.0, 19.0);
  double get subtitleSize => width <= 575 ? 11 : (width * .0091).clamp(12.0, 16.0);
  double captionHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    return (width <= 575 ? 7 : 14) + math.max(14.0, (scale.scale(titleSize) * 1.5).ceilToDouble()) +
      (scale.scale(subtitleSize) * 1.65).ceilToDouble();
  }
}

class _GlassCardBody extends StatelessWidget {
  const _GlassCardBody(this.card, this.data, this.hovered, this.active);
  final _HomeCard card;
  final _GlassCardData data;
  final bool hovered, active;

  @override
  Widget build(BuildContext context) {
    final width = data.width;
    final small = width <= 575;
    final radius = BorderRadius.circular(GlassTokens.coverRadius(width));
    final light = Theme.of(context).brightness == Brightness.light;
    final score = card.score?.trim() ?? '';
    final tag = score.isNotEmpty ? score : data.tag;
    final motion = hovered && !AppMotion.reduced(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: AnimatedContainer(
        duration: AppMotion.durationOf(context, const Duration(milliseconds: 250)),
        decoration: BoxDecoration(borderRadius: radius, boxShadow: [
          BoxShadow(color: light ? const Color(0x1F0A0E16) : const Color(0x33000000),
            blurRadius: light ? 16 : 14, offset: Offset(0, light ? 6 : 5)),
        ]),
        foregroundDecoration: BoxDecoration(borderRadius: radius, border: Border.all(
          width: active ? 2 : 1, color: active ? context.palette.accent.withValues(alpha: .88) : const Color(0x24FFFFFF))),
        child: ClipRRect(borderRadius: radius, child: Stack(fit: StackFit.expand, children: [
          AnimatedScale(scale: motion ? 1.04 : 1, duration: AppMotion.durationOf(context, const Duration(milliseconds: 360)),
            curve: Curves.easeOutCubic, child: card.artwork),
          if (data.note case final note?) ..._resume(context, note, motion),
          if (card.tags case final tags?)
            Positioned(top: 10, left: 6, child: tags),
          if (tag != null && tag.isNotEmpty)
            Positioned(top: 10, left: 6, right: 11, child: Align(alignment: Alignment.centerRight,
              child: _badge(tag, 12, star: score.isNotEmpty))),
        ])),
      )),
      SizedBox(height: data.captionHeight(context), child: Padding(
        padding: small ? const EdgeInsets.only(top: 7) : const EdgeInsets.fromLTRB(2, 10, 2, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: small ? 0 : 4, children: [
          Row(children: [
            if (card.titleLeading case final marker?) marker,
            Expanded(child: Text(card.title, maxLines: 1, overflow: TextOverflow.ellipsis,
              strutStyle: _homeCardStrut(data.titleSize, 1.5), textHeightBehavior: _homeImagePad,
              style: TextStyle(fontSize: data.titleSize, height: 1.5, fontWeight: FontWeight.w600, color: context.palette.t1))),
          ]),
          if (data.caption.isNotEmpty) Text(data.caption, maxLines: 1, overflow: TextOverflow.ellipsis,
            strutStyle: _homeCardStrut(data.subtitleSize, 1.65), textHeightBehavior: _homeImagePad,
            style: TextStyle(fontSize: data.subtitleSize, height: 1.65, color: context.palette.t2)),
        ]),
      )),
    ]);
  }

  Widget _badge(String text, double font, {bool star = false}) => DecoratedBox(
    decoration: BoxDecoration(color: const Color(0xA60B0E14), borderRadius: BorderRadius.circular(99)),
    child: Padding(padding: EdgeInsets.symmetric(horizontal: data.width <= 1180 ? 5 : 8, vertical: 2),
      child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
        if (star) const Icon(Icons.star_rounded, color: Color(0xFFFFD573), size: 13),
        Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Colors.white, fontSize: font, height: 1.5, fontFeatures: AppType.numbers))),
      ])),
  );

  List<Widget> _resume(BuildContext context, String note, bool motion) {
    final width = data.width;
    final small = width <= 575, compact = width <= 1180, large = width >= 1600;
    final size = small ? 24.0 : compact ? 29.0 : large ? 36.0 : 32.0;
    return [
      const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        stops: [.48, 1], colors: [Color(0x0007090D), Color(0x9407090D)]))),
      Positioned(left: compact ? 8 : 12, bottom: small ? 10 : large ? 14 : 11,
        child: AnimatedScale(scale: motion ? 1.06 : 1, curve: Curves.easeOutCubic,
          duration: AppMotion.durationOf(context, const Duration(milliseconds: 220)),
          child: LiquidGlass(artwork: true, child: SizedBox.square(dimension: size,
            child: Icon(card.icon, size: 18, color: Colors.white))))),
      Positioned(left: size + 18, right: compact ? 8 : 11, bottom: small ? 11 : large ? 18 : 14,
        child: Align(alignment: Alignment.centerRight,
          child: _badge(note, small ? 10 : compact ? 11 : large ? 14 : 12))),
      if (card.progress case final progress?)
        Positioned(left: 11, right: 11, bottom: 4, child: LinearProgressIndicator(
          value: progress, minHeight: 3, backgroundColor: const Color(0x47FFFFFF),
          color: const Color(0xFF7CC0FF), stopIndicatorRadius: 0, borderRadius: BorderRadius.circular(6))),
    ];
  }
}
