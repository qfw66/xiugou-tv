import 'dart:async';
import 'dart:io';

import '../api/models/vod_models.dart';
import '../config/config_credentials.dart';
import '../config/config_repository.dart';
import '../config/models/config_snapshot.dart';
import '../config/models/desktop_window_config.dart';
import '../config/models/history_record.dart';
import '../config/models/home_site_preference.dart';
import '../config/models/vod_config.dart';
import '../config/windows_config_storage.dart';
import '../history/search_history_repository.dart';
import '../settings/models/appearance_preferences.dart';
import '../settings/models/config_source_entry.dart';
import '../settings/models/desktop_controls_preferences.dart';
import '../settings/models/history_preferences.dart';
import '../settings/models/network_preferences.dart';
import '../settings/models/play_skip_preferences.dart';
import '../settings/models/search_preferences.dart';
import '../settings/models/self_check_preferences.dart';
import '../settings/models/startup_preferences.dart';
import '../settings/settings_repository.dart';
import '../settings/settings_storage.dart';
import 'detached_playback_protocol.dart';
import 'models/player_settings.dart';
import 'models/track_info.dart';
import 'track_selection_preference.dart';
import 'track_selection_preference_store.dart';

/// All windows share the main process's serialized preference writes.
class DetachedTrackPreferenceStore implements TrackSelectionPreferenceStore {
  DetachedTrackPreferenceStore(this.request);
  final PlaybackRpcHandler request;

  @override
  Future<TrackSelectionPreferences?> read(String key) async {
    final raw = await request('tracks.read', {'key': key});
    return raw == null ? null : TrackSelectionPreferences.fromJson(raw);
  }

  @override
  Future<void> write(String key, TrackType type, TrackSelectionIntent? intent) async {
    await request('tracks.write', {
      'key': key, 'type': type.name, 'intent': intent?.toJson(),
    });
  }

  @override
  Future<void> flush() async {
    await request('tracks.flush', {});
  }

  static Future<Object?> handle(TrackSelectionPreferenceStore store,
      String method, Map<String, dynamic> args) async {
    switch (method) {
      case 'tracks.read':
        return (await store.read(args['key'] as String))?.toJson();
      case 'tracks.write':
        await store.write(
          args['key'] as String,
          TrackType.values.byName(args['type'] as String),
          args['intent'] == null ? null : TrackSelectionIntent.fromJson(args['intent']),
        );
        return true;
      case 'tracks.flush':
        await store.flush();
        return true;
      default:
        throw const FormatException('未知轨道偏好操作');
    }
  }
}

/// A playback process has an in-memory snapshot; it never opens the user's files.
class DetachedConfigStorage extends WindowsConfigStorage {
  DetachedConfigStorage(this.snapshot);
  final Map<String, dynamic> snapshot;
  final _history = <HistoryRecord>[];
  @override
  Future<ConfigSnapshot?> readCurrentConfig() async => null;
  @override
  Future<VodConfig?> readCachedVodConfig() async => VodConfig.fromJson(playbackMap(snapshot['config']));
  @override
  Future<DesktopWindowConfig> readWindowConfig() async => const DesktopWindowConfig();
  @override
  Future<List<HistoryRecord>> readHistory() async => [
    for (final row in snapshot['history'] as List? ?? const []) HistoryRecord.fromJson(playbackMap(row)),
  ];
  @override
  Future<List<VodItem>> readFavorites() async => const [];
  @override
  Future<List<Live>> readLiveFavorites() async => const [];
  @override
  Future<List<ConfigCredentials>> readConfigCredentials() async => const [];
  @override
  Future<Map<String, HomeSitePreference>> readHomeSitePreferences() async => {};
  @override
  Future<void> saveWindowConfig(DesktopWindowConfig config) async {}
  @override
  Future<void> saveHistory(List<HistoryRecord> records) async {
    _history..clear()..addAll(records);
  }
  @override
  Future<void> saveFavorites(List<VodItem> items) async {}
  @override
  Future<void> saveLiveFavorites(List<Live> items) async {}
  @override
  Future<void> saveCurrentConfig(ConfigSnapshot snapshot) async {}
  @override
  Future<void> saveCachedVodConfig(String rawConfigContent) async {}
  @override
  Future<void> saveConfigCredentials(List<ConfigCredentials> credentials) async {}
  @override
  Future<void> saveHomeSitePreferences(Map<String, HomeSitePreference> preferences) async {}
  @override
  Future<Directory> getStorageDirectory() => Future.error(StateError('播放窗口没有持久化目录'));
}

