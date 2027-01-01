import '../call/share_support.dart';
import '../state/settings.dart';
import 'share_advice.dart';

/// A size that someone picked. Without a [width] it is a height that they typed, and
/// without either it is [fullSize].
typedef PickedSize = ({int? width, int? height});

const PickedSize fullSize = (width: null, height: null);

/// What someone picked for a share, to offer it again next time. It never holds which
/// screen or window they shared.
class SharePicks {
  const SharePicks({
    this.aim = ShareAim.motion,
    this.size,
    this.frameRate,
    this.format = ShareFormat.h264,
  });

  /// Those of last time, or those of a new app.
  factory SharePicks.load(Settings settings) => SharePicks(
    aim:
        ShareAim.values.asNameMap()[settings.choice<String>(_aimName)] ??
        ShareAim.motion,
    size: _readSize(settings.choice<String>(_sizeName)),
    frameRate: switch (settings.choice<int>(_rateName)) {
      final rate? when rate > 0 => rate,
      _ => null,
    },
    format:
        ShareFormat.values.asNameMap()[settings.choice<String>(_formatName)] ??
        ShareFormat.h264,
  );

  static const _aimName = 'share.aim';
  static const _sizeName = 'share.size';
  static const _rateName = 'share.frame_rate';
  static const _formatName = 'share.format';
  static const _full = 'full';

  final ShareAim aim;

  /// Null follows the advice.
  final PickedSize? size;

  /// Null follows the advice.
  final int? frameRate;

  /// It stays picked where it is not possible.
  final ShareFormat format;

  void save(Settings settings) => settings
    ..setChoice(_aimName, aim == ShareAim.motion ? null : aim.name)
    ..setChoice(_sizeName, switch (size) {
      null => null,
      fullSize => _full,
      (:final width, :final height) => [?width, ?height].join('x'),
    })
    ..setChoice(_rateName, frameRate)
    ..setChoice(_formatName, format == ShareFormat.h264 ? null : format.name);

  /// Reads "full", "1920x1080" or "1080". Null for anything else.
  static PickedSize? _readSize(String? text) {
    if (text == null) return null;
    if (text == _full) return fullSize;
    return switch (text.split('x').map(parseFrameRate).toList()) {
      [final height?] => (width: null, height: height),
      [final width?, final height?] => (width: width, height: height),
      _ => null,
    };
  }

  @override
  bool operator ==(Object other) =>
      other is SharePicks &&
      other.aim == aim &&
      other.size == size &&
      other.frameRate == frameRate &&
      other.format == format;

  @override
  int get hashCode => Object.hash(aim, size, frameRate, format);

  @override
  String toString() =>
      'SharePicks(${aim.name}, $size, $frameRate, ${format.name})';
}
