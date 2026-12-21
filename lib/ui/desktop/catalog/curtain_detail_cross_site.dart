part of 'vod_detail_dialog.dart';

/// Inline shortcuts for the highest-ranked candidate from each displayed site.
class _CurtainCrossSiteSection extends _CrossSiteDetailSection {
  const _CurtainCrossSiteSection({
    super.key,
    required super.target,
    required super.search,
    required super.load,
    required super.open,
    required super.onCountChanged,
  });

  @override
  State<_CrossSiteDetailSection> createState() => _CurtainCrossSiteState();
}

class _CurtainCrossSiteState extends _CrossSiteDetailSectionState {
  @override
  Widget build(BuildContext context) {
    final result = _result;
    final entry = super.build(context);
    if (result == null || result.candidates.isEmpty) {
      return entry;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.sm,
      children: [
        entry,
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final font = MediaQuery.textScalerOf(context).scale(AppType.body);
            final gap = context.isGlass ? 14.0 : AppSpacing.md;
            final cols = context.isGlass
                ? (width / (font * 18)).floor().clamp(1, MediaQuery.sizeOf(context).width < 980 ? 2 : 3)
                : (width / (font * 24)).floor().clamp(1, 3);
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final candidate in _inlineCandidates(result))
                  SizedBox(
                    width: (width - (cols - 1) * gap) / cols,
                    child: _card(candidate),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _card(CrossSiteDetailCandidate candidate) {
    final p = context.palette;
    final item = candidate.item;
    final site = _firstText([candidate.site.name]) ?? candidate.site.key;
    final metadata = [item.name, item.year, item.director ?? item.actor, item.remarks]
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .join(' · ');
    return Container(
      decoration: context.isGlass ? GlassTokens.decoration(context, radius: 22) : BoxDecoration(
        color: p.s1,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      padding: context.isGlass
          ? const EdgeInsets.symmetric(horizontal: 21, vertical: 18)
          : const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: context.isGlass ? 8 : AppSpacing.xs,
        children: [
          Text(
            site,
            style: Theme.of(context).textTheme.titleSmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (metadata.isNotEmpty)
            Text(
              metadata,
              style: TextStyle(color: p.t2),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          Semantics(
            label: site,
            child: CurtainButton(
              key: ValueKey((
                'curtain-detail-site',
                candidate.site.key,
                item.id,
              )),
              label: '换到此站',
              variant: CurtainButtonVariant.secondary,
              onPressed: _opening != null
                  ? null
                  : () => _openCandidate(candidate),
            ),
          ),
        ],
      ),
    );
  }
}
