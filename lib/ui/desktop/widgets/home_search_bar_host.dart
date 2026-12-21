import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/models/vod_models.dart' show VodSourceType;
import '../../../core/history/search_history_repository.dart';
import '../shell/curtain_navigation.dart';
import '../../theme/app_appearance.dart';
import '../../theme/app_palette.dart';
import '../../theme/liquid_glass.dart';
import '../../theme/app_tokens.dart';
import 'artwork_title_bar_style.dart';
import 'focus_ring.dart';
import 'netflix_title_search_bar.dart';
import 'home_title_suggestions.dart';

/// The main view owns editing and search commands; the mounted title host owns
/// suggestions. isSearching describes the currently visible results page.
class HomeSearchBridge {
  final TextEditingController? searchController;
  final FocusNode? searchFocusNode;
  final bool isSearching;
  final bool searchBusy;
  final bool isAggregate;
  final VodSourceType sourceType;
  final ValueChanged<String>? onSearch;
  final VoidCallback? onClear;
  final VoidCallback? onSearchBack;
  final VoidCallback? onRefresh;
  final String? verificationSiteKey;
  final VoidCallback? onRetryVerifiedSearch;
  final bool refreshBusy;
  final bool visible;
  final VoidCallback? onDetailBack;
  final CurtainDestination destination;
  final ValueChanged<CurtainDestination>? onNavigate;
  final VoidCallback? onLiveSources;
  final VoidCallback? onDefaultHome;
  final bool underlay, overArtwork;
  final Color? artworkSample;
  final ArtworkTitleBarSample? artworkRegions;
  // Scrolling the detail artwork must not republish the whole search bridge.
  final ValueListenable<ArtworkTitleBarSample?>? detailArtworkRegions;
  final SearchHistoryRepository? searchHistory;
  /// Change when the active configuration or profile changes, not on navigation.
  final Object? searchOwner;
  final VoidCallback? onSelectSearchSites;
  final String? searchSitesUnavailableReason;

  const HomeSearchBridge({
    this.searchController,
    this.searchFocusNode,
    this.isSearching = false,
    this.searchBusy = false,
    this.isAggregate = true,
    this.sourceType = VodSourceType.site,
    this.onSearch,
    this.onClear,
    this.onSearchBack,
    this.onRefresh,
    this.verificationSiteKey,
    this.onRetryVerifiedSearch,
    this.refreshBusy = false,
    this.visible = false,
    this.onDetailBack,
    this.destination = CurtainDestination.home,
    this.onNavigate,
    this.onLiveSources,
    this.onDefaultHome,
    this.underlay = false,
    this.overArtwork = false,
    this.artworkSample,
    this.artworkRegions,
    this.detailArtworkRegions,
    this.searchHistory,
    this.searchOwner,
    this.onSelectSearchSites,
    this.searchSitesUnavailableReason,
  });
}

final homeSearchBridgeProvider = StateProvider<HomeSearchBridge>(
  (ref) => const HomeSearchBridge(),
);

const double kTitleSearchBackWidth = 36;

double titleSearchCapsuleWidth(double windowWidth) => windowWidth >= 1280
    ? 420
    : windowWidth >= 1100
    ? 360
    : windowWidth >= 960
    ? 320
    : 280;

/// Shared by both appearances and kept mounted across main-window pages.
class HomeSearchBarHost extends ConsumerWidget {
  const HomeSearchBarHost({
    super.key,
    this.adaptive = false,
    this.loadHotTitles,
    this.loadHotTitlePage,
    this.loadSuggestions,
    this.page,
    this.enabled = true,
    this.searchResultsVisible = true,
  });

