import 'package:global_keys/global_keys.dart';
import 'package:test/test.dart';

void main() {
  final all = <HoldTrigger>[...HoldKey.values, ...HoldButton.values];

  test('every number and saved name belongs to one key', () {
    void unique(Iterable<Object?> values) {
      final list = values.nonNulls.toList();
      expect(list.toSet().length, list.length);
    }

    unique(all.map((t) => t.id));
    unique(HoldKey.values.map((k) => k.usb));
    unique(HoldKey.values.map((k) => k.linux));
    unique([
      ...HoldKey.values.map((k) => k.vk),
      ...HoldButton.values.map((b) => b.windows),
    ]);
    unique(HoldKey.values.map((k) => k.shortcutName));
  });

  test('a saved choice can be read back', () {
    for (final trigger in all) {
      expect(HoldTrigger.fromId(trigger.id), trigger);
    }
    expect(HoldTrigger.fromId('unknown'), isNull);
  });

  test('finds the key for a press that Flutter reports', () {
    expect(HoldKey.fromUsb(0x00070042), HoldKey.f9);
    expect(HoldKey.fromUsb(0x00070019), HoldKey.v);
    expect(HoldKey.fromUsb(0x000c00e9), isNull);
  });

  group('system', () {
    KeySystem detect(String os, [Map<String, String> env = const {}]) =>
        KeySystem.detect(operatingSystem: os, environment: env);

    test('prefers Wayland over the X11 server it brings along', () {
      expect(
        detect('linux', {'WAYLAND_DISPLAY': 'wayland-0', 'DISPLAY': ':0'}),
        KeySystem.wayland,
      );
      expect(
        detect('linux', {'XDG_SESSION_TYPE': 'wayland', 'DISPLAY': ':0'}),
        KeySystem.wayland,
      );
      expect(
        detect('linux', {'XDG_SESSION_TYPE': 'x11', 'DISPLAY': ':0'}),
        KeySystem.x11,
      );
      expect(detect('linux'), KeySystem.none);
      expect(detect('windows'), KeySystem.windows);
      expect(detect('android'), KeySystem.none);
    });

    test('trusts only KDE to report every release', () {
      expect(KeySystem.losesReleases({'XDG_CURRENT_DESKTOP': 'KDE'}), isFalse);
      expect(
        KeySystem.losesReleases({'XDG_CURRENT_DESKTOP': 'ubuntu:GNOME'}),
        isTrue,
      );
      expect(KeySystem.losesReleases({}), isTrue);
    });
  });
}
