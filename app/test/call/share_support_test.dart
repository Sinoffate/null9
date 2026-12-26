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
}
