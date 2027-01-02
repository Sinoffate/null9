import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// What encodes a share.
enum ShareEncoder {
  /// The best that works.
  automatic,

  /// NVIDIA's own.
  nvenc,

  /// The one that Windows or VA-API has for an AMD or Intel graphics card.
  card,

  processor,
}

/// How the picture of a share is written. The processor always writes VP8.
enum ShareFormat {
  /// Every app can play it.
  h264,
  h265,
  av1;

  /// Those that a viewer's app may not play.
  static const newer = {h265, av1};

  /// The newer formats that this app can play now. Our build of the media library plays AV1.
  /// The one on Android does not, because encrypted AV1 needs steps that it lacks. See
  /// `native/av1_frames/README.md`.
  static Set<ShareFormat> get playedHere => {
    if (h265Played.value) h265,
    if (Platform.isWindows || Platform.isLinux) av1,
  };

  /// Whether the graphics card decodes H.265 now, which nothing else here can. Only
  /// `CardDecoding` changes it.
  static final h265Played = ValueNotifier(false);

  /// The newer format that is called [codec], such as `video/AV1`.
  static ShareFormat? ofCodec(String? codec) => newer
      .where((one) => codec?.toLowerCase() == 'video/${one.name}')
      .firstOrNull;

  /// The newer formats among [names], which come from another program or app. It leaves out
  /// those that this version doesn't know.
  static Set<ShareFormat> named(Object? names) => {
    if (names is List)
      for (final format in newer)
        if (names.contains(format.name)) format,
  };
}

/// The newer formats that this version of the app can send, on a computer whose graphics card
/// makes them.
const Set<ShareFormat> sendableFormats = {ShareFormat.h265, ShareFormat.av1};

/// The encoders of the graphics card that work, the best first, each with the newer formats
/// that it can make too.
typedef CardFormats = Map<ShareEncoder, Set<ShareFormat>>;

/// What a share goes out as, for someone who chose a newer format as [wish].
/// [isForViewers] says that it waits because someone who watches can't play that.
typedef FormatInUse = ({ShareFormat now, ShareFormat wish, bool isForViewers});

/// What should encode a share, and as what. If it does not work, the next best does it.
class EncoderChoice {
  const EncoderChoice([
    this.encoder = ShareEncoder.automatic,
    this.preset = bestPreset,
    this.format = ShareFormat.h264,
    this.inTwoSizes = false,
    this.mayZoom = false,
  ]);

  final ShareEncoder encoder;

  /// How much work NVENC puts into each picture, from 1 to [bestPreset]. NVIDIA calls them
  /// P1 to P7, but P6 and P7 give the same pictures as P5 here.
  final int preset;
  static const bestPreset = 5;

  /// It is H.264 anyway while someone watches who can't play this.
  final ShareFormat format;

  /// Whether a smaller picture goes out too, for viewers with a slow connection.
  final bool inTwoSizes;

  /// Whether the person may enlarge it during the share. Linux desktops hear of that at the
  /// start, and leave the mouse to us then.
  final bool mayZoom;

  EncoderChoice zooming({required bool mayZoom}) =>
      EncoderChoice(encoder, preset, format, inTwoSizes, mayZoom);

  @override
  bool operator ==(Object other) =>
      other is EncoderChoice &&
      other.encoder == encoder &&
      other.preset == preset &&
      other.format == format &&
      other.inTwoSizes == inTwoSizes &&
      other.mayZoom == mayZoom;

  @override
  int get hashCode => Object.hash(encoder, preset, format, inTwoSizes, mayZoom);
}

/// What this computer can share.
class ShareSupport {
  const ShareSupport({
    required this.screens,
    required this.windows,
    this.desktopAsks = false,
    this.desktopOffers = false,
    this.sound = false,
    this.streams = false,
    this.encodesOnCard = false,
    this.checksApps = false,
    this.isPhone = false,
  });

  /// Works it out from the operating system and its environment variables. With
  /// [hasSharePart], the program that shares under Wayland, encodes on the
  /// graphics card there and on Windows, and takes streams is there.
  factory ShareSupport.detect({
    required String operatingSystem,
    required Map<String, String> environment,
    bool hasSharePart = false,
    String systemVersion = '',
  }) {
    bool has(String name) => environment[name]?.isNotEmpty ?? false;
    switch (operatingSystem) {
      case 'windows':
        // Version 2004, the first that can leave the call out of what it records.
        final build = RegExp(r'Build (\d+)').firstMatch(systemVersion)?[1];
        return ShareSupport(
          screens: true,
          windows: true,
          sound: int.parse(build ?? '0') >= 19041,
          streams: hasSharePart,
          encodesOnCard: hasSharePart,
          checksApps: hasSharePart,
        );
      case 'linux':
        final isWayland =
            has('WAYLAND_DISPLAY') ||
            environment['XDG_SESSION_TYPE'] == 'wayland';
        // Listing windows under Wayland crashes the kit's screen capture.
        return ShareSupport(
          screens: isWayland || has('DISPLAY'),
          windows: isWayland ? hasSharePart : has('DISPLAY'),
          desktopAsks: isWayland,
          desktopOffers: isWayland && hasSharePart,
          sound: true,
          streams: hasSharePart,
          encodesOnCard: isWayland && hasSharePart,
        );
      case 'android':
        return const ShareSupport(
          screens: true,
          windows: false,
          desktopAsks: true,
          isPhone: true,
        );
      default:
        return const ShareSupport(screens: false, windows: false);
    }
  }

