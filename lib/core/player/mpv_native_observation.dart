import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

// media_kit has no public way to observe a value without its synchronous
// mpv_get_property_string callback. Use the exact library its player opened.
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';

abstract final class _NativeStrings {
  static final runtime = Platform.isWindows
      ? DynamicLibrary.open('ucrtbase.dll')
      : DynamicLibrary.process();
  static final _calloc = runtime.lookupFunction<
    Pointer<Uint8> Function(UintPtr, UintPtr),
    Pointer<Uint8> Function(int, int)
  >('calloc');
  static final _free = runtime.lookupFunction<
    Void Function(Pointer<Uint8>),
    void Function(Pointer<Uint8>)
  >('free');

  static T withString<T>(String value, T Function(Pointer<Uint8>) run) {
    final bytes = utf8.encode(value);
    final pointer = _calloc(bytes.length + 1, 1);
    if (pointer == nullptr) throw StateError('Native allocation failed');
    pointer.asTypedList(bytes.length).setAll(0, bytes);
    try {
      return run(pointer);
    } finally {
      _free(pointer);
    }
  }

  static String? read(Pointer<Uint8> pointer) {
    if (pointer == nullptr) return null;
    var length = 0;
    while (length < 65536 && pointer[length] != 0) {
      length++;
    }
    if (length == 65536) return null;
    return utf8.decode(pointer.asTypedList(length), allowMalformed: true);
  }
}

/// FFmpeg reads the CRT environment even for a non-empty mpv proxy option:
/// `no_proxy` can bypass it and an empty option can pick up `http_proxy`.
/// Remove only those variables from this process, once, before any player
/// opens. Dart's immutable Platform.environment retains inherited settings.
abstract final class MpvProxyEnvironment {
  static bool _prepared = false;
  static final Map<String, String> inherited = Platform.environment;

  static void prepare() {
    if (_prepared) return;
    // Force the Dart VM to take its snapshot before touching the CRT.
    if (inherited.isEmpty) {
      _prepared = true;
      return;
    }
    final names = ['http_proxy', 'https_proxy', 'all_proxy', 'no_proxy'];
    if (Platform.isWindows) {
      // Bundled mpv uses UCRT. Also clear MSVCRT for compatible alternate
      // Windows builds; _putenv_s updates the process block as well.
      for (final runtime in [_NativeStrings.runtime, DynamicLibrary.open('msvcrt.dll')]) {
        final put = runtime.lookupFunction<
          Int32 Function(Pointer<Uint8>, Pointer<Uint8>),
          int Function(Pointer<Uint8>, Pointer<Uint8>)
        >('_putenv_s');
        _NativeStrings.withString('', (empty) {
          for (final name in names) {
            final result = _NativeStrings.withString(name, (key) => put(key, empty));
            if (result != 0) throw StateError('Cannot isolate mpv proxy environment');
          }
        });
      }
    } else {
      final unset = _NativeStrings.runtime.lookupFunction<
        Int32 Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)
      >('unsetenv');
      for (final name in [...names, ...names.map((name) => name.toUpperCase())]) {
        if (_NativeStrings.withString(name, unset) != 0) {
          throw StateError('Cannot isolate mpv proxy environment');
        }
      }
    }
    _prepared = true;
  }

  static String? legacyProxy(Uri uri) {
    if (!_prepared) return null;
    final env = {for (final entry in inherited.entries) entry.key.toLowerCase(): entry.value};
    // FFmpeg uses http_proxy for both plain HTTP and TLS tunnels.
    final route = HttpClient.findProxyFromEnvironment(uri, environment: {
      ...env,
      if (env['http_proxy'] case final endpoint?) 'https_proxy': endpoint,
    });
    return route.startsWith('PROXY ') ? route.substring(6) : '';
  }
}

final class _MpvEvent extends Struct {
  @Int32()
  external int id;
  @Int32()
  external int error;
  @Uint64()
  external int reply;
  external Pointer<Void> data;
}

final class _MpvProperty extends Struct {
  external Pointer<Uint8> name;
  @Int32()
  external int format;
  external Pointer<Pointer<Uint8>> data;
}