  /// Compatibility loader for hosts that still provide a complete title list.
  final Future<List<String>> Function()? loadHotTitles;
  final HotTitlePageLoader? loadHotTitlePage;
  final TitleSuggestionLoader? loadSuggestions;
  final Object? page;
  final bool adaptive;
  final bool enabled;
  final bool searchResultsVisible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.watch(homeSearchBridgeProvider);
    final available =
        enabled &&
        bridge.visible &&
        bridge.onSearch != null &&
        TitleBarControlScope.enabledOf(context);
    final controller = bridge.searchController;
    final focus = bridge.searchFocusNode;
    if (controller == null || focus == null) {
      return const InactiveTitleSearch();
    }
    final showBack =
        available && searchResultsVisible && bridge.isSearching && bridge.onSearchBack != null;
    return LayoutBuilder(
      builder: (context, constraints) => SizedBox(
        width: math.min(
          constraints.hasBoundedWidth ? constraints.maxWidth : double.infinity,
          titleSearchCapsuleWidth(MediaQuery.sizeOf(context).width) +
              kTitleSearchBackWidth,
        ),
        height: context.isGlass ? GlassTokens.capsuleHeight(MediaQuery.sizeOf(context).width) : 36,
        child: Row(
          children: [
            SizedBox(
              width: kTitleSearchBackWidth,
              child: showBack
                  ? ArtworkForeground(
                      builder: (context, ink) => FocusOutline(
                        color: ink?.foreground,
                        child: IconButton(
                          key: const ValueKey('search-back-to-catalog'),
                          tooltip: '停止搜索并返回片库',
                          onPressed: bridge.onSearchBack,
                          icon: Icon(
                            Icons.arrow_back_rounded,
                            size: 18,
                            color: ink?.foreground ?? context.palette.t1,
                            shadows: ink?.shadows,
                          ),
                          style: IconButton.styleFrom(
                            fixedSize: const Size(36, 36),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.standard,
                            padding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                    )
                  : null,
            ),
            Expanded(
              child: HomeTitleSuggestions(
                enabled: available,
                controller: controller,
                focusNode: focus,
                history: bridge.searchHistory,
                owner: bridge.searchOwner,
                page: (page, bridge.destination, bridge.isSearching, bridge.onDetailBack != null),
                loadSuggestions: loadSuggestions,
                loadEnabled: loadHotTitlePage != null || loadHotTitles != null,
                load: loadHotTitles ?? _emptyTitles,
                loadPage: loadHotTitlePage,
                onSelectSites: bridge.onSelectSearchSites,
                sitesUnavailableReason: bridge.searchSitesUnavailableReason,
                submit: bridge.onSearch ?? (_) {},
                field: (search, shortcuts) => NetflixTitleSearchBar(
                  controller: controller,
                  enabled: available,
                  focusNode: focus,
                  onSearch: search,
                  onClear: bridge.onClear ?? controller.clear,
                  isBusy: bridge.searchBusy,
                  isAggregate: bridge.isAggregate,
                  adaptive: adaptive,
                  overArtwork: bridge.overArtwork,
                  artworkSample: bridge.artworkSample,
                  suggestionShortcuts: shortcuts,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Future<List<String>> _emptyTitles() async => const [];
}

/// Keeps controls in the same layout while a host temporarily disables input.
class TitleBarControlScope extends InheritedWidget {
  const TitleBarControlScope({
    super.key,
    required this.enabled,
    required super.child,
  });
  final bool enabled;
  static bool enabledOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<TitleBarControlScope>()
          ?.enabled ??
      true;
  @override
  bool updateShouldNotify(TitleBarControlScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// No controller, focus target or back-button hit region without a search owner.
class InactiveTitleSearch extends StatelessWidget {
  const InactiveTitleSearch({super.key});
  @override
  Widget build(BuildContext context) => ArtworkForeground(
    builder: (context, ink) {
      final palette = context.palette;
      final classic = AppAppearance.of(context).isClassic;
      final color = (ink?.foreground ?? palette.t1).withValues(alpha: .38);
      return Semantics(
        label: '搜索全网影片',
        textField: true,
        enabled: false,
        child: ExcludeSemantics(
          child: Row(
            children: [
              const SizedBox(width: kTitleSearchBackWidth),
              Expanded(
                child: Container(
                  height: context.isGlass ? GlassTokens.capsuleHeight(MediaQuery.sizeOf(context).width) : 32,
                  decoration: context.isGlass
                      ? GlassTokens.decoration(context, radius: AppRadii.pill, artwork: ink?.isArtwork == true)
                      : BoxDecoration(
                    color: classic
                        ? Theme.of(context).brightness == Brightness.dark
                              ? const Color(0x14FFFFFF)
                              : palette.raised
                        : ink?.isArtwork == true
                        ? AppOverlay.fill
                        : palette.s2,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    border: Border.all(color: palette.ctl),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 32,
                        child: Icon(Icons.search_rounded, size: 16, color: color),
                      ),
                      Expanded(
                        child: Text(
                          '搜索全网影片…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: color, fontSize: AppType.label),
                        ),
                      ),
                      const SizedBox(width: 26),
                      SizedBox(
                        width: 26,
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 15,
                          color: color,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