  final bool screens;
  final bool windows;

  /// Whether the desktop shows its own permission window before sharing.
  final bool desktopAsks;

  /// Whether the person picks what to share in that window, so that we have no list.
  final bool desktopOffers;

  /// Whether what the computer plays can go along.
  final bool sound;

  /// Whether OBS can stream through this app.
  final bool streams;

  /// Whether a share can use the encoder of the graphics card, if there is one.
  final bool encodesOnCard;

  /// Whether a share of a whole screen can tell which apps are open on it. Only Windows lets
  /// a program know.
  final bool checksApps;

  /// Whether this is a phone. It asks what to show only once the share starts, and can be
  /// turned meanwhile.
  final bool isPhone;
}

/// Why nothing was shared, when only a part of a screen was wanted.
const noPartOfScreen =
    'Null9 could not share only a part of your screen, so it shared nothing.';

/// Reads a typed frame rate, or returns null if it is not a whole number from 1
/// up. There is no upper limit.
int? parseFrameRate(String text) {
  final rate = int.tryParse(text.trim());
  return rate != null && rate > 0 ? rate : null;
}

/// Reads a typed picture height. Nothing typed means full size, which is null.
/// The second part says whether the text is valid. There is no upper limit.
(int?, bool) parseHeight(String text) {
  if (text.trim().isEmpty) return (null, true);
  final height = parseFrameRate(text);
  return (height, height != null);
}

/// The width and height of a picture.
typedef PictureSize = ({int width, int height});

/// [size] as if a phone was held sideways. Limits count the lines of screens that are wider
/// than high, and a phone held upright shows just as much.
PictureSize sideways(PictureSize size) =>
    (width: max(size.width, size.height), height: min(size.width, size.height));

/// How many lines a picture of the size [source] may have to fit into [width] and
/// [height]. It keeps its shape, so a picture of another shape gets fewer lines. Null means
/// no limit. Before [source] is known, only [height] counts.
int? linesWithin({int? width, int? height, PictureSize? source}) {
  if (width == null || source == null || source.width <= width) return height;
  final lines = max(1, width * source.height ~/ source.width);
  return min(height ?? lines, lines);
}

/// The size of a captured picture, from the [sent] one that was shrunk by [shrinkBy].
/// Sent sizes are rounded, so a size close to the one [before] is still the same. Without
/// that, the limits would creep.
PictureSize captured(PictureSize sent, double shrinkBy, PictureSize? before) {
  final now = (
    width: (sent.width * shrinkBy).round(),
    height: (sent.height * shrinkBy).round(),
  );
  final rounding = 2 * shrinkBy + 1;
  return before != null &&
          (now.width - before.width).abs() <= rounding &&
          (now.height - before.height).abs() <= rounding
      ? before
      : now;
}

/// The most a server lets a share use. Null means no limit.
class ShareLimits {
  const ShareLimits({this.maxFrameRate, this.maxHeight, this.maxKbps});

  final int? maxFrameRate;
  final int? maxHeight;
  final int? maxKbps;

  /// What a share may use, for the chosen [frameRate] and [height], and the
  /// height of the screen or window if it is known. No height means full size.
  /// [mostKbps] is what the person's own connection can take. It goes out as [format].
  ShareEncoding apply({
    required int frameRate,
    required int? sourceHeight,
    int? height,
    int? mostKbps,
    ShareFormat format = ShareFormat.h264,
  }) {
    final rate = min(frameRate, maxFrameRate ?? frameRate);
    final wanted = min<num>(
      height ?? double.infinity,
      maxHeight ?? double.infinity,
    );
    final sentHeight = min(sourceHeight ?? 0, wanted);
    final bitrates = [
      shareBitrate(rate, height: sentHeight, format: format),
      if (mostKbps != null) mostKbps * 1000,
      if (maxKbps case final maxKbps?) maxKbps * 1000,
    ];
    return ShareEncoding(
      frameRate: rate,
      bitrate: bitrates.reduce(min),
      shrinkBy: max(1, (sourceHeight ?? 0) / wanted),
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
/// less for other rates. Above 1080 lines it grows with the number of pixels.
///
/// AV1 gets a fifth less, and never more than 24 million. On the one graphics card that we
/// measured, it looked at least as good as H.264 with that, and really used up to half more
/// than it was told. The numbers are in issue 1149.
int shareBitrate(
  int frameRate, {
  num height = 0,
  ShareFormat format = ShareFormat.h264,
}) {
  final bits = 8000000 * frameRate / 30 * pow(max(1, height / 1080), 2);
  return switch (format) {
    ShareFormat.av1 => (bits * 0.8).clamp(4000000, 24000000),
    _ => bits.clamp(4000000, 40000000),
  }.round();
}