/// Weak client: the owner must close it before releasing its media_kit player.
/// Only libmpv event payloads/async setters are used during playback.
final class MpvNativeObservation {
  MpvNativeObservation(int playerHandle) : this.properties(playerHandle, 'xiugou-cache', _properties);

  MpvNativeObservation.properties(int playerHandle, String clientName, this._observed) {
    if (playerHandle <= 0) throw StateError('No native player');
    _handle = _NativeStrings.withString(clientName, (name) =>
        _create(Pointer<Void>.fromAddress(playerHandle), name));
    if (_handle == nullptr) throw StateError('Cannot observe native cache');
    try {
      for (var index = 0; index < _observed.length; index++) {
        final code = _NativeStrings.withString(_observed[index], (name) =>
            _observe(_handle, index + 1, name, _string));
        if (code < 0) throw StateError('Cannot observe native cache property');
      }
    } catch (_) {
      close();
      rethrow;
    }
  }

  static final _lib = DynamicLibrary.open(NativeLibrary.path);
  static final _create = _lib.lookupFunction<
    Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>),
    Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>)
  >('mpv_create_weak_client');
  static final _observe = _lib.lookupFunction<
    Int32 Function(Pointer<Void>, Uint64, Pointer<Uint8>, Int32),
    int Function(Pointer<Void>, int, Pointer<Uint8>, int)
  >('mpv_observe_property');
  static final _wait = _lib.lookupFunction<
    Pointer<_MpvEvent> Function(Pointer<Void>, Double),
    Pointer<_MpvEvent> Function(Pointer<Void>, double)
  >('mpv_wait_event');
  static final _set = _lib.lookupFunction<
    Int32 Function(Pointer<Void>, Uint64, Pointer<Uint8>, Int32, Pointer<Int64>),
    int Function(Pointer<Void>, int, Pointer<Uint8>, int, Pointer<Int64>)
  >('mpv_set_property_async');
  static final _destroy = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('mpv_destroy');

  static const _properties = [
    'path', 'seeking', 'duration', 'file-size', 'demuxer-cache-state', 'paused-for-cache',
    'demuxer-cache-duration',
  ];
  static const _string = 1, _int64 = 4;
  static const _writeReply = 4, _propertyChange = 22, _queueOverflow = 24;
  final List<String> _observed;
  final _values = <String, String?>{};
  late Pointer<Void> _handle;
  int? _pendingBudget;
  int? appliedBudget;
  bool _overflowed = false;

  Map<String, String?> read() {
    if (_handle == nullptr || _overflowed) return const {};
    for (var count = 0; count < 64; count++) {
      final event = _wait(_handle, 0).ref;
      if (event.id == 0) break;
      if (event.id == _queueOverflow) {
        _overflowed = true;
        _values.clear();
        break;
      }
      if (event.id == _writeReply) {
        if (event.error >= 0) appliedBudget = _pendingBudget;
        _pendingBudget = null;
      }
      if (event.id != _propertyChange || event.reply < 1 ||
          event.reply > _observed.length || event.data == nullptr) {
        continue;
      }
      final data = event.data.cast<_MpvProperty>().ref;
      _values[_observed[event.reply - 1]] = data.format == _string && data.data != nullptr
          ? _NativeStrings.read(data.data.value)
          : null;
    }
    return _values;
  }

  void updateBudget(int value) {
    if (_handle == nullptr || _overflowed || _pendingBudget != null || appliedBudget == value) return;
    _NativeStrings.withString('demuxer-max-bytes', (name) {
      final bytes = _NativeStrings._calloc(1, sizeOf<Int64>()).cast<Int64>();
      if (bytes == nullptr) return;
      try {
        bytes.value = value;
        if (_set(_handle, 0, name, _int64, bytes) >= 0) _pendingBudget = value;
      } finally {
        _NativeStrings._free(bytes.cast());
      }
    });
  }

  void close() {
    if (_handle == nullptr) return;
    _destroy(_handle);
    _handle = nullptr;
  }
}
