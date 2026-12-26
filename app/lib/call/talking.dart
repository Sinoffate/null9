import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;

/// Notices who is talking, from the sound that this app sends and has decrypted.
///
/// The media server says so too, but could light up the wrong person.
class Talking {
  /// About -34 dB at its loudest. Quieter sound is background noise.
  static const _loudEnough = 0.02;

  /// Less decoded sound than this is what is left of the last word.
  static const _decodedEnough = 1 / 3;

  /// Samples at the start of a track that do not count, 0.4 seconds. The media library
  /// lets a click of a few milliseconds through when it starts to send a closed
  /// microphone, and its level takes that long to fade.
  static const _start = 19200;

  /// Looks without sound before someone counts as silent, so that the short pauses
  /// between words do not flicker.
  static const _pause = 3;

  var _tracks = <String, _Heard>{};

  /// The [track] is the name that the media library knows it by.
  bool isTalking(String? track) => _tracks[track]?.isTalking ?? false;

  /// Takes the newest statistics of all connections together, and says whether anyone
  /// started or stopped. Call this several times a second. [volumeOf] is how loud a
  /// received track is played, where 0 is silent.
  bool hear(
    List<StatsReport> reports, {
    required double Function(String track) volumeOf,
  }) {
    final before = _tracks;
    final now = <String, _Heard>{};
    var isChanged = false;
    for (final StatsReport(:type, :values) in reports) {
      final track = values['trackIdentifier'];
      if (values['kind'] != 'audio' || track is! String) continue;
      final last = before[track];
      final level = (values['audioLevel'] as num? ?? 0).toDouble();
      final _Heard heard;
      if (type == 'inbound-rtp') {
        final all = values['totalSamplesReceived'] as num? ?? 0;
        final decoded = all - (values['concealedSamples'] as num? ?? 0);
        // The level is measured after the volume. Without any, there is none.
        final volume = volumeOf(track);
        final isLoud = volume <= 0 || level / volume >= _loudEnough;
        heard = _Heard(all: all, decoded: decoded);
        heard.update(last, isSound: isLoud && _wasDecoded(last, heard));
      } else if (type == 'media-source') {
        heard = _Heard()..update(last, isSound: level >= _loudEnough);
      } else {
        continue;
      }
      now[track] = heard;
      isChanged |= heard.isTalking != (last?.isTalking ?? false);
    }
    isChanged |= before.entries.any(
      (one) => one.value.isTalking && !now.containsKey(one.key),
    );
    _tracks = now;
    return isChanged;
  }

  /// The library makes up sound for whatever is missing or can't be decrypted. That
  /// does not count, and neither does the silence that it fills pauses with.
  static bool _wasDecoded(_Heard? last, _Heard now) {
    // The counts start again when the connection is rebuilt.
    if (last == null || now.all <= last.all || now.all <= _start) return false;
    return (now.decoded - last.decoded) / (now.all - last.all) >=
        _decodedEnough;
  }
}

class _Heard {
  _Heard({this.all = 0, this.decoded = 0});

  /// The samples so far, and how many of them were decoded.
  final num all;
  final num decoded;

  /// Looks since the last sound.
  int quietFor = Talking._pause;
  bool get isTalking => quietFor < Talking._pause;

  void update(_Heard? last, {required bool isSound}) =>
      quietFor = isSound ? 0 : (last?.quietFor ?? Talking._pause) + 1;
}
