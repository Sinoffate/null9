import 'dart:math';
import 'dart:ui';

import '../call/share_support.dart';

/// What matters most in what someone shares.
enum ShareAim {
  /// Sharp text, for code and documents.
  detail,

  /// Smooth motion, for games and video.
  motion,
}

/// What kept a recommendation from being higher.
enum ShareBound { server, upload, computer }

/// Settings for a share that should stay smooth, with room to spare.
class ShareAdvice {
  const ShareAdvice({
    required this.height,
    required this.frameRate,
    required this.kbps,
    this.bound,
  });

  /// Works out the best settings for [aim].
  ///
  /// Without a [source] size it expects 1080 lines. Without an [uploadKbps] it leaves the
  /// upload out. [pixelsPerSecond] is how much this computer can encode, once measured.
  factory ShareAdvice.work({
    required ShareAim aim,
    ShareLimits limits = const ShareLimits(),
    Size? source,
    int? uploadKbps,
    int? pixelsPerSecond,
  }) {
    final full = source?.height.round() ?? 1080;
    final aspect = source?.aspectRatio ?? 16 / 9;
    final tallest = min(full, limits.maxHeight ?? full);
    final fastest = min(_rates.first, limits.maxFrameRate ?? _rates.first);
    final heights = {tallest, ..._heights.where((height) => height < tallest)};
    final rates = {for (final rate in _rates) min(rate, fastest)};
    final upload = uploadKbps == null ? null : _partOf(uploadKbps);
    // A computer that was not measured is expected to manage 1080 lines at 30 frames per
    // second.
    final pixels = pixelsPerSecond ?? 1920 * 1080 * 30;
    final smoothest = pixelsPerSecond == null ? 30 : _rates.first;

    ShareBound? boundOf(int height, int rate) {
      final kbps = _leastKbps(height, rate);
      if (kbps > (limits.maxKbps ?? kbps)) return ShareBound.server;
      if (kbps > (upload ?? kbps)) return ShareBound.upload;
      if (rate > smoothest || height * height * aspect * rate > pixels) {
        return ShareBound.computer;
      }
      return null;
    }

    final choices = _inOrder(aim, heights, rates);
    ShareBound? bound = tallest < full || fastest < _rates.first
        ? ShareBound.server
        : null;
    var (height, rate) = choices.last;
    for (final choice in choices) {
      final (choiceHeight, choiceRate) = choice;
      final reason = boundOf(choiceHeight, choiceRate);
      if (reason == null) {
        (height, rate) = choice;
        break;
      }
      bound = reason;
    }
    final most = shareBitrate(rate, height: height) ~/ 1000;
    return ShareAdvice(
      height: height,
      frameRate: rate,
      kbps: max(
        _fewestKbps,
        min(most, min(upload ?? most, limits.maxKbps ?? most)),
      ),
      bound: bound,
    );
  }

  /// What a share may take of the upload.
  static int _partOf(int uploadKbps) => uploadKbps * 7 ~/ 10;

  /// Whether the upload can carry [kbps] and has room to spare.
  static bool fits(int kbps, {required int uploadKbps}) =>
      kbps <= _partOf(uploadKbps);

  final int height;
  final int frameRate;

  /// The most to send, in kilobits per second.
  final int kbps;

  /// Null when it is as good as the source, or as people can tell.
  final ShareBound? bound;

  /// People can still type a higher rate.
  static const _rates = [60, 30, 15];

  /// What the encoder of a graphics card is expected to manage: 1080 lines at 60 frames per
  /// second, also of the widest ultrawide screens in the list, which are 2.4 times as wide
  /// as they are high. NVENC does more, but the computers of the viewers may decode on the
  /// processor.
  static const pixelsOnCard = 1080 * 1080 * 12 ~/ 5 * 60;
  static const _heights = [2160, 1440, 1080, 720, 540, 360];
  static const _fewestKbps = 150;

  /// Under this, the picture falls apart when much of it moves.
  static int _leastKbps(int height, int rate) =>
      min(40000, 8000 * rate / 30 * pow(height / 1080, 2)).round();

  /// Every choice, the best first. More than 30 frames per second is not worth a picture
  /// of fewer than 720 lines, unless the source is that small.
  static List<(int, int)> _inOrder(
    ShareAim aim,
    Set<int> heights,
    Set<int> rates,
  ) => switch (aim) {
    ShareAim.detail => [
      for (final height in heights)
        for (final rate in rates) (height, rate),
    ],
    ShareAim.motion => [
      for (final rate in rates)
        for (final height in heights)
          if (rate <= 30 || height >= 720 || height == heights.first)
            (height, rate),
    ],
  };
}
