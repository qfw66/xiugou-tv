import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import '../settings/models/network_preferences.dart';

final class _CurrentUserProxyConfig extends Struct {
  @Int32()
  external int autoDetect;
  external Pointer<Uint16> autoConfigUrl;
  external Pointer<Uint16> proxy;
  external Pointer<Uint16> proxyBypass;
}

/// The current user's Windows manual proxy, not the WinHTTP default proxy.
abstract final class WindowsManualProxy {
  static String? _cachedServer;
  static Future<String?>? _refreshing;

  static String? cachedServer() => _cachedServer;

  static Future<String?> refreshServer() {
    final pending = _refreshing;
    if (pending != null) return pending;
    return _refreshing = Isolate.run<String?>(readServer)
        .then((server) {
          _cachedServer = server;
          return server;
        })
        .catchError((Object _) => _cachedServer)
        .whenComplete(() {
          _refreshing = null;
        });
  }

  static final _getCurrentUserProxyConfig = DynamicLibrary.open('winhttp.dll')
      .lookupFunction<
        Int32 Function(Pointer<_CurrentUserProxyConfig>),
        int Function(Pointer<_CurrentUserProxyConfig>)
      >('WinHttpGetIEProxyConfigForCurrentUser');
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _alloc = _kernel
      .lookupFunction<
        Pointer<Void> Function(Uint32, UintPtr),
        Pointer<Void> Function(int, int)
      >('GlobalAlloc');
  static final _free = _kernel
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('GlobalFree');

  /// Reads the manual server string without evaluating PAC or making a request.
  static String? readServer() {
    if (!Platform.isWindows) return null;
    try {
      const gptr = 0x40; // Fixed allocation, zero-initialized.
      final config = _alloc(
        gptr,
        sizeOf<_CurrentUserProxyConfig>(),
      ).cast<_CurrentUserProxyConfig>();
      if (config == nullptr) return null;
      try {
        if (_getCurrentUserProxyConfig(config) == 0) return null;
        final settings = config.ref;
        try {
          final proxy = settings.proxy;
          if (proxy == nullptr) return null;
          var length = 0;
          while (proxy[length] != 0) {
            length++;
          }
          return String.fromCharCodes(proxy.asTypedList(length));
        } finally {
          // The API returns all three strings as GlobalFree-owned allocations.
          for (final pointer in [
            settings.proxy,
            settings.proxyBypass,
            settings.autoConfigUrl,
          ]) {
            if (pointer != nullptr) _free(pointer.cast());
          }
        }
      } finally {
        _free(config.cast());
      }
    } catch (_) {
      // No readable manual settings; do not substitute WinHTTP, PAC or env.
      return null;
    }
  }

  static Uri? endpointFor(Uri target, String? server) {
    if (server == null ||
        (!target.isScheme('http') && !target.isScheme('https'))) {
      return null;
    }
    var value = server.trim();
    if (value.contains('=')) {
      // The keys describe the destination protocol, not the proxy transport.
      String? selected;
      String? other;
      for (final entry in value.split(';')) {
        final equals = entry.indexOf('=');
        if (equals <= 0) continue;
        final protocol = entry.substring(0, equals).trim().toLowerCase();
        if (protocol != 'http' && protocol != 'https') continue;
        final endpoint = entry.substring(equals + 1).trim();
        if (protocol == target.scheme) {
          selected = endpoint;
        } else {
          other = endpoint;
        }
      }
      // Keep the existing route for settings that list only one protocol.
      value = selected ?? other ?? '';
    }
    if (value.toLowerCase().startsWith('http://')) value = value.substring(7);
    if (value.endsWith('/')) value = value.substring(0, value.length - 1);
    return NetworkPreferences.parseCustomProxyAddress(value);
  }
}
