part of 'tmdb_repository.dart';

/// Each caller may leave without cancelling the other callers' transport.
class _TmdbLookupFlight {
  _TmdbLookupFlight(this.refreshing);

  final bool refreshing;
  final cancel = CancelToken();
  final series = Completer<TmdbSeriesIdentity?>();
  late final Future<TmdbMovie?> result;
  int _listeners = 0;
  bool finished = false;
  bool transientError = false;
  Future<TmdbMovie?> listen(
    CancelToken? caller,
    void Function(TmdbSeriesIdentity)? onSeries,
  ) async {
    if (onSeries != null) {
      unawaited(series.future.then((value) {
        if (value != null && !cancel.isCancelled && caller?.isCancelled != true) {
          onSeries(value);
        }
      }));
    }
    _listeners++;
    try {
      final movie = await Future.any([
        result,
        cancel.whenCancel.then<TmdbMovie?>((_) => null),
        if (caller != null) caller.whenCancel.then<TmdbMovie?>((_) => null),
      ]);
      return cancel.isCancelled || caller?.isCancelled == true ? null : movie;
    } finally {
      if (--_listeners == 0 && !finished) cancel.cancel();
    }
  }
}
