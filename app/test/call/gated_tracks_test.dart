// The kit keeps the transceiver for itself.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:flutter_webrtc/src/native/media_stream_track_impl.dart';
import 'package:livekit_client/livekit_client.dart'
    show ScreenShareCaptureOptions;
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/microphone_use.dart';

class _FakeTrack extends rtc.MediaStreamTrack {
  bool isStopped = false;
  bool wasOpenWhenStopped = false;

  /// What had happened when this last opened or closed.
  void Function(bool isOpen)? onChange;

  @override
  bool get enabled => _enabled;
  bool _enabled = true;
  @override
  set enabled(bool isOpen) {
    _enabled = isOpen;
    onChange?.call(isOpen);
  }

  @override
  String get id => 'track';
  @override
  String get kind => 'audio';
  @override
  String get label => 'track';
  @override
  bool get muted => !enabled;
  @override
  Future<void> stop() async {
    wasOpenWhenStopped = enabled;
    isStopped = true;
  }

  @override
  Future<void> dispose() async {}
}

class _FakeStream extends Fake implements rtc.MediaStream {
  @override
  Future<void> dispose() async {}
}

class _FakeSender extends Fake implements rtc.RTCRtpSender {}

class _FakeTransceiver extends Fake implements rtc.RTCRtpTransceiver {
  @override
  final sender = _FakeSender();
}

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

  // WebRTC goes on recording if a microphone goes away while it is open.
  test('is closed before it stops', () async {
    device.enabled = true;
    await microphone.stop();
    expect(device.isStopped, isTrue);
    expect(device.wasOpenWhenStopped, isFalse);
  });

  test('is closed before another one takes its place', () async {
    device.enabled = true;
    microphone.transceiver = _FakeTransceiver();
    // There is no device to open here.
    await expectLater(
      microphone.setBuiltInNoiseRemoval(false),
      throwsA(anything),
    );
    expect(device.isStopped, isTrue);
    expect(device.wasOpenWhenStopped, isFalse);
  });

  test('stays open when it can not be replaced now', () async {
    device.enabled = true;
    await expectLater(
      microphone.setBuiltInNoiseRemoval(false),
      throwsA(anything),
    );
    expect(device.isStopped, isFalse);
    expect(device.enabled, isTrue);
  });

  test('a replaced device starts closed too', () {
    isAllowed = true;
    final next = _FakeTrack();
    microphone.updateMediaStreamAndTrack(_FakeStream(), next);
    expect(next.enabled, isFalse);
  });

  // It must never hear a closed microphone.
  group('a paused screen', () {
    var mayShow = true;
    late GatedScreen screen;
    setUp(() {
      mayShow = true;
      screen = GatedScreen(
        _FakeStream(),
        device,
        const ScreenShareCaptureOptions(),
        () => mayShow,
      );
    });

    test('tells viewers, and keeps capturing', () async {
      await screen.start();
      mayShow = false;
      screen.isPaused = true;
      await pumpEventQueue();
      expect(screen.muted, isTrue);
      expect(device.enabled, isFalse);
      expect(device.isStopped, isFalse);
      mayShow = true;
      screen.isPaused = false;
      await pumpEventQueue();
      expect(screen.muted, isFalse);
      expect(device.enabled, isTrue);
    });

    test('ends up as it was asked for last', () async {
      screen
        ..isPaused = true
        ..isPaused = false
        ..isPaused = true;
      await pumpEventQueue();
      expect(screen.muted, isTrue);
      screen
        ..isPaused = false
        ..isPaused = true
        ..isPaused = false;
      await pumpEventQueue();
      expect(screen.muted, isFalse);
    });

    test('shows nothing when told of its end while it may not', () async {
      mayShow = false;
      screen.isPaused = true;
      await pumpEventQueue();
      screen.isPaused = false;
      await pumpEventQueue();
      expect(device.enabled, isFalse);
    });
  });

  group('what listens for trouble', () {
    late bool listens;
    setUp(() {
      isAllowed = true;
      listens = false;
      final use = MicrophoneUse((_) {}, (now) => listens = now)
        ..wantsTrouble = true;
      device = _FakeTrack();
      microphone = GatedMicrophone(
        _FakeStream(),
        device,
        () => isAllowed,
        use: use,
      );
      device.onChange = (_) =>
          expect(listens, isFalse, reason: 'it starts after, and stops before');
    });

    test('hears only an open microphone', () async {
      expect(listens, isFalse);
      await microphone.start();
      await microphone.enable();
      expect((device.enabled, listens), (true, true));
      await microphone.muteByPerson();
      expect((device.enabled, listens), (false, false));
      await microphone.unmuteByPerson();
      expect((device.enabled, listens), (true, true));
      isAllowed = false;
      await microphone.enable();
      expect((device.enabled, listens), (false, false));
    });

    test('ends with the microphone', () async {
      microphone.mediaStreamTrack.enabled = true;
      expect(listens, isTrue);
      await microphone.stop();
      expect(listens, isFalse);
      microphone.mediaStreamTrack.enabled = true;
      expect(listens, isFalse);
    });
  });

  // While it rests, everything that comes out of the microphone is silence.
  group('the noise remover', () {
    late bool rests;
    setUp(() {
      isAllowed = true;
      rests = true;
      final use = MicrophoneUse((now) => rests = now);
      device = _FakeTrack();
      microphone = GatedMicrophone(
        _FakeStream(),
        device,
        () => isAllowed,
        use: use,
      );
    });

    /// Fails if [track] is ever open while the noise remover rests.
    void watch(_FakeTrack track) => track.onChange = (isOpen) {
      if (isOpen) expect(rests, isFalse, reason: 'it opened too early');
    };

    test('rests until the microphone opens', () {
      expect(rests, isTrue);
    });

    test('is awake before the kit opens it', () async {
      watch(device);
      await microphone.start();
      await microphone.enable();
      expect(device.enabled, isTrue);
      expect(rests, isFalse);
    });

    test('is awake before anything else opens it', () {
      watch(device);
      microphone.mediaStreamTrack.enabled = true;
      expect(device.enabled, isTrue);
      expect(rests, isFalse);
    });

    test('rests only once the microphone has closed', () {
      fakeAsync((time) {
        microphone.mediaStreamTrack.enabled = true;
        device.onChange = (isOpen) => expect(rests, isFalse);
        microphone.mediaStreamTrack.enabled = false;
        expect(device.enabled, isFalse);
        expect(rests, isFalse);
        time.elapse(MicrophoneUse.delay);
        expect(rests, isTrue);
      });
    });

    test('rests after the microphone stopped, which never opens again', () {
      fakeAsync((time) {
        microphone.mediaStreamTrack.enabled = true;
        microphone.stop();
        time.elapse(MicrophoneUse.delay);
        expect(device.isStopped, isTrue);
        expect(rests, isTrue);
        microphone.mediaStreamTrack.enabled = true;
        expect(device.enabled, isFalse);
        expect(rests, isTrue);
      });
    });

    test('rests after a track went away that was still open', () {
      fakeAsync((time) {
        final track = microphone.mediaStreamTrack..enabled = true;
        track.stop();
        time.elapse(MicrophoneUse.delay);
        expect(device.wasOpenWhenStopped, isFalse);
        expect(rests, isTrue);
      });
    });

    test('follows the track that takes the place of the first', () {
      fakeAsync((time) {
        microphone.mediaStreamTrack.enabled = true;
        final next = _FakeTrack();
        watch(next);
        microphone.updateMediaStreamAndTrack(_FakeStream(), next);
        expect(device.enabled, isFalse);
        time.elapse(MicrophoneUse.delay);
        expect(rests, isTrue);
        microphone.mediaStreamTrack.enabled = true;
        expect(next.enabled, isTrue);
        expect(rests, isFalse);
      });
    });

    test('rests while another one is opened in its place', () {
      fakeAsync((time) {
        microphone.mediaStreamTrack.enabled = true;
        microphone.transceiver = _FakeTransceiver();
        microphone.setBuiltInNoiseRemoval(false).ignore();
        time.elapse(MicrophoneUse.delay * 2);
        expect(device.enabled, isFalse);
        expect(rests, isTrue);
      });
    });

    test('stays awake when the microphone can not be replaced now', () {
      fakeAsync((time) {
        microphone.mediaStreamTrack.enabled = true;
        microphone.setBuiltInNoiseRemoval(false).ignore();
        time.elapse(MicrophoneUse.delay * 2);
        expect(device.enabled, isTrue);
        expect(rests, isFalse);
      });
    });

    test('is awake before a real track opens', () async {
      const library = MethodChannel('FlutterWebRTC.Method');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final opened = <bool>[];
      messenger.setMockMethodCallHandler(library, (call) async {
        if (call.method != 'mediaStreamTrackSetEnable') return null;
        final isOpen = (call.arguments as Map)['enabled'] as bool;
        opened.add(isOpen);
        if (isOpen) expect(rests, isFalse);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(library, null));
      final real = GatedMicrophone(
        _FakeStream(),
        MediaStreamTrackNative('id', 'label', 'audio', true, 'connection'),
        () => true,
        use: MicrophoneUse((now) => rests = now),
      );
      var hasBeenTold = false;
      real.mediaStreamTrack.onUnMute = () => hasBeenTold = true;
      real.mediaStreamTrack.enabled = true;
      await pumpEventQueue();
      expect(opened, [false, true]);
      expect(real.mediaStreamTrack.id, 'id');
      expect(real.mediaStreamTrack.kind, 'audio');
      expect(real.mediaStreamTrack.label, 'label');
      expect(real.mediaStreamTrack.muted, isFalse);
      expect(hasBeenTold, isTrue);
      await real.stop();
    });
  });
}
