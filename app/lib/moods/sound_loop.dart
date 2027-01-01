import 'dart:typed_data';

/// Repeats a sound without a gap, piece by piece, and changes its volume without a click.
class SoundLoop {
  SoundLoop(
    this._samples, {
    required int pieceLength,
    required this.volume,
    required int fade,
  }) : _piece = Int16List(pieceLength),
       _step = 1 / fade;

  final Int16List _samples;

  /// How loud it should be now, from 0 to 1. Null once it should fade out and end.
  final double? Function() volume;

  /// The most that the volume changes from one sample to the next.
  final double _step;

  /// Used again for each piece.
  final Int16List _piece;
  int _at = 0;
  double _now = 0;

  /// Null when it has ended. The piece is good until the next call.
  Int16List? next() {
    final wanted = volume();
    if (wanted == null && _now == 0) return null;
    final goal = wanted ?? 0;
    for (var i = 0; i < _piece.length; i++) {
      final left = goal - _now;
      _now = left.abs() <= _step ? goal : _now + (left > 0 ? _step : -_step);
      _piece[i] = (_samples[_at] * _now).round();
      if (++_at == _samples.length) _at = 0;
    }
    return _piece;
  }
}
