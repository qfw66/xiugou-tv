import 'dart:async';

import 'package:dio/dio.dart';

import 'search_cancel_token.dart';

/// The deadline and transport cancellation for one candidate, not for media I/O.
final class PlaybackResolveRequest {
  PlaybackResolveRequest._(this._limit, {required this.background});

  final Duration _limit;
  final bool background;
  final Stopwatch _elapsed = Stopwatch()..start();
  final SearchCancelToken cancelToken = SearchCancelToken();
  final CancelToken dioCancelToken = CancelToken();
  Object? _failure;

  Duration get remaining => _limit - _elapsed.elapsed;

  void check() {
    if (_failure case final failure?) throw failure;
    if (remaining <= Duration.zero) throw _timedOut();
  }

  void _abort(Object reason) {
    _failure = reason;
    dioCancelToken.cancel(reason);
    cancelToken.cancel();
  }
}

/// Shares one monotonic budget across sequential attempts. Results from a
/// transport that doesn't cooperate with cancellation cannot commit playback.
final class PlaybackResolutionBudget {
  PlaybackResolutionBudget(this.limit, {this.isCurrent, this.owner, this.background = false});

  static const singleLine = Duration(seconds: 60);
  static const multipleLines = Duration(seconds: 30);
  static const fallbackAttempt = Duration(seconds: 12);

  final Duration limit;
  final bool Function()? isCurrent;
  final SearchCancelToken? owner;
  final bool background;
  final Stopwatch _elapsed = Stopwatch()..start();

  bool get _cancelled =>
      (owner?.isCancelled ?? false) || !(isCurrent?.call() ?? true);

  bool get exhausted => _elapsed.elapsed >= limit;

  Future<T> resolve<T>(Future<T> Function(PlaybackResolveRequest) work,
      {Duration? attemptLimit}) async {
    if (_cancelled) throw const PlaybackResolutionCancelled();
    final remaining = limit - _elapsed.elapsed;
    final budget = attemptLimit == null || remaining < attemptLimit
        ? remaining
        : attemptLimit;
    if (budget <= Duration.zero) throw _timedOut();

    final request = PlaybackResolveRequest._(budget, background: background);
    final result = Completer<T>();
    void abort(Object reason) {
      if (result.isCompleted) return;
      request._abort(reason);
      result.completeError(reason);
    }

    const cancelled = PlaybackResolutionCancelled();
    final deadline = Timer(budget, () => abort(_timedOut()));
    final removeListener = owner?.onCancel(() => abort(cancelled));
    final ownerCheck = isCurrent == null
        ? null
        : Timer.periodic(const Duration(milliseconds: 100), (_) {
            if (_cancelled) abort(cancelled);
          });
    try {
      if (!result.isCompleted) {
        unawaited(Future<T>.sync(() => work(request)).then<void>((value) {
          if (result.isCompleted) return;
          if (_cancelled) {
            abort(cancelled);
          } else if (request.remaining <= Duration.zero) {
            abort(_timedOut());
          } else {
            result.complete(value);
          }
        }, onError: (Object error, StackTrace stack) {
          if (result.isCompleted) return;
          if (_cancelled) {
            abort(cancelled);
          } else {
            result.completeError(error, stack);
          }
        }));
      }
      return await result.future;
    } finally {
      deadline.cancel();
      ownerCheck?.cancel();
      removeListener?.call();
    }
  }
}

final class PlaybackResolutionCancelled implements Exception {
  const PlaybackResolutionCancelled();
}

/// A source reply contained no playback address and no more specific failure.
final class PlaybackAddressMissing extends FormatException {
  const PlaybackAddressMissing(super.message);
}

TimeoutException _timedOut() => TimeoutException('播放地址解析超时');
