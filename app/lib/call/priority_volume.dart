import 'dart:math';

/// How loud everyone else is while a priority speaker talks, on this device.
///
/// This only counts. Whoever uses it says when a priority speaker is heard, and sets the
/// volumes.
class PriorityVolume {
  /// How often to call [step] while [isMoving].
  static const stepTime = Duration(milliseconds: 30);

  /// Getting quieter takes about 0.12 seconds, so that the first words are clear. Coming
  /// back takes about 0.4 seconds, so that nobody jumps at it.
  static const _down = 1 / 4;
  static const _up = 1 / 13;

  /// Looks without the priority speaker before the others come back, so that they stay
  /// quiet between two sentences.
  static const _pause = 4;

  /// For how many looks the level that the media library reports can be of louder sound.
  static const _memory = 3;

  var _others = 1.0;

  /// How loud the others are when no volume moves. 1 is as loud as always.
  double get others => _others;
  set others(double others) => _others = others.clamp(0, 1).toDouble();

  int _quietFor = _pause;
  double _now = 1;
  final _recent = <double>[];

  bool get _isHeard => _quietFor < _pause;

  /// Whether the others have to be quieter at this moment.
  bool get isOn => _isHeard && _others < 1;

  double get _goal => isOn ? _others : 1;

  /// What to multiply the volume of the others by.
  double get now => _now;

  /// The highest [now] of the last looks.
  double get recent => _recent.fold(_now, max);

  bool get isMoving => _now != _goal;

  /// Call this at every look at who is talking.
  void look({required bool isHeard}) {
    _quietFor = isHeard ? 0 : min(_quietFor + 1, _pause);
    _recent.add(_now);
    if (_recent.length > _memory) _recent.removeAt(0);
  }

  void step() =>
      _now = _goal < _now ? max(_goal, _now - _down) : min(_goal, _now + _up);

  /// For a new call.
  void reset() {
    _quietFor = _pause;
    _now = 1;
    _recent.clear();
  }
}
