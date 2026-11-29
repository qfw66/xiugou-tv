import 'dart:io';

import '../settings/models/network_preferences.dart';

/// Resolves the application policy against a request and its legacy routing.
class OutboundProxyRouting {
  const OutboundProxyRouting(this.preferences, {this.systemProxy});

  final NetworkPreferences preferences;
  final String? Function()? systemProxy;

  bool get isExplicit => preferences.proxyMode != OutboundProxyMode.legacy;

  String forRequest(Uri uri, {required String Function() legacyRoute}) {
    if (!isExplicit) return legacyRoute();
    final host = uri.host.toLowerCase();
    if (host == 'localhost' ||
        host == 'localhost.' ||
        InternetAddress.tryParse(host)?.isLoopback == true) {
      return 'DIRECT';
    }
    final proxy = switch (preferences.proxyMode) {
      OutboundProxyMode.legacy || OutboundProxyMode.direct => null,
      OutboundProxyMode.system =>
        NetworkPreferences.parseCustomProxyAddress(systemProxy?.call() ?? ''),
      OutboundProxyMode.manual => preferences.manualProxyEndpoint ??
          (throw StateError('手动代理地址无效')),
    };
    // An explicitly selected proxy never falls back to an unproxied connection.
    return proxy == null ? 'DIRECT' : 'PROXY ${proxy.authority}';
  }
}
