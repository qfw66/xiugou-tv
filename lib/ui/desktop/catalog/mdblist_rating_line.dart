import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/material.dart';

import '../../../core/api/mdblist_repository.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_tokens.dart';

typedef MdblistRatingsLoader =
    Future<List<MdblistRating>> Function(
      int tmdbId,
      String mediaType,
      CancelToken cancel,
    );

class MdblistRatingLine extends StatefulWidget {
  const MdblistRatingLine({
    super.key,
    required this.tmdbId,
    required this.mediaType,
    required this.load,
    this.primaryScore,
  });

  final int tmdbId;
  final String mediaType;
  final MdblistRatingsLoader load;
  final String? primaryScore;

  @override
  State<MdblistRatingLine> createState() => _MdblistRatingLineState();
}

class _MdblistRatingLineState extends State<MdblistRatingLine> {
  late CancelToken _cancel;
  late Future<List<MdblistRating>> _ratings;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _cancel = CancelToken();
    _ratings = Future.sync(
      () => widget.load(widget.tmdbId, widget.mediaType, _cancel),
    );
  }

  @override
  void didUpdateWidget(covariant MdblistRatingLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tmdbId != widget.tmdbId ||
        oldWidget.mediaType != widget.mediaType) {
      _cancel.cancel();
      _start();
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<MdblistRating>>(
    future: _ratings,
    builder: (_, snapshot) => DetailRatingStrip(
      primaryScore: widget.primaryScore,
      ratings: snapshot.connectionState == ConnectionState.done
          ? snapshot.data ?? const []
          : const [],
    ),
  );
}

class DetailRatingStrip extends StatelessWidget {
  const DetailRatingStrip({
    super.key,
    this.primaryScore,
    this.ratings = const [],
  });

  final String? primaryScore;
  final List<MdblistRating> ratings;

  @override
  Widget build(BuildContext context) {
    final primary = primaryScore?.trim() ?? '';
    if (primary.isEmpty && ratings.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Wrap(
        key: const ValueKey('mdblist-rating-line'),
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (primary.isNotEmpty)
            _ScoreBadge(
              icon: Icons.star_rounded,
              value: primary,
              label: '评分',
              primary: true,
            ),
          for (final rating in ratings)
            Tooltip(
              message:
                  '${rating.label}: ${rating.value}${rating.votes == null ? '' : ' · ${rating.votes} 票'}',
              excludeFromSemantics: true,
              child: Semantics(
                label:
                    'MDBList，${rating.label} ${rating.value}${rating.votes == null ? '' : '，${rating.votes} 票'}',
                excludeSemantics: true,
                child: _ScoreBadge(
                  icon: switch (rating.source) {
                    'audience' => Icons.people_outline_rounded,
                    'metacritic' ||
                    'tomatoes' ||
                    'rogerebert' => Icons.rate_review_outlined,
                    _ => Icons.movie_outlined,
                  },
                  label: rating.label,
                  value: rating.value,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({
    required this.icon,
    required this.label,
    required this.value,
    this.primary = false,
  });
  final IconData icon;
  final String label;
  final String value;
  final bool primary;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      color: primary ? AppOverlay.star : AppOverlay.panel,
      shape: StadiumBorder(
        side: BorderSide(color: primary ? AppOverlay.star : AppOverlay.line),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 4,
      ),
      child: DefaultTextStyle(
        style: TextStyle(
          color: primary ? AppOverlay.ink : AppOverlay.foreground,
          fontSize: AppType.caption,
          height: 1.3,
          fontFeatures: AppType.numbers,
        ),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Icon(
              icon,
              size: 14,
              color: primary ? AppOverlay.ink : AppOverlay.star,
            ),
            Text(label),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    ),
  );
}
