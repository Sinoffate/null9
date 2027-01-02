import 'package:camera_background/camera_background.dart';
import 'package:camera_background/src/glue.dart';
import 'package:camera_background/src/library.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('gives each choice the number that the Rust half knows', () {
    expect(Behind.asItIs.number, 0);
    expect(Behind.blurred.number, 1);
    expect(const Behind.color(0x1F5C5F).number, 0x021F5C5F);
    // Black is a color too, and never the room as it is.
    expect(const Behind.color(0).number, 0x02000000);
  });

  test('runs on Windows and Linux only', () {
    expect(CameraBackground.runsOn('windows'), isTrue);
    expect(CameraBackground.runsOn('linux'), isTrue);
    expect(CameraBackground.runsOn('android'), isFalse);
  });

  test('looks for its glue beside the program only', () {
    expect(
      gluePath('windows', r'C:\Null9\null9.exe'),
      r'C:\Null9\camera_background_plugin.dll',
    );
    expect(
      gluePath('linux', '/opt/null9/null9'),
      '/opt/null9/lib/libcamera_background_plugin.so',
    );
  });

  test('says so when it can not stand before a camera', () {
    // A test has no camera, and no glue.
    expect(CameraBackground.attach('track', Behind.blurred), isNull);
  });

  test('loads the effect only once it is needed', () {
    final behind = rust.create(Behind.asItIs.number);
    addTearDown(() => rust.free(behind));
    expect(rust.state(behind), BackgroundState.runs.index);
    rust.choose(behind, Behind.blurred.number);
    // It waits for a picture of the camera.
    expect(rust.state(behind), BackgroundState.starting.index);
    expect(rust.seen(behind), 0);
    rust.choose(behind, Behind.asItIs.number);
    expect(rust.state(behind), BackgroundState.runs.index);
  });
}
