import 'dart:io';

/// Only the small media playlist is local. mpv opens the same HTTP(S) segments
/// with the original media headers and proxy. Each consumer owns its directory.
class HlsPlaybackFile {
  HlsPlaybackFile._(this._directory, this.path);

  final Directory _directory;
  final String path;

  static Future<HlsPlaybackFile> create(String contents) async {
    final directory = await Directory.systemTemp.createTemp('xiugou-vod-');
    final file = File.fromUri(directory.uri.resolve('index.m3u8'));
    final handle = HlsPlaybackFile._(directory, file.path);
    try {
      await file.writeAsString(contents);
      return handle;
    } catch (_) {
      await handle.close();
      rethrow;
    }
  }

  Future<void> close() async {
    // A retiring thumbnail decoder may still hold a Windows file handle.
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        await _directory.delete(recursive: true);
        return;
      } on FileSystemException {
        if (!await _directory.exists()) return;
        await Future<void>.delayed(Duration(milliseconds: 100 << attempt));
      }
    }
  }
}
