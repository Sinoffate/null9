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

  test('Linux without any display shares nothing', () {
    final support = ShareSupport.detect(
      operatingSystem: 'linux',
      environment: {},
    );
    expect(support.screens, isFalse);
    expect(support.windows, isFalse);
  });

  test('Android does not share yet', () {
    final support = ShareSupport.detect(
      operatingSystem: 'android',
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
    expect(share.bitrate, 16000000);
    expect(share.shrinkBy, 1);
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
}
