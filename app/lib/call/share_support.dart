import 'dart:math';

/// What this computer can share.
class ShareSupport {
  const ShareSupport({
    required this.screens,
    required this.windows,
    this.desktopAsks = false,
  });

  /// Works it out from the operating system and its environment variables.
  factory ShareSupport.detect({
    required String operatingSystem,
    required Map<String, String> environment,
  }) {
    bool has(String name) => environment[name]?.isNotEmpty ?? false;
    switch (operatingSystem) {
      case 'windows':
        return const ShareSupport(screens: true, windows: true);
      case 'linux':
        final isWayland =
            has('WAYLAND_DISPLAY') ||
            environment['XDG_SESSION_TYPE'] == 'wayland';
        // Listing windows under Wayland crashes the kit's screen capture.
        return ShareSupport(
          screens: isWayland || has('DISPLAY'),
          windows: !isWayland && has('DISPLAY'),
          desktopAsks: isWayland,
        );
      default:
        return const ShareSupport(screens: false, windows: false);
    }
  }

  final bool screens;
  final bool windows;

  /// Whether the desktop shows its own permission window before sharing.
  final bool desktopAsks;
}

/// Reads a typed frame rate, or returns null if it is not a whole number from 1
/// up. There is no upper limit.
int? parseFrameRate(String text) {
  final rate = int.tryParse(text.trim());
  return rate != null && rate > 0 ? rate : null;
}

/// The most a server lets a share use. Null means no limit.
class ShareLimits {
  const ShareLimits({this.maxFrameRate, this.maxHeight, this.maxKbps});

  final int? maxFrameRate;
  final int? maxHeight;
  final int? maxKbps;

  /// What a share may use, for the chosen [frameRate] and the height of the
  /// screen or window if it is known.
  ShareEncoding apply({required int frameRate, required int? sourceHeight}) {
    final rate = min(frameRate, maxFrameRate ?? frameRate);
    final bitrate = shareBitrate(rate);
    return ShareEncoding(
      frameRate: rate,
      bitrate: min(bitrate, (maxKbps ?? bitrate) * 1000),
      shrinkBy: max(1, (sourceHeight ?? 0) / (maxHeight ?? double.infinity)),
    );
  }
}

class ShareEncoding {
  const ShareEncoding({
    required this.frameRate,
    required this.bitrate,
    required this.shrinkBy,
  });

  final int frameRate;

  /// In bits per second.
  final int bitrate;

  /// 2 means half the width and half the height.
  final double shrinkBy;

  @override
  bool operator ==(Object other) =>
      other is ShareEncoding &&
      other.frameRate == frameRate &&
      other.bitrate == bitrate &&
      other.shrinkBy == shrinkBy;

  @override
  int get hashCode => Object.hash(frameRate, bitrate, shrinkBy);
}

/// Bits per second for a share: 8 million at 30 frames per second, and more or
/// less for other rates. The settings check in issue 29 will replace this.
int shareBitrate(int frameRate) =>
    (8000000 * frameRate / 30).clamp(4000000, 40000000).round();
