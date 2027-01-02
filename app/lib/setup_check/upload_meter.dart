import 'dart:collection';

/// Works out how fast the server sends, from what arrives. It never says too much: what was
/// on the way in the first moment counts as if it had come all at once.
class UploadMeter {
  UploadMeter({Stopwatch? watch}) : _watch = (watch ?? Stopwatch())..start();

  /// Anything shorter can be chance.
  static const _window = Duration(seconds: 1);

  final Stopwatch _watch;
  final _arrived = Queue<(Duration, int)>()..add((Duration.zero, 0));
  var _bytes = 0;
  double _best = 0;

  void add(int bytes) {
    _bytes += bytes;
    final now = _watch.elapsed;
    _arrived.add((now, _bytes));
    // The last one that is at least a window ago.
    while (_arrived.length > 1 && now - _arrived.elementAt(1).$1 >= _window) {
      _arrived.removeFirst();
    }
    final (since, before) = _arrived.first;
    if (now - since < _window) return;
    final mbps = _mbps(_bytes - before, now - since);
    if (mbps > _best) _best = mbps;
  }

  /// In Mbit/s. Null if too little arrived to say anything.
  double? get mbps {
    if (_best > 0) return _best;
    // A fast line is done sooner.
    if (_bytes < 1000000) return null;
    return _mbps(_bytes, _arrived.last.$1);
  }

  static double _mbps(int bytes, Duration time) =>
      bytes * 8 / (time.inMicroseconds < 1 ? 1 : time.inMicroseconds);
}
