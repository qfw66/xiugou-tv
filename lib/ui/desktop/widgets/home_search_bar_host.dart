import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shell/curtain_navigation.dart';
import 'focus_ring.dart';
import 'netflix_title_search_bar.dart';
import 'home_title_suggestions.dart';

/// 顶栏搜索栏的桥接模型。
///
/// 搜索输入用的 controller / focusNode 由主视图（`DesktopMainView`）持有——
/// 它要据此驱动搜索、分类内容与空态；而输入框本身渲染在标题栏里。两边通过
/// [homeSearchBridgeProvider] 连接：主视图发布，标题栏消费。
class HomeSearchBridge {
  final TextEditingController? searchController;
  final FocusNode? searchFocusNode;
  final bool isSearching;
  final bool searchBusy;
  final bool isAggregate;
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

  const HomeSearchBridge({
    this.searchController,
    this.searchFocusNode,
    this.isSearching = false,
    this.searchBusy = false,
    this.isAggregate = true,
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
  });
}

final homeSearchBridgeProvider = StateProvider<HomeSearchBridge>(
  (ref) => const HomeSearchBridge(),
);

/// 标题栏右侧的搜索区：主视图就绪后渲染紧凑搜索框 + 执行按钮。
///
/// 单独抽成组件的原因：生产环境的标题栏与用例（只挂 `DesktopMainView` 的
/// 那批）必须共用同一份「什么时候显示搜索框、按什么状态显示」的判断。
/// 搜索框从主视图搬到标题栏时，只改 app.dart 会让用例里的输入框凭空消失。
class HomeSearchBarHost extends ConsumerWidget {
  const HomeSearchBarHost({
    super.key,
    this.adaptive = false,
    this.loadHotTitles,
  });
  final Future<List<String>> Function()? loadHotTitles;
  final bool adaptive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.watch(homeSearchBridgeProvider);
    if (!bridge.visible ||
        bridge.searchController == null ||
        bridge.searchFocusNode == null) {
      return const SizedBox.shrink();
    }
    final submit = bridge.onSearch ?? (_) {};
    Widget field(
      ValueChanged<String> search,
      Map<ShortcutActivator, VoidCallback> shortcuts,
    ) => NetflixTitleSearchBar(
      controller: bridge.searchController!,
      focusNode: bridge.searchFocusNode!,
      onSearch: search,
      onClear: bridge.onClear ?? () {},
      isBusy: bridge.searchBusy,
      isAggregate: bridge.isAggregate,
      adaptive: adaptive,
      overArtwork: bridge.overArtwork,
      suggestionShortcuts: shortcuts,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (bridge.onSearchBack case final back?)
          FocusOutline(
            child: IconButton(
              key: const ValueKey('search-back-to-catalog'),
              tooltip: '停止搜索并返回片库',
              onPressed: back,
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              padding: EdgeInsets.zero,
            ),
          ),
        if (loadHotTitles != null &&
            bridge.destination == CurtainDestination.home &&
            !bridge.isSearching &&
            bridge.onDetailBack == null)
          HomeTitleSuggestions(
            controller: bridge.searchController!,
            focusNode: bridge.searchFocusNode!,
            load: loadHotTitles!,
            submit: submit,
            field: field,
          )
        else
          field(submit, const {}),
      ],
    );
  }
}
