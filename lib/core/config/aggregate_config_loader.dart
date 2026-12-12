import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'config_decoder.dart';
import 'models/source_context.dart';
import 'models/vod_config.dart';

class AggregateDocument {
  const AggregateDocument(this.rawContent, {this.baseUrl, this.localPackageRoot});
  final String rawContent;
  final String? baseUrl;
  final String? localPackageRoot;
}

class AggregateImportIssue {
  const AggregateImportIssue(this.label, this.reason, {this.location});
  final String label;
  final String reason;
  final String? location;
}

class AggregateImportReport {
  const AggregateImportReport({required this.leaves, required this.issues,
    required this.emptyBranches, required this.documents, required this.bytes,
    required this.sites, this.retainedBranches = const []});
  final List<ConfigLeaf> leaves;
  final List<AggregateImportIssue> issues;
  final List<String> emptyBranches;
  final List<String> retainedBranches;
  final int documents;
  final int bytes;
  final int sites;
  bool get needsReview => issues.isNotEmpty || retainedBranches.isNotEmpty;
}

class AggregateImportLimit implements Exception {
  const AggregateImportLimit(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The session owns cancellation and the explicit decision to accept a partial import.
class AggregateImportSession {
  AggregateImportSession(this.cancelToken);
  final CancelToken cancelToken;
  final StreamController<void> _changes = StreamController.broadcast();
  final Completer<bool> _decision = Completer<bool>();
  int documents = 0;
  int bytes = 0;
  int sites = 0;
  AggregateImportReport? report;
  bool finished = false;
  bool committing = false;
  Stream<void> get changes => _changes.stream;
  void update(int documents, int bytes, int sites) {
    this.documents = documents;
    this.bytes = bytes;
    this.sites = sites;
    if (!_changes.isClosed) _changes.add(null);
  }
  Future<bool> review(AggregateImportReport value) async {
    report = value;
    update(documents, bytes, sites);
    return Future.any([_decision.future, cancelToken.whenCancel.then((_) => false)]);
  }
  void applySuccessful() {
    if (!_decision.isCompleted) _decision.complete(true);
  }
  void cancel() {
    if (!committing) cancelToken.cancel('已取消多仓导入');
    if (!_decision.isCompleted) _decision.complete(false);
  }
  void finish() {
    finished = true;
    update(documents, bytes, sites);
    unawaited(_changes.close());
  }
}

/// Bounded fetches with depth-first output order. A repeated leaf is not a cycle;
/// only an edge to a document on the current ancestry is a cycle.
class AggregateConfigLoader {
  AggregateConfigLoader({required this.fetch, required this.cancelToken,
    required this.parse, this.normalize, this.onProgress,
    this.maxDepth = 8, this.maxDocuments = 256,
    this.maxBytes = 32 * 1024 * 1024, this.maxSites = 10000,
    this.concurrency = 4});
  final Future<AggregateDocument> Function(String location, String? localPackageRoot) fetch;
  final VodConfig Function(String raw) parse;
  final String Function(String location)? normalize;
  final CancelToken cancelToken;
  final void Function(int documents, int bytes, int sites)? onProgress;
  final int maxDepth, maxDocuments, maxBytes, maxSites, concurrency;
  final Map<String, Future<({AggregateDocument? document, Object? error})>> _documents = {};
  final Set<String> _visited = {};
  final List<ConfigLeaf> _leaves = [];
  final List<AggregateImportIssue> _issues = [];
  final List<String> _empty = [];
  final List<Completer<void>> _queue = [];
  int _active = 0, _bytes = 0, _sites = 0;
  AggregateImportLimit? _limit;

  void _check() {
    if (cancelToken.isCancelled) throw cancelToken.cancelError!;
    if (_limit != null) throw _limit!;
  }
  Never _exceeded(String message) {
    _limit = AggregateImportLimit(message);
    throw _limit!;
  }
  void _progress() => onProgress?.call(_documents.length, _bytes, _sites);

  Future<({AggregateDocument? document, Object? error})> _load(
      String location, String? root, [AggregateDocument? supplied]) {
    final cached = _documents[location];
    if (cached != null) return cached;
    _check();
    if (_documents.length >= maxDocuments) _exceeded('多仓导入超过 $maxDocuments 个文档，未应用');
    final future = () async {
      try {
        if (_active >= concurrency) {
          final turn = Completer<void>();
          _queue.add(turn);
          await turn.future;
        } else {
          _active++;
        }
        try {
          _check();
          final doc = supplied ?? await fetch(location, root);
          _check();
          _bytes += utf8.encode(doc.rawContent).length;
          if (_bytes > maxBytes) _exceeded('多仓导入正文超过 $maxBytes 字节，未应用');
          _progress();
          return (document: doc, error: null);
        } finally {
          if (_queue.isEmpty) { _active--; } else { _queue.removeAt(0).complete(); }
        }
      } catch (error) {
        return (document: null, error: error);
      }
    }();
    _documents[location] = future;
    return future;
  }

  Future<AggregateImportReport> load(String location, {
    AggregateDocument? document, String label = '主配置'}) async {
    await _visit(location, label, const [], const {}, 0,
        document?.localPackageRoot, supplied: document);
    _check();
    return AggregateImportReport(leaves: List.unmodifiable(_leaves),
      issues: List.unmodifiable(_issues), emptyBranches: List.unmodifiable(_empty),
      documents: _documents.length, bytes: _bytes, sites: _sites);
  }

  Future<void> _visit(String location, String label, List<String> path,
      Set<String> ancestry, int depth, String? root, {AggregateDocument? supplied}) async {
    _check();
    if (depth > maxDepth) _exceeded('多仓导入超过 $maxDepth 层，未应用');
    if (ancestry.contains(location)) {
      _issues.add(AggregateImportIssue(label, '循环引用', location: location));
      return;
    }
    if (!_visited.add(location)) return;
    final result = await _load(location, root, supplied);
    _check();
    final doc = result.document;
    if (doc == null) {
      _issues.add(AggregateImportIssue(label, _errorText(result.error!), location: location));
      return;
    }
    final children = <({String location, String label})>[];
    try {
      final decoded = ConfigDecoder.decode(doc.rawContent);
      final config = parse(doc.rawContent);
      if (decoded is Map) {
        final urls = decoded['urls'];
        final sites = decoded['sites'];
        for (final entry in <dynamic>[
          if (urls is List) ...urls,
          if (sites is List) ...sites.whereType<Map>().where(Site.isConfigReference),
        ]) {
          final url = (entry is Map ? entry['url'] : entry)?.toString().trim() ?? '';
          if (url.isEmpty) continue;
          final name = entry is Map ? entry['name']?.toString().trim() : null;
          final base = doc.baseUrl;
          final target = base == null ? url : Uri.parse(base).resolve(url).toString();
          children.add((location: normalize?.call(target) ?? target,
              label: name == null || name.isEmpty ? '子仓 ${children.length + 1}' : name));
        }
      }
      _sites += config.sites.length;
      if (_sites > maxSites) _exceeded('多仓导入超过 $maxSites 个站点，未应用');
      if (config.sites.isNotEmpty) {
        _leaves.add(ConfigLeaf(identity: SourceContext.documentIdentity(location),
          location: location, label: label, rawContent: doc.rawContent,
          baseUrl: doc.baseUrl, localPackageRoot: doc.localPackageRoot, path: path));
      } else if (children.isEmpty) {
        _empty.add(label);
      }
      _progress();
    } on AggregateImportLimit { rethrow; }
    catch (error) {
      _issues.add(AggregateImportIssue(label, _errorText(error), location: location));
      return;
    }
    final nextAncestry = {...ancestry, location};
    if (children.isNotEmpty && depth >= maxDepth) _exceeded('多仓导入超过 $maxDepth 层，未应用');
    for (final child in children) {
      if (!nextAncestry.contains(child.location)) {
        _load(child.location, doc.localPackageRoot);
      }
    }
    for (final child in children) {
      await _visit(child.location, child.label, [...path, child.location],
          nextAncestry, depth + 1, doc.localPackageRoot);
    }
  }

  static String _errorText(Object error) {
    if (error is DioException) {
      return error.response?.statusCode == null
          ? '请求失败或超时' : 'HTTP ${error.response!.statusCode}';
    }
    if (error is FormatException) return error.message;
    // URLs/headers in transport exceptions are not presentation text.
    return '文档读取失败（${error.runtimeType}）';
  }
}
