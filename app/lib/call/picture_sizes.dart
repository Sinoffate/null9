import 'dart:math';

/// How sharp the picture of a share is to be, for this viewer only.
enum PictureChoice {
  /// As the place on the screen and the connection allow.
  automatic,

  /// The size that the sharer chose, as long as the connection carries it.
  sharp,

  /// The smaller size, for a slow connection or one that costs by what it carries.
  light,
}

/// The smaller size of a share that goes out in two.
class LightSize {
  const LightSize._();

  static const height = 540;
  static const kbps = 1200;

  static Map<String, Object?> toJson() => {'height': height, 'kbps': kbps};
}

/// Decides which of two sizes to ask the media server for. It asks for the sharp one at
/// most: the server sends the light one anyway while the connection is too slow.
class SizePicker {
  /// Up to this many lines on the screen, the light size looks the same to most people.
  static const _smallPlace = LightSize.height * 6 ~/ 5;

  /// From here on, it is the sharp one again. Between the two, nothing changes.
  static const _largePlace = LightSize.height * 4 ~/ 3;

  /// How long a place must be small or large. While someone drags the edge of a window, the
  /// picture must not jump.
  static const _smallFor = Duration(seconds: 3);
  static const _largeFor = Duration(milliseconds: 500);

  /// With fewer pictures a second, a gap between two says nothing.
  static const _steady = 10;
  static const _gap = Duration(milliseconds: 400);

  /// How long to stay with the other size after the pictures stopped.
  static const _firstHelp = Duration(seconds: 10);
  static const _longestHelp = Duration(minutes: 5);

  /// Whether the place was small enough when that was last settled.
  bool? _isSmall;

  /// Since when it is otherwise.
  Duration? _otherSince;

  int? _frames;
  Duration _countedAt = Duration.zero;
  bool _isSteady = false;

  Duration? _helpUntil;
  Duration _help = _firstHelp;

  /// Takes in how many pictures have arrived so far. When they stop, the other size comes
  /// sooner than if the media server has to find out by itself.
  void count(int frames, Duration now) {
    final before = _frames;
    final passed = now - _countedAt;
    if (before != null && frames >= before && passed < _gap) return;
    _frames = frames;
    _countedAt = now;
    if (before == null || frames < before) {
      _isSteady = false;
      return;
    }
    if (frames > before) {
      _isSteady =
          (frames - before) * 1000 >= _steady * max(1, passed.inMilliseconds);
      return;
    }
    if (!_isSteady) return;
    _isSteady = false;
    if (_helpUntil case final until?) {
      // The other size does not come either, so it is not because of the size.
      if (now < until) return;
      // It stopped again soon after we went back.
      _help = now - until < _help ? _help * 2 : _firstHelp;
      if (_help > _longestHelp) _help = _longestHelp;
    }
    _helpUntil = now + _help;
  }

  /// Nothing comes in on purpose, so a gap says nothing.
  void rest() {
    _frames = null;
    _isSteady = false;
  }

  /// Whether to ask for the light size. [lines] is how high the picture stands on the
  /// screen, null while nobody knows. Until then [isOneOfMany] decides, because many sharp
  /// pictures at once are a lot to begin with. [mustSave] says that something else needs the
  /// connection more.
  bool wantsLight(
    PictureChoice choice, {
    required double? lines,
    required bool isOneOfMany,
    required bool mustSave,
    required Duration now,
  }) {
    _settle(lines, now);
    final wish = switch (choice) {
      PictureChoice.light => true,
      PictureChoice.sharp => false,
      PictureChoice.automatic => mustSave || (_isSmall ?? isOneOfMany),
    };
    final isHelped = _helpUntil != null && now < _helpUntil!;
    return isHelped ? !wish : wish;
  }

  void _settle(double? lines, Duration now) {
    if (lines == null) {
      _otherSince = null;
      return;
    }
    final before = _isSmall;
    final isSmall =
        lines <= _smallPlace || before == true && lines < _largePlace;
    if (before == null) {
      _isSmall = isSmall;
      return;
    }
    if (isSmall == before) {
      _otherSince = null;
      return;
    }
    final since = _otherSince ??= now;
    if (now - since < (isSmall ? _smallFor : _largeFor)) return;
    _isSmall = isSmall;
    _otherSince = null;
  }
}
