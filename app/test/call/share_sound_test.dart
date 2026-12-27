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
        await const ShareSound().start(window: window),
        ShareSoundAnswer.unknownWindow,
      );
    });
  }

  test('says so where the library is not there', () async {
    expect(await const ShareSound().start(), ShareSoundAnswer.failed);
    await const ShareSound().stop();
  });
}
