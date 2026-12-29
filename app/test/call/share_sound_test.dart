import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/share_sound.dart';

void main() {
  test('takes the media library from the folder of the app only', () {
    expect(
      webRtcPath('linux', '/opt/null9/null9'),
      '/opt/null9/lib/libflutter_webrtc_plugin.so',
    );
    expect(
      webRtcPath('windows', r'C:\Null9\null9.exe'),
      r'C:\Null9\flutter_webrtc_plugin.dll',
    );
  });

  // Or a window whose name we can't read would share the whole computer.
  for (final window in ['', '0', 'screen']) {
    test('never records everything for the window "$window"', () async {
      expect(
        await ShareSound().start(window: window),
        ShareSoundAnswer.unknownWindow,
      );
    });
  }

  test('says so where the library is not there', () async {
    expect(await ShareSound().start(), ShareSoundAnswer.failed);
    await ShareSound().stop();
  });

  group('one after another', () {
    // Which window the app's only recorder records.
    int? recorded;
    var waiting = Completer<void>();

    ShareSound sound() => ShareSound(
      record: (window) async {
        await waiting.future;
        recorded = window;
        return ShareSoundAnswer.started;
      },
      end: () async => recorded = null,
    );

    setUp(() {
      recorded = null;
      waiting = Completer()..complete();
    });

    test('a late stop leaves the next recording alone', () async {
      final first = sound();
      final second = sound();
      await first.start(window: '1');
      await second.start(window: '2');
      await first.stop();
      expect(recorded, 2);
      await second.stop();
      expect(recorded, isNull);
    });

    test('a stop while it starts ends it too', () async {
      waiting = Completer();
      final one = sound();
      final started = one.start(window: '1');
      final stopped = one.stop();
      waiting.complete();
      await started;
      await stopped;
      expect(recorded, isNull);
    });
  });
}
