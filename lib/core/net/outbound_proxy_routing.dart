import 'dart:io';

import '../settings/models/network_preferences.dart';
import 'windows_manual_proxy.dart';

/// Resolves the saved application policy for an outbound request.
class OutboundProxyRouting {
  OutboundProxyRouting(this.preferences, {String? Function()? systemProxy})
    : systemProxyServer = preferences.proxyMode == OutboundProxyMode.system
          ? (systemProxy ?? WindowsManualProxy.cachedServer)()
          : null;

  final NetworkPreferences preferences;
  final String? systemProxyServer;

  bool get isExplicit => preferences.proxyMode != OutboundProxyMode.legacy;

  Map<String, String> companionPolicy({String? legacyProxy}) {
    Uri? endpoint(String scheme) => switch (preferences.proxyMode) {
      OutboundProxyMode.legacy => NetworkPreferences.parseCustomProxyAddress(
        legacyProxy ?? '',
      ),
      OutboundProxyMode.direct => null,
      OutboundProxyMode.manual =>
        preferences.manualProxyEndpoint ?? (throw StateError('手动代理地址无效')),
      OutboundProxyMode.system => WindowsManualProxy.endpointFor(
        Uri.parse('$scheme://outbound.example/'),
        systemProxyServer,
      ),
    };
    return {
      'mode': preferences.proxyMode.name,
      'http': endpoint('http')?.authority ?? '',
      'https': endpoint('https')?.authority ?? '',
    };
  }

  static bool isLoopback(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host == 'localhost' ||
        host == 'localhost.' ||
        host.endsWith('.localhost') ||
        host.endsWith('.localhost.')) {
      return true;
    }
    final address = InternetAddress.tryParse(host);
    if (address == null) return false;
    if (address.isLoopback) return true;
    final bytes = address.rawAddress;
    return bytes.length == 16 &&
        bytes[10] == 255 &&
        bytes[11] == 255 &&
        bytes[12] == 127 &&
        bytes.take(10).every((byte) => byte == 0);
  }

  String forRequest(Uri uri, {required String Function() legacyRoute}) {
    if (!isExplicit) return legacyRoute();
    if (isLoopback(uri)) return 'DIRECT';
    final proxy = switch (preferences.proxyMode) {
      OutboundProxyMode.legacy || OutboundProxyMode.direct => null,
      OutboundProxyMode.system => WindowsManualProxy.endpointFor(
        uri,
        systemProxyServer,
      ),
      OutboundProxyMode.manual =>
        preferences.manualProxyEndpoint ?? (throw StateError('手动代理地址无效')),
    };
    // An explicitly selected proxy never falls back to an unproxied connection.
    return proxy == null ? 'DIRECT' : 'PROXY ${proxy.authority}';
  }
}
