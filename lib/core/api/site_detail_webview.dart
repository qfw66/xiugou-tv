part of 'site_detail_web.dart';

const _detailBrowser = MethodChannel('xiugou_tv/site_detail_webview');
int _nextDetailBrowserId = DateTime.now().microsecondsSinceEpoch;

Future<SiteDetailWebResult> _readVerifiedPage(
  Uri page,
  String title,
  CancelToken token,
  bool Function()? mayPresent,
  void Function()? onShown,
) async {
  SiteDetailWebResult result(SiteDetailWebStatus status) =>
      _result(page, status);
  if (!Platform.isWindows) {
    return result(SiteDetailWebStatus.browserUnavailable);
  }
  _checkCancelled(token);
  final session = {'id': ++_nextDetailBrowserId};
  var started = false, closed = false, shown = false;
  bool current() => !closed && !token.isCancelled;
  final abort = Completer<SiteDetailWebResult>();
  final cancelSubscription = token.whenCancel.asStream().listen(
    abort.completeError,
  );

  Future<SiteDetailWebResult> read() async {
    final proxy = HttpClientFactory.siteWebViewProxyFor(page);
    final root = await getApplicationCacheDirectory();
    if (!current()) return result(SiteDetailWebStatus.cancelled);
    // Evergreen can reuse this origin's browser-managed state, but never an
    // external profile or an environment created with different proxy options.
    final scope = sha256
        .convert(utf8.encode('${page.origin}\n$proxy'))
        .toString();
    final profile = Directory(p.join(root.path, 'site-detail-webview2', scope));
    await profile.create(recursive: true);
    if (!current() || mayPresent?.call() == false) {
      return result(SiteDetailWebStatus.cancelled);
    }
    started = true;
    await _detailBrowser
        .invokeMethod<void>('begin', {
          ...session,
          'url': page.toString(),
          'profileDir': profile.path,
          'proxy': proxy,
        })
        .timeout(const Duration(seconds: 20));

    final clock = Stopwatch()..start();
    var deadline = const Duration(seconds: 20);
    Duration? challengeSince;
    Duration? settledSince;
    SiteDetailWebStatus? settledStatus;
    while (current() && clock.elapsed < deadline) {
      if (shown && mayPresent?.call() == false) {
        return result(SiteDetailWebStatus.cancelled);
      }
      final raw = await _detailBrowser
          .invokeMethod<String>('poll', session)
          .timeout(const Duration(seconds: 5));
      if (!current()) return result(SiteDetailWebStatus.cancelled);
      if (raw == null || raw.length > 2 * siteDetailHtmlMaxBytes) {
        return result(SiteDetailWebStatus.unavailable);
      }
      final sample = jsonDecode(raw);
      if (sample is! Map<String, dynamic>) {
        return result(SiteDetailWebStatus.unavailable);
      }
      if (sample['state'] != 'challenge') challengeSince = null;
      switch (sample['state']) {
        case 'challenge':
          settledSince = null;
          if (!shown) {
            // A managed check may complete on its own in this very document.
            challengeSince ??= clock.elapsed;
            if (clock.elapsed - challengeSince < const Duration(seconds: 3)) {
              break;
            }
            if (mayPresent?.call() == false) {
              return result(SiteDetailWebStatus.cancelled);
            }
            await _detailBrowser
                .invokeMethod<void>('present', session)
                .timeout(const Duration(seconds: 4));
            if (!current()) return result(SiteDetailWebStatus.cancelled);
            shown = true;
            deadline = clock.elapsed + const Duration(minutes: 5);
            onShown?.call();
          }
          break;
        case 'loading':
          settledSince = null;
          break;
        case 'document':
          final markup = sample['html'];
          if (sample['origin'] != page.origin ||
              sample['path'] != page.path ||
              markup is! String ||
              markup.length > siteDetailHtmlMaxBytes) {
            return result(SiteDetailWebStatus.unavailable);
          }
          final detail = _parseMoviePage(markup, page, title);
          if (detail.status == SiteDetailWebStatus.shares) return detail;
          // A completed navigation may still be rendering the resource list.
          if (settledStatus != detail.status) settledSince = null;
          settledStatus = detail.status;
          settledSince ??= clock.elapsed;
          final settleFor = detail.status == SiteDetailWebStatus.noShares
              ? const Duration(seconds: 3)
              : const Duration(seconds: 8);
          if (clock.elapsed - settledSince >= settleFor) return detail;
          break;
        case 'cancelled':
          return result(SiteDetailWebStatus.cancelled);
        default:
          return result(SiteDetailWebStatus.unavailable);
      }
      await Future<void>.delayed(Duration(milliseconds: shown ? 700 : 350));
    }
    return result(
      !current()
          ? SiteDetailWebStatus.cancelled
          : shown
          ? SiteDetailWebStatus.verificationTimeout
          : SiteDetailWebStatus.unavailable,
    );
  }

  try {
    return await Future.any([read(), abort.future]);
  } on MissingPluginException {
    return result(SiteDetailWebStatus.browserUnavailable);
  } on PlatformException catch (error) {
    return result(switch (error.code) {
      'cancelled' => SiteDetailWebStatus.cancelled,
      'runtime_missing' => SiteDetailWebStatus.runtimeMissing,
      _ => SiteDetailWebStatus.unavailable,
    });
  } on FormatException {
    return result(SiteDetailWebStatus.unavailable);
  } on TimeoutException {
    return result(
      shown
          ? SiteDetailWebStatus.verificationTimeout
          : SiteDetailWebStatus.unavailable,
    );
  } finally {
    closed = true;
    unawaited(cancelSubscription.cancel());
    if (started) {
      try {
        await _detailBrowser
            .invokeMethod<void>('close', session)
            .timeout(const Duration(seconds: 2));
      } on Exception {
        // The window/engine may already have closed; session IDs isolate the next request.
      }
    }
  }
}
