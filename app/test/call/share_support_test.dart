import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/share_support.dart';

void main() {
  test('Windows shares screens and windows', () {
    final support = ShareSupport.detect(
      operatingSystem: 'windows',
      environment: {},
    );
    expect(support.screens, isTrue);
    expect(support.windows, isTrue);
    expect(support.desktopAsks, isFalse);
  });

  for (final (version, isThere) in [
    ('"Windows 11 Pro" 10.0 (Build 26100)', true),
    ('"Windows 10 Home" 10.0 (Build 19041)', true),
    ('"Windows 10 Home" 10.0 (Build 18363)', false),
    ('', false),
  ]) {
    test('Windows shares sound if it can leave out the call: $version', () {
      final support = ShareSupport.detect(
        operatingSystem: 'windows',
        environment: {},
        systemVersion: version,
      );
      expect(support.sound, isThere);
    });
  }

  test('Linux with X11 shares screens and windows', () {
    final support = ShareSupport.detect(
      operatingSystem: 'linux',
      environment: {'XDG_SESSION_TYPE': 'x11', 'DISPLAY': ':0'},
    );
    expect(support.screens, isTrue);
    expect(support.windows, isTrue);
    expect(support.desktopAsks, isFalse);
  });

  // Listing windows there stops the whole app, even when an X display exists.
  for (final environment in [
    {'XDG_SESSION_TYPE': 'wayland', 'WAYLAND_DISPLAY': 'wayland-0'},
    {
      'XDG_SESSION_TYPE': 'wayland',
      'WAYLAND_DISPLAY': 'wayland-0',
      'DISPLAY': ':0',
    },
    {'WAYLAND_DISPLAY': 'wayland-0', 'DISPLAY': ':0'},
  ]) {
    test('Linux with Wayland never lists windows: $environment', () {
      final support = ShareSupport.detect(
        operatingSystem: 'linux',
        environment: environment,
      );
      expect(support.screens, isTrue);
      expect(support.windows, isFalse);
      expect(support.desktopAsks, isTrue);
    });
  }

  test('a phone with Android shares its screen, and asks itself', () {
    final support = ShareSupport.detect(
      operatingSystem: 'android',
      environment: {},
    );
    expect(support.screens, isTrue);
    expect(support.windows, isFalse);
    expect(support.isPhone, isTrue);
    expect(support.desktopAsks, isTrue);
    expect(support.sound, isFalse);
  });

  test('a phone counts lines as if it was held sideways', () {
    const size = (width: 2400, height: 1080);
    expect(sideways((width: 1080, height: 2400)), size);
    expect(sideways(size), size);
  });

  test('with the share part, the desktop offers screens and windows', () {
    final support = ShareSupport.detect(
      operatingSystem: 'linux',
      environment: {'WAYLAND_DISPLAY': 'wayland-0', 'DISPLAY': ':0'},
      hasSharePart: true,
    );
    expect(support.windows, isTrue);
    expect(support.desktopOffers, isTrue);
    expect(support.encodesOnCard, isTrue);
  });

  test('the share part changes nothing under X11', () {
    final support = ShareSupport.detect(
      operatingSystem: 'linux',
      environment: {'DISPLAY': ':0'},
      hasSharePart: true,
    );
    expect(support.windows, isTrue);
    expect(support.desktopOffers, isFalse);
    expect(support.encodesOnCard, isFalse);
  });

  test('OBS can stream where the share part is', () {
    for (final system in ['windows', 'linux', 'android']) {
      for (final isThere in [true, false]) {
        final support = ShareSupport.detect(
          operatingSystem: system,
          environment: {'DISPLAY': ':0'},
          hasSharePart: isThere,
        );
        expect(support.streams, isThere && system != 'android');
        expect(support.encodesOnCard, isThere && system == 'windows');
      }
    }
  });

  test('Linux without any display shares nothing', () {
    final support = ShareSupport.detect(
      operatingSystem: 'linux',
      environment: {},
    );
    expect(support.screens, isFalse);
    expect(support.windows, isFalse);
  });

  test('any whole frame rate from 1 up is accepted', () {
    expect(parseFrameRate('30'), 30);
    expect(parseFrameRate(' 144 '), 144);
    expect(parseFrameRate('500'), 500);
  });

  test('a frame rate that is not a whole number from 1 up is refused', () {
    for (final text in ['', '0', '-5', '29.97', 'fast']) {
      expect(parseFrameRate(text), isNull, reason: text);
    }
  });

  test('a share keeps what the person chose when nothing limits it', () {
    final share = const ShareLimits().apply(frameRate: 60, sourceHeight: 2160);
    expect(share.frameRate, 60);
    expect(share.bitrate, 40000000);
    expect(share.shrinkBy, 1);
  });

  test('a share is as high as the person chose, but never higher', () {
    ShareEncoding at(int? height, {int? limit, int? source = 1440}) =>
        ShareLimits(maxHeight: limit)
            .apply(frameRate: 30, sourceHeight: source, height: height);
    expect(at(null).shrinkBy, 1);
    expect(at(720).shrinkBy, 2);
    expect(at(2160).shrinkBy, 1);
    expect(at(1080, limit: 720).shrinkBy, 2);
    expect(at(720, limit: 1080).shrinkBy, 2);
    expect(at(720, source: null).shrinkBy, 1);
  });

  test('a share above 1080 lines gets more data, a small one no less', () {
    int at(int height, {int frameRate = 30}) => const ShareLimits()
        .apply(frameRate: frameRate, sourceHeight: height)
        .bitrate;
    expect(at(720), 8000000);
    expect(at(1080), 8000000);
    expect(at(1440), closeTo(14222222, 1));
    expect(at(2160), 32000000);
    expect(at(4320, frameRate: 144), 40000000);
  });

  test('a share in AV1 gets less data, but no less than the least', () {
    int at(int height, int frameRate, {int? own, int? server}) =>
        ShareLimits(maxKbps: server)
            .apply(
              frameRate: frameRate,
              sourceHeight: height,
              mostKbps: own,
              format: ShareFormat.av1,
            )
            .bitrate;
    expect(at(1080, 60), 12800000);
    expect(at(1440, 60), closeTo(22755556, 1));
    expect(at(2160, 60), 24000000);
    expect(at(1080, 5), 4000000);
    expect(at(1080, 60, own: 3000), 3000000);
    expect(at(1080, 60, own: 3000, server: 2000), 2000000);
    for (final format in [ShareFormat.h264, ShareFormat.h265]) {
      expect(shareBitrate(60, format: format), 16000000);
    }
  });

  test('any whole height from 1 up is accepted, and nothing means full', () {
    expect(parseHeight('1080'), (1080, true));
    expect(parseHeight(' 333 '), (333, true));
    expect(parseHeight(' '), (null, true));
    for (final text in ['0', '-5', '720p', '10.5']) {
      expect(parseHeight(text), (null, false), reason: text);
    }
  });

  test('a share sends no more than the connection or the server allows', () {
    int at({int? own, int? server}) =>
        ShareLimits(maxKbps: server)
            .apply(frameRate: 30, sourceHeight: 1080, mostKbps: own)
            .bitrate;
    expect(at(own: 3000), 3000000);
    expect(at(own: 3000, server: 2000), 2000000);
    expect(at(own: 3000, server: 5000), 3000000);
    expect(at(own: 50000), 8000000);
  });

  test('limits lower the rate, the data and the size', () {
    final share = const ShareLimits(
      maxFrameRate: 30,
      maxHeight: 1080,
      maxKbps: 3000,
    ).apply(frameRate: 60, sourceHeight: 2160);
    expect(share.frameRate, 30);
    expect(share.bitrate, 3000000);
    expect(share.shrinkBy, 2);
  });

  test('limits never raise anything', () {
    final share = const ShareLimits(
      maxFrameRate: 120,
      maxHeight: 2160,
      maxKbps: 90000,
    ).apply(frameRate: 30, sourceHeight: 1080);
    expect(share.frameRate, 30);
    expect(share.bitrate, 8000000);
    expect(share.shrinkBy, 1);
  });

  test('a share keeps its size until its height is known', () {
    final share = const ShareLimits(maxHeight: 720)
        .apply(frameRate: 30, sourceHeight: null);
    expect(share.shrinkBy, 1);
  });

  group('a picked size', () {
    const ultrawide = (width: 3440, height: 1440);
    const normal = (width: 2560, height: 1440);

    test('holds the width too, and the picture keeps its shape', () {
      expect(linesWithin(width: 1920, height: 1080, source: ultrawide), 803);
      expect(linesWithin(width: 2560, height: 1080, source: normal), 1080);
      expect(linesWithin(width: 3440, height: 1440, source: ultrawide), 1440);
      expect(linesWithin(width: 1920, height: 1080, source: normal), 1080);
    });

    test('never makes a picture larger', () {
      const small = (width: 800, height: 600);
      final lines = linesWithin(width: 3840, height: 2160, source: small);
      const limits = ShareLimits();
      final sent = limits.apply(
        frameRate: 30,
        sourceHeight: small.height,
        height: lines,
      );
      expect(sent.shrinkBy, 1);
    });

    test('counts only the height until the source is known', () {
      expect(linesWithin(width: 1920, height: 1080), 1080);
    });

    test('does not creep when what is sent is rounded', () {
      PictureSize source = captured(ultrawide, 1, null);
      for (final width in [1920, 1600, 2560]) {
        final lines = linesWithin(width: width, height: 1080, source: source)!;
        final shrinkBy = source.height / lines;
        final sent = (
          width: source.width ~/ shrinkBy ~/ 2 * 2,
          height: source.height ~/ shrinkBy ~/ 2 * 2,
        );
        source = captured(sent, shrinkBy, source);
        expect(source, ultrawide);
      }
    });

    test('follows a window that changes size', () {
      expect(captured(normal, 1, ultrawide), normal);
    });
  });
}
