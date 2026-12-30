import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:null9/call/call_service.dart';
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_access.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/system_microphone.dart';
import 'package:voice_cleaner/voice_cleaner.dart';

import '../fake_call_service.dart';

class _FakeCleaner implements VoiceCleaner {
  @override
  bool isSupported = true;

  @override
  CleanerStatus status = CleanerStatus.off;

  @override
  void start() => status = CleanerStatus.starting;

  @override
  void stop() => status = CleanerStatus.off;

  @override
  Duration get slowest => Duration.zero;
}

class _FakeAccess extends Fake implements MicrophoneAccess {
  MicrophoneProblem? problem;

  @override
  Future<MicrophoneProblem?> ask() async => problem;
}

class _FakeTrack extends Fake implements rtc.MediaStreamTrack {
  @override
  bool enabled = false;
}

class _FakeMicrophone extends Fake implements GatedMicrophone {
  _FakeMicrophone(this.isAllowed);

  @override
  final bool Function() isAllowed;

  @override
  final _FakeTrack mediaStreamTrack = _FakeTrack();
  void Function(Uint8List sound)? onSound;
  bool isGone = false;

  @override
  Future<void> Function() listen(void Function(Uint8List sound) onSound) {
    this.onSound = onSound;
    return () async => this.onSound = null;
  }

  @override
  Future<bool> enable() async => mediaStreamTrack.enabled = isAllowed();

  @override
  Future<bool> stop() async => isGone = true;

  @override
  Future<bool> dispose() async => true;
}

void main() {
  late FakeCallService calls;
  late _FakeCleaner cleaner;
  late _FakeAccess access;
  late List<_FakeMicrophone> opened;
  late List<String?> asked;
  late Completer<void>? opening;
  late int ends;
  late List<int> sounds;
  late MicrophoneRecorder recorder;

  setUp(() {
    calls = FakeCallService();
    cleaner = _FakeCleaner();
    access = _FakeAccess();
    opened = [];
    asked = [];
    opening = null;
    ends = 0;
    sounds = [];
    recorder = MicrophoneRecorder(
      calls,
      access: access,
      systemMicrophone: SystemMicrophone(find: () async => null),
      noise: NoiseRemoval(cleaner),
      open: (isAllowed, {required builtInNoiseRemoval, deviceId}) async {
        asked.add(deviceId);
        await opening?.future;
        final microphone = _FakeMicrophone(isAllowed);
        opened.add(microphone);
        return microphone;
      },
    );
  });

  Future<void> start({AudioDevice? microphone}) => recorder.start(
    onSound: (sound) => sounds.add(sound.length),
    onEnded: () => ends++,
    microphone: microphone,
  );

  test('opens the chosen microphone, and closes it at the end', () async {
    await start(
      microphone: const AudioDevice(id: 'mic', name: 'Mic'),
    );
    expect(asked, ['mic']);
    expect(opened.single.mediaStreamTrack.enabled, isTrue);
    expect(cleaner.status, CleanerStatus.starting);
    final late = opened.single.onSound!;
    late(Uint8List(8));
    final stopping = recorder.stop();
    expect(
      opened.single.mediaStreamTrack.enabled,
      isFalse,
      reason: 'at once, and not when the kit is done',
    );
    late(Uint8List(8));
    await stopping;
    expect(sounds, [8]);
    expect(ends, 1);
    expect(opened.single.isGone, isTrue);
    expect(cleaner.status, CleanerStatus.off);
    await recorder.stop();
    expect(ends, 1);
  });

  test('says why it can not record', () async {
    access.problem = MicrophoneProblem.missing;
    await expectLater(
      start(),
      throwsA(
        isA<CallException>().having(
          (problem) => problem.message,
          'message',
          MicrophoneProblem.missing.message,
        ),
      ),
    );
    expect(opened, isEmpty);
    expect(ends, 0);
  });

  test('lets go of a microphone that opens too late', () async {
    opening = Completer();
    final starting = start();
    await pumpEventQueue();
    final stopping = recorder.stop();
    opening!.complete();
    await Future.wait([starting, stopping]);
    expect(opened.single.mediaStreamTrack.enabled, isFalse);
    expect(opened.single.isGone, isTrue);
    expect(ends, 1);
  });

  test('gives way to a call, and leaves it the noise remover', () async {
    await start();
    calls.state.value = const CallState(phase: CallPhase.joining);
    cleaner.start();
    await recorder.stop();
    expect(cleaner.status, CleanerStatus.starting);
    await start();
    expect(opened, hasLength(1), reason: 'the call has the microphone');
    expect(ends, 2);
  });

  test('a second recording ends the first one', () async {
    await start();
    await start();
    expect(ends, 1);
    expect(opened.first.isGone, isTrue);
    expect(opened.last.mediaStreamTrack.enabled, isTrue);
  });
}
