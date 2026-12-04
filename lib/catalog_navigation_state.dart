part of 'app.dart';

/// Search owns the result fields temporarily; its mounted origin retains scroll
/// and folder state until the same configuration returns.
class _CatalogReturnState {
  _CatalogReturnState(_DesktopMainViewState v)
      : configuration = v.ref.read(configRepositoryProvider).currentVodConfig,
        siteIdentity = v._currentSiteIdentity(),
        items = List.of(v._items), categories = v._categories,
        category = v._selectedCategory, filters = v._siteFilters,
        siteHome = v._siteHomeOpen, homeCollection = v._homeCollectionOpen,
        library = v._libraryOpen, folder = v._folderRoot,
        error = v._errorMessage, loading = v._isLoading,
        categoryPage = v._categoryPage, categoryHasMore = v._categoryHasMore,
        categoryPageKey = v._categoryPageKey, categorySeen = Set.of(v._categorySeenKeys),
        doubanStart = v._doubanNextStart, doubanHasMore = v._doubanHasMore,
        doubanCollection = v._doubanCollection;

  final VodConfig configuration;
  final String? siteIdentity;
  final List<VodItem> items;
  final List<VodCategory> categories;
  final VodCategory? category;
  final Map<String, List<VodFilter>> filters;
  final bool siteHome, homeCollection, library, loading;
  final ({Site site, VodItem item, Map<String, String> extend})? folder;
  final String? error;
  final int categoryPage, doubanStart;
  final bool categoryHasMore, doubanHasMore;
  final String? categoryPageKey, doubanCollection;
  final Set<String> categorySeen;

  bool matches(_DesktopMainViewState v) =>
      identical(configuration, v.ref.read(configRepositoryProvider).currentVodConfig) &&
      siteIdentity == v._currentSiteIdentity();

  void restore(_DesktopMainViewState v) {
    v._items = items;
    v._categories = categories;
    v._selectedCategory = category;
    v._siteFilters = filters;
    v._siteHomeOpen = siteHome;
    v._homeCollectionOpen = homeCollection;
    v._libraryOpen = library;
    v._folderRoot = folder;
    v._errorMessage = error;
    v._isLoading = false;
    v._siteSwitchLoading = false;
    v._categoryPage = categoryPage;
    v._categoryHasMore = categoryHasMore;
    v._categoryPageKey = categoryPageKey;
    v._categoryLoadingMore = false;
    v._categorySeenKeys..clear()..addAll(categorySeen);
    v._doubanNextStart = doubanStart;
    v._doubanHasMore = doubanHasMore;
    v._doubanCollection = doubanCollection;
    v._doubanLoadingMore = false;
  }
}
