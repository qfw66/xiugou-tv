import 'package:flutter/painting.dart';

import '../../../core/net/tmdb_image_router.dart';
import 'tmdb_artwork_image.dart';

/// Use this provider for both preloading and showing a TMDB title logo.
/// The same URL and decode bounds share one key in Flutter's ImageCache.
ImageProvider tmdbTitleLogoImage(String url, {TmdbRouteScope? scope}) => ResizeImage(
  tmdbArtworkImage(url.trim(), scope: scope),
  width: 960,
  height: 480,
  policy: ResizeImagePolicy.fit,
);