class DetachedConfigRepository extends ConfigRepository {
  DetachedConfigRepository(this.snapshot, this.request)
      : super(storage: DetachedConfigStorage(snapshot));
  final Map<String, dynamic> snapshot;
  final PlaybackRpcHandler request;
  @override
  String? get currentConfigIdentity => snapshot['configIdentity'] as String?;
  @override
  Future<void> addHistory(HistoryRecord record) async {
    await request('history.add', {'record': record.toJson()});
    await super.addHistory(record);
  }
  @override
  Future<bool> updateHistoryProgress(String id, {required int positionMs, required int durationMs}) async {
    await request('history.progress', {'id': id, 'positionMs': positionMs, 'durationMs': durationMs});
    return super.updateHistoryProgress(id, positionMs: positionMs, durationMs: durationMs);
  }
  @override
  Future<void> updateHistorySource(String id, {required String sourceName,
      required String playUrl, required String episodeUrl, String? siteKey, String? siteName}) async {
    await request('history.source', {'id': id, 'sourceName': sourceName,
      'playUrl': playUrl, 'episodeUrl': episodeUrl, 'siteKey': siteKey, 'siteName': siteName});
    await super.updateHistorySource(id, sourceName: sourceName, playUrl: playUrl,
      episodeUrl: episodeUrl, siteKey: siteKey, siteName: siteName);
  }
}

class DetachedSettingsRepository extends SettingsRepository {
  DetachedSettingsRepository(this.windowStorage) : super(storage: windowStorage);
  final DetachedSettingsStorage windowStorage;

  /// Apply just this control to the owner's latest settings. The owner's
  /// preference broadcast updates this window and any other active players.
  @override
  Future<void> updateIntroDb(bool selected, {String? category}) async {
    await windowStorage.request('settings.introDb', {
      'selected': selected,
      if (category != null) 'category': category,
    });
  }

  @override
  Future<void> editDanmakuWord({String? previous, bool? wasEnabled, String? word, bool enabled = true}) async {
    final error = await windowStorage.request('settings.danmakuWord', {
      'previous': previous, 'wasEnabled': wasEnabled, 'word': word, 'enabled': enabled,
    });
    if (error is String) throw FormatException(error);
    // The owner broadcasts its authoritative preferences to this window.
  }
}

PlayerSettings applyDetachedPlayerPatch(PlayerSettings current, Map<String, dynamic> patch) {
  final danmaku = playbackMap(patch['danmaku'])..remove('personalWords');
  final osd = playbackMap(patch['cornerOsd']);
  return PlayerSettings.fromJson({...current.toJson(), ...patch,
    if (osd.isNotEmpty) 'cornerOsd': {
      ...current.cornerOsd.toJson(),
      ...osd,
      'corners': {
        for (final field in OsdField.values)
          field.name: current.cornerOsd.cornerOf(field).name,
        ...playbackMap(osd['corners']),
      },
    },
    'danmaku': {...current.danmaku.toJson(), ...danmaku},
  });
}

class DetachedSettingsStorage implements SettingsStorage {
  static Map<String, dynamic> appearanceSnapshot(SettingsRepository owner) =>
      owner.appearancePreferences
          .withProfile(owner.activeAppearanceProfile)
          .withThemeFrom(owner.activeThemePreferences)
          .toJson();

