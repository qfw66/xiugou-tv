import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/windows_config_storage.dart';
import '../storage/data_restore_guard.dart';

@immutable
class SearchHistory {
  SearchHistory(Iterable<String> values)
    : entries = List.unmodifiable(_unique(values));

  static const int capacity = 30;
  final List<String> entries;

  static String identity(String value) => value.trim().toLowerCase();

  static Iterable<String> _unique(Iterable<String> values) sync* {
    final seen = <String>{};
    for (final value in values) {
      final text = value.trim();
      if (text.isEmpty || !seen.add(identity(text))) continue;
      yield text;
      if (seen.length == capacity) break;
    }
  }

  factory SearchHistory.fromJson(Object? raw) {
    if (raw is! Map || raw['version'] != 1 || raw['entries'] is! List) {
      throw const FormatException('搜索历史格式无效');
    }
    return SearchHistory((raw['entries'] as List).whereType<String>());
  }

  Map<String, Object> toJson() => {'version': 1, 'entries': entries};
  SearchHistory record(String text) => SearchHistory([text, ...entries]);
  SearchHistory remove(String text) =>
      SearchHistory(entries.where((e) => identity(e) != identity(text)));
}

/// Owns ordered search submissions and atomic persistence in the active profile.
class SearchHistoryRepository extends ChangeNotifier {
  SearchHistoryRepository({Future<Directory> Function()? directory})
    : _directory = directory ?? WindowsConfigStorage().getStorageDirectory;

  static const fileName = 'search_history.json';
  final Future<Directory> Function() _directory;
  SearchHistory _history = SearchHistory(const []);
  Future<void>? _initializing;
  Future<void> _tail = Future<void>.value();
  int _sequence = 0;
  bool _closed = false;
  bool _saveFailed = false;

  List<String> get entries => _history.entries;
  bool get saveFailed => _saveFailed;

  Future<File> _file() async =>
      File(p.join((await _directory()).path, fileName));

  Future<void> initialize() => _initializing ??= _load();

  Future<void> _load() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        _history = SearchHistory.fromJson(
          jsonDecode(await file.readAsString()),
        );
      }
    } on FormatException {
      _history = SearchHistory(const []);
    } on FileSystemException {
      _saveFailed = true;
    }
    if (!_closed) notifyListeners();
  }

  Future<void> record(String text) => text.trim().isEmpty
      ? Future<void>.value()
      : _change((current) => current.record(text));
  Future<void> remove(String text) =>
      _change((current) => current.remove(text));
  Future<void> clear() => _change((_) => SearchHistory(const []));

  Future<void> _change(SearchHistory Function(SearchHistory) update) {
    if (_closed) return Future<void>.value();
    final operation = _tail.then((_) async {
      await initialize();
      if (dataRestorePendingRestart) return;
      _history = update(_history);
      if (!_closed) notifyListeners();
      File? temporary;
      try {
        final file = await _file();
        await file.parent.create(recursive: true);
        temporary = File('${file.path}.tmp-$pid-${++_sequence}');
        await temporary.writeAsString(
          jsonEncode(_history.toJson()),
          flush: true,
        );
        if (dataRestorePendingRestart) return;
        await temporary.rename(file.path);
        _saveFailed = false;
      } on FileSystemException {
        _saveFailed = true;
      } finally {
        try {
          if (temporary != null && await temporary.exists()) {
            await temporary.delete();
          }
        } on FileSystemException {
          // The committed file remains authoritative if cleanup fails.
        }
        if (!_closed) notifyListeners();
      }
    });
    _tail = operation.catchError((Object _) {
      _saveFailed = true;
      if (!_closed) notifyListeners();
    });
    return _tail;
  }

  Future<void> flush() => _tail;

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
