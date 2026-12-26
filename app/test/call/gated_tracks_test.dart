import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:null9/call/gated_tracks.dart';

class _FakeTrack extends rtc.MediaStreamTrack {
  bool isStopped = false;

  @override
  bool enabled = true;
  @override
  String get id => 'track';
  @override
  String get kind => 'audio';
  @override
  String get label => 'track';
  @override
  bool get muted => !enabled;
  @override
  Future<void> stop() async => isStopped = true;
  @override
  Future<void> dispose() async {}
}

class _FakeStream extends Fake implements rtc.MediaStream {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeTrack device;
  late GatedMicrophone microphone;
  var isAllowed = false;
  setUp(() {
    isAllowed = false;
    device = _FakeTrack();
    microphone = GatedMicrophone(_FakeStream(), device, () => isAllowed);
  });

  test('starts closed', () {
    expect(device.enabled, isFalse);
  });

  test('stays closed when the kit switches it on too early', () async {
    device.enabled = true;
    await microphone.enable();
    expect(device.enabled, isFalse);
  });

  test('only the person can unmute', () async {
    isAllowed = true;
    await microphone.mute();
    expect(await microphone.unmute(), isFalse);
    expect(microphone.muted, isTrue);
    await microphone.unmuteByPerson();
    expect(microphone.muted, isFalse);
  });

  test('one unmute by the person does not allow later ones', () async {
    await microphone.mute();
    await microphone.unmuteByPerson();
    await microphone.mute();
    expect(await microphone.unmute(), isFalse);
    expect(microphone.muted, isTrue);
  });

  test('muting keeps the device open, so that unmuting is instant', () async {
    await microphone.mute();
    expect(device.isStopped, isFalse);
  });

  test('a replaced device starts closed too', () {
    isAllowed = true;
    final next = _FakeTrack();
    microphone.updateMediaStreamAndTrack(_FakeStream(), next);
    expect(next.enabled, isFalse);
  });
}