  DetachedSettingsStorage(this.snapshot, this.request);
  Map<String, dynamic> snapshot;
  final PlaybackRpcHandler request;
  bool synchronizing = false;
  Map<String, dynamic> get _player => playbackMap(snapshot['player']);
  @override
  Future<PlayerSettings?> readPlayerSettings() async => PlayerSettings.fromJson(_player);
  @override
  Future<void> savePlayerSettings(PlayerSettings settings) async {
    final next = settings.toJson();
    if (synchronizing) {
      snapshot['player'] = next;
      return;
    }
    final old = _player;
    final oldDanmaku = playbackMap(old['danmaku']);
    final danmaku = {for (final entry in settings.danmaku.toJson().entries)
      if (entry.key != 'personalWords' && entry.value != oldDanmaku[entry.key]) entry.key: entry.value};
    // 主窗口可能同时调整其他字段，独立窗口只回传本次修改的位置和偏好。
    final before = CornerOsdSettings.fromJson(old['cornerOsd']);
    final osd = settings.cornerOsd;
    final corners = {
      for (final field in OsdField.values)
        if (before.cornerOf(field) != osd.cornerOf(field))
          field.name: osd.cornerOf(field).name,
    };
    final patch = {for (final entry in next.entries)
      if (entry.key != 'danmaku' && entry.key != 'cornerOsd' &&
          entry.value.toString() != old[entry.key].toString()) entry.key: entry.value,
      if (before != osd) 'cornerOsd': {
        if (before.enabled != osd.enabled) 'enabled': osd.enabled,
        if (before.fontSize != osd.fontSize) 'fontSize': osd.fontSize,
        if (corners.isNotEmpty) 'corners': corners,
      },
      if (danmaku.isNotEmpty) 'danmaku': danmaku};
    if (patch.isEmpty) return;
    final previousSnapshot = snapshot;
    await request('settings.player', {'patch': patch});
    if (identical(previousSnapshot, snapshot)) {
      snapshot['player'] = applyDetachedPlayerPatch(PlayerSettings.fromJson(_player), patch).toJson();
    }
  }
  @override
  Future<List<ConfigSourceEntry>?> readConfigSources() async => const [];
  @override
  Future<StartupPreferences?> readStartupPreferences() async => const StartupPreferences();
  @override
  Future<SearchPreferences?> readSearchPreferences() async => SearchPreferences.fromJson(playbackMap(snapshot['searchPreferences']));
  @override
  Future<HistoryPreferences?> readHistoryPreferences() async => HistoryPreferences.fromJson(playbackMap(snapshot['historyPreferences']));
  @override
  Future<SelfCheckPreferences?> readSelfCheckPreferences() async => const SelfCheckPreferences();
  @override
  Future<PlaySkipPreferences?> readPlaySkipPreferences() async => PlaySkipPreferences.fromJson(playbackMap(snapshot['playSkip']));
  @override
  Future<AppearancePreferences?> readAppearancePreferences() async => AppearancePreferences.fromJson(playbackMap(snapshot['appearance']));
  @override
  Future<NetworkPreferences?> readNetworkPreferences() async => NetworkPreferences.fromJson(playbackMap(snapshot['network']));
  @override
  Future<DesktopControlsPreferences?> readDesktopControlsPreferences() async =>
      DesktopControlsPreferences.defaults.copyWith(closeBehavior: DesktopCloseBehavior.exit);
  @override
  Future<void> savePlaySkipPreferences(PlaySkipPreferences value) async {
    if (!synchronizing) await request('settings.playSkip', {'value': value.toJson()});
    snapshot['playSkip'] = value.toJson();
  }
  @override
  dynamic noSuchMethod(Invocation invocation) {
    // All other settings belong to the main window. Never write a local file.
    throw UnsupportedError('请在主窗口修改此设置');
  }
}

class DetachedSearchHistory extends SearchHistoryRepository {
  DetachedSearchHistory(this.request);
  final PlaybackRpcHandler request;
  List<String> _entries = const [];
  void synchronize(Iterable<String> entries) {
    _entries = List.unmodifiable(entries);
    notifyListeners();
  }
  @override
  List<String> get entries => _entries;
  @override
  bool get saveFailed => false;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> record(String text) async => request('search.history.record', {'text': text});
  @override
  Future<void> remove(String text) async => request('search.history.remove', {'text': text});
  @override
  Future<void> clear() async => request('search.history.clear', {});
  @override
  Future<void> flush() async {}
}
