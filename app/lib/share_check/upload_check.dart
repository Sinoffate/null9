import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../api/null9_api.dart';

/// Sends [size] bytes of [content] to the person's own Null9 server, which throws them
/// away. Gives up as soon as [stopped] completes.
typedef SendTest = Future<void> Function(
  int size,
  Stream<List<int>> content, {
  required Future<void> stopped,
});

/// How fast this device can send to the server.
class UploadSpeed {
  const UploadSpeed(this.kbps, {this.isAtLeast = false});

  final int kbps;

  /// Whether the check ended before it found the limit.
  final bool isAtLeast;
}

/// Finds out how fast this device can send, without holding up a call.
///
/// It sends random filler at a steady speed for a moment, and then a little faster, until
/// the filler arrives late. Late filler is what would hold up the voice too, so each step
/// is short and the first real delay ends the check. In all it sends about 3 MB.
///
/// The result stays in memory on this device.
class UploadCheck {
  UploadCheck(this._send, {this.stopwatch = Stopwatch.new});

  final SendTest _send;
  final Stopwatch Function() stopwatch;

  /// The last is enough for the most data that a share uses, with room to spare.
  static const speeds = [
    2000,
    3000,
    4500,
    6800,
    10000,
    15000,
    23000,
    36000,
    57200,
  ];
  static const _step = Duration(milliseconds: 135);

  /// Less than this can be chance, such as on Wi-Fi.
  static const _late = Duration(milliseconds: 30);

  /// More than this is no chance, and trying again would hold up the voice again.
  static const _veryLate = Duration(milliseconds: 100);
  static const _tooLong = Duration(seconds: 2);

  final _stop = Completer<void>();
  late final Uint8List _filler = _random(_bytesAt(speeds.last));

  static int _bytesAt(int kbps) => kbps * _step.inMilliseconds ~/ 8;

  static Uint8List _random(int bytes) {
    final random = Random();
    final words = Uint32List(bytes ~/ 4 + 1);
    for (var i = 0; i < words.length; i++) {
      words[i] = random.nextInt(1 << 32);
    }
    return Uint8List.sublistView(words);
  }

  void stop() {
    if (!_stop.isCompleted) _stop.complete();
  }

  /// Null when it was stopped, or the server did not take part.
  Future<UploadSpeed?> run() async {
    UploadSpeed? reached;
    try {
      // How long the smallest request takes. The first one may open a connection.
      var there = await _time(0);
      for (var i = 0; i < 2; i++) {
        final again = await _time(0);
        if (again < there) there = again;
      }
      // Over a longer way, more of the delay comes from how a connection gets going.
      final late = there < _late
          ? _late
          : there > _late * 2
          ? _late * 2
          : there;
      for (final kbps in speeds) {
        final bytes = _bytesAt(kbps);
        var took = await _time(bytes) - there;
        if (took > _step + late && took <= _step + late + _veryLate) {
          await Future.any([_stop.future, Future<void>.delayed(_step)]);
          final again = await _time(bytes) - there;
          if (again < took) took = again;
        }
        final measured = bytes * 8 * 1000 ~/ max(1, took.inMicroseconds);
        if (took > _step + late) return UploadSpeed(min(kbps, measured));
        reached = took > _step + _late
            ? UploadSpeed(measured)
            : UploadSpeed(kbps, isAtLeast: true);
      }
    } on ApiException {
      if (_stop.isCompleted) return null;
    }
    return reached;
  }

  /// How long the server takes to say that it has received [bytes].
  Future<Duration> _time(int bytes) async {
    if (_stop.isCompleted) throw ApiException.offline;
    final giveUp = Completer<void>();
    final timer = Timer(_tooLong, giveUp.complete);
    final watch = stopwatch()..start();
    try {
      await _send(
        bytes,
        _steadily(bytes),
        stopped: Future.any([_stop.future, giveUp.future]),
      );
    } on ApiException {
      if (!giveUp.isCompleted || _stop.isCompleted || bytes == 0) rethrow;
      // Too slow to finish even this. The time so far gives a speed to go by.
    } finally {
      timer.cancel();
    }
    return watch.elapsed;
  }

  /// Spreads the filler over one step.
  Stream<List<int>> _steadily(int bytes) async* {
    const tick = Duration(milliseconds: 10);
    final watch = stopwatch()..start();
    var sent = 0;
    while (sent < bytes && !_stop.isCompleted) {
      final due =
          bytes * (watch.elapsed + tick).inMicroseconds ~/ _step.inMicroseconds;
      final end = min(due, bytes);
      yield Uint8List.sublistView(_filler, sent, end);
      sent = end;
      if (sent < bytes) await Future<void>.delayed(tick);
    }
  }
}
