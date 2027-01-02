// Real calls with a loud and a quiet person in them, and with bad microphones. The README
// says how to run it. The people who talk are other copies of this program, because one
// program has one microphone.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/sound_sender.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/call/whisper_agreement.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';
import 'package:soundboard/soundboard.dart';

import 'test_server.dart';
import 'two_microphones.dart';
import 'talkers.dart';

/// The call that another copy of this program joins, and whom they whisper to.
const _variable = 'NULL9_TEST_TALKER';

Future<void> _until(
  String what,
  bool Function() isTrue, [
  int seconds = 20,
]) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> _wait(int seconds) => Future.delayed(Duration(seconds: seconds));

/// What the copies of this program do.
Future<void> _talk(Map<String, Object?> call) async {
  final server = await TestCall.from(call).person();
  final app = LiveKitCallService();
  // Nothing evens out the sound of music before it is sent.
  if (call['isForMusic']! as bool) {
    await app.setSound(const VoiceSound(mode: SoundMode.music));
  }
  await app.setNoiseSuppression(NoiseSuppression.builtIn);
  // What they hear would count as an echo in their microphone.
  app.state.addListener(() {
    for (final person in app.state.value.people) {
      if (!person.isMe && person.volume > 0) {
        unawaited(app.setVolume(person, 0));
      }
    }
  });
  await app.join(await server.access());
  final microphone = call['microphone']! as String;
  final devices = await rtc.Helper.enumerateDevices('audioinput');
  await app.useMicrophone(
    AudioDevice(
      id: devices.singleWhere((one) => one.label == microphone).deviceId,
      name: microphone,
    ),
  );
  await app.setWhisperTargets([
    WhisperTarget(
      keyId: 'k',
      channelId: server.channelId,
      people: {call['listener']! as String},
    ),
  ]);
  stdout.writeln('person ${server.id}');
  final asked = stdin.transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in asked) {
    switch (line) {
      case 'whisper':
        await app.startWhisper('k');
      case 'night':
        app.nightVoice.turnOn();
      case 'day':
        app.nightVoice.turnOff();
      case 'stop':
        await app.stopWhisper();
      case 'sound':
        await app.playSound(
          Int16List.fromList([
            for (var i = 0; i < soundRate * 8; i++)
              (sin(2 * pi * 440 * i / soundRate) * 3000).round(),
          ]),
        );
    }
  }
}

class _Talker {
  _Talker(this._process);

  final Process _process;
  late final String id;

  void ask(String what) => _process.stdin.writeln(what);
}

enum _Kind { voice, whisper, sound }

void main() {
  if (Platform.environment[_variable] case final call?) {
    WidgetsFlutterBinding.ensureInitialized();
    unawaited(_talk(jsonDecode(call) as Map<String, Object?>));
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late TestPerson me;
  late LiveKitCallService app;
  setUp(() async {
    call = await TestCall.create();
    me = await call.person();
    app = LiveKitCallService();
  });
  tearDown(() async {
    await app.leave();
    await me.disconnect();
  });

  Future<_Talker> talker(
    String microphone,
    double height,
    double pitch, {
    bool isForMusic = true,
  }) async {
    await addTalker(microphone, height, pitch);
    final process = await Process.start(
      Platform.environment['NULL9_TEST_PROGRAM']!,
      [],
      environment: {
        _variable: jsonEncode({
          ...call.toJson(),
          'listener': me.id,
          'microphone': microphone,
          'isForMusic': isForMusic,
        }),
      },
    );
    addTearDown(process.kill);
    final talker = _Talker(process);
    process.stderr.drain<void>().ignore();
    final started = Completer<String>();
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.startsWith('person ') && !started.isCompleted) {
            started.complete(line.substring('person '.length));
          }
        });
    talker.id = await started.future.timeout(const Duration(seconds: 60));
    return talker;
  }

  CallPerson see(_Talker person) =>
      app.state.value.people.firstWhere((one) => one.userId == person.id);

  /// How loud this app plays [person] for [seconds], in decibels.
  Future<double> loudness(
    _Talker person, {
    _Kind kind = _Kind.voice,
    // Two rounds of the words.
    int seconds = 5,
  }) async {
    Future<double> energy() async {
      var energy = 0.0;
      for (final one in app.room!.remoteParticipants.values) {
        if (!one.identity.startsWith(person.id)) continue;
        for (final track in one.audioTrackPublications) {
          final isKind = switch (kind) {
            _Kind.whisper => Whisper.isName(track.name),
            _Kind.sound => track.name == SoundSender.trackName,
            _Kind.voice =>
              !Whisper.isName(track.name) &&
                  track.name != SoundSender.trackName,
          };
          if (!isKind) continue;
          for (final report in await track.track?.receiver?.getStats() ?? []) {
            if (report.type != 'inbound-rtp') continue;
            energy += report.values['totalAudioEnergy'] as num? ?? 0;
          }
        }
      }
      return energy;
    }

    final before = await energy();
    await _wait(seconds);
    return 10 * log((await energy() - before) / seconds) / ln10;
  }

  testWidgets(
    'a loud and a quiet voice come closer, and nothing else changes',
    (_) async {
      await app.join(await me.access(), isMuted: true);
      final loud = await talker('Null9TestLoud', 0.8, 150);
      final quiet = await talker('Null9TestQuiet', 0.055, 190);
      await _until(
        'both are heard',
        () =>
            app.state.value.isPrivate &&
            app.state.value.people.length == 3 &&
            app.state.value.people.every((person) => person.isEncrypted),
      );
      // The library makes a quiet microphone a little louder, and needs a while for it.
      await _wait(6);

      Future<(double, double)> both() async =>
          switch (await Future.wait([loudness(loud), loudness(quiet)])) {
            [final one, final other] => (one, other),
            _ => throw StateError('two'),
          };
      void tell(String what, (double, double) heard) => debugPrint(
        '$what: loud ${heard.$1.toStringAsFixed(1)} dB, '
        'quiet ${heard.$2.toStringAsFixed(1)} dB',
      );

      final before = await both();
      tell('Off', before);
      expect(before.$1 - before.$2, closeTo(12, 1.5));

      app.setEvenVoices(true);
      await _wait(10);
      final after = await both();
      tell('On for 10 seconds', after);
      expect((after.$1 - after.$2).abs(), lessThan(3));
      // Nobody gets more than twice as loud.
      expect(after.$2 - before.$2, lessThan(6.5));

      // The slider of a person counts on top, and is not evened out again.
      await app.setVolume(see(loud), 0.5);
      await _wait(6);
      final turned = await both();
      tell('With the loud one at half', turned);
      expect(turned.$1 - after.$1, closeTo(-6, 1.5));
      expect(turned.$2, closeTo(after.$2, 1.5));
      await app.setVolume(see(loud), 1);

      // Neither whispers nor sounds: the voice of the quiet one is twice as loud now.
      quiet.ask('whisper');
      await _until(
        'the whisper is heard',
        () => app.state.value.whispers.toMe.any((one) => one.isTalking),
      );
      await _wait(1);
      final whisper = await loudness(quiet, kind: _Kind.whisper);
      debugPrint('Whisper of the quiet one: ${whisper.toStringAsFixed(1)} dB');
      expect(whisper, closeTo(before.$2, 1.5));
      quiet.ask('stop');

      quiet.ask('sound');
      await _until('the sound is heard', () => see(quiet).isPlayingSound);
      await _wait(1);
      final sounds = [await loudness(quiet, kind: _Kind.sound, seconds: 2)];
      app.setEvenVoices(false);
      await _wait(1);
      sounds.add(await loudness(quiet, kind: _Kind.sound, seconds: 2));
      debugPrint('Soundboard, on and off: $sounds');
      expect(sounds.first, closeTo(sounds.last, 0.5));

      // Everything is as before at once, and in a channel for music nothing happens.
      final off = await both();
      tell('Off again', off);
      expect(off.$1 - off.$2, closeTo(12, 1.5));
      await app.setSound(const VoiceSound(mode: SoundMode.music));
      app.setEvenVoices(true);
      await _wait(10);
      final music = await both();
      tell('On in a channel for music', music);
      expect(music.$1 - music.$2, closeTo(12, 1.5));
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets('night voice brings a soft voice close to a normal one', (
    _,
  ) async {
    await app.join(await me.access(), isMuted: true);
    final normal = await talker('Null9TestNormal', 0.4, 150, isForMusic: false);
    final soft = await talker('Null9TestSoft', 0.02, 190, isForMusic: false);
    await _until(
      'both are heard',
      () =>
          app.state.value.isPrivate &&
          app.state.value.people.length == 3 &&
          app.state.value.people.every((person) => person.isEncrypted),
    );
    // The library makes a quiet microphone a little louder, and needs a while for it.
    await _wait(15);
    Future<(double, double)> both(String when) async {
      final heard = await Future.wait([loudness(normal), loudness(soft)]);
      debugPrint(
        '$when: normal ${heard[0].toStringAsFixed(1)} dB, '
        'soft ${heard[1].toStringAsFixed(1)} dB',
      );
      return (heard[0], heard[1]);
    }

    final before = await both('Off');
    expect(before.$1 - before.$2, greaterThan(12));
    soft.ask('night');
    await _wait(6);
    final night = await both('On');
    expect((night.$1 - night.$2).abs(), lessThan(6));
    soft.ask('day');
    await _wait(1);
    final after = await both('Off again');
    expect(after.$1 - after.$2, closeTo(before.$1 - before.$2, 2));

    // Who talks normally is no louder with it.
    normal.ask('night');
    await _wait(6);
    final loud = await both('On for the normal one');
    expect(loud.$1, lessThan(after.$1 + 3));
  }, timeout: const Timeout(Duration(minutes: 4)));

  /// How loud [speaker] plays on the left and the right for [seconds], in decibels.
  Future<(double, double)> ears(String speaker, {int seconds = 5}) async {
    final recorder = await Process.start('parec', [
      '--device=$speaker.monitor',
      '--rate=48000',
      '--channels=2',
      '--format=s16le',
      '--latency-msec=50',
    ]);
    final bytes = BytesBuilder();
    final recording = recorder.stdout.listen(bytes.add);
    await _wait(seconds);
    recorder.kill();
    await recording.asFuture<void>();
    final all = bytes.toBytes();
    final sound = all.buffer.asInt16List(0, all.length ~/ 4 * 2);
    final sums = [0.0, 0.0];
    for (final (i, one) in sound.indexed) {
      sums[i % 2] += pow(one / 32768, 2);
    }
    final [left, right] = [
      for (final sum in sums) 10 * log(sum / (sound.length / 2)) / ln10,
    ];
    debugPrint(
      '$speaker: ${left.toStringAsFixed(1)} dB on the left, '
      '${right.toStringAsFixed(1)} dB on the right',
    );
    return (left, right);
  }

  testWidgets('a lifted voice is heard from where the listener put it', (
    _,
  ) async {
    const speaker = 'Null9TestSpeaker';
    await addSpeaker(speaker);
    await chooseSpeaker(speaker);
    app.preparesPlaces = true;
    await app.join(await me.access(), isMuted: true);
    final soft = await talker('Null9TestSoft', 0.02, 190, isForMusic: false);
    await _until(
      'it is heard',
      () =>
          app.state.value.isPrivate &&
          app.state.value.people.length == 2 &&
          app.state.value.people.every((person) => person.isEncrypted),
    );
    await _wait(15);
    final before = await ears(speaker);
    expect(before.$1, closeTo(before.$2, 0.5));

    soft.ask('night');
    await _wait(6);
    final lifted = await ears(speaker);
    expect(lifted.$1, greaterThan(before.$1 + 6));
    expect(lifted.$1, closeTo(lifted.$2, 0.5));

    await app.setPlaces({soft.id: -85});
    await _wait(1);
    final placed = await ears(speaker);
    expect(app.placingProblem.value, isNull);
    expect(placed.$1, greaterThan(placed.$2 + 3));
    expect(placed.$1, greaterThan(before.$1 + 6));

    // The place stays when the lift ends.
    soft.ask('day');
    await _wait(2);
    final after = await ears(speaker);
    expect(after.$1, greaterThan(after.$2 + 3));
    expect(after.$1, lessThan(placed.$1 - 6));
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('a soft voice opens the microphone, and the lifted room does not '
      'keep it open', (_) async {
    final goQuiet = await addTalker('Null9TestMine', 0.0025, 200, 0.0006);
    await chooseForSystem('Null9TestMine');
    final voice = VoiceInput(
      calls: app,
      watcher: null,
      test: LoopbackMicrophoneTest(),
      recorder: MicrophoneRecorder(app),
      save: (_) async {},
      // It would take this made up voice away, which it doesn't do with a real one.
      settings: const VoiceSettings(
        noise: NoiseSuppression.off,
        microphoneAlerts: false,
      ),
    );
    addTearDown(voice.dispose);
    await voice.join(await me.access());
    await _until('it began', () => app.state.value.isPrivate);
    var opened = 0;
    var wasOpen = false;
    app.state.addListener(() {
      final isOpen = app.state.value.isMicrophoneOpen;
      if (isOpen && !wasOpen) opened++;
      wasOpen = isOpen;
    });
    var loudest = 0.0;
    final levels = app.microphoneLevel.listen((level) {
      loudest = max(loudest, level);
    });
    await _wait(10);
    debugPrint('The loudest of 10 seconds: $loudest');
    expect(opened, 0, reason: 'it is too soft');
    app.nightVoice.turnOn();
    await _until('a soft voice opens it', () => wasOpen, 5);
    await _wait(10);
    debugPrint('With night voice: $loudest');
    goQuiet();
    await _until('it closes', () => !wasOpen);
    await _wait(4);
    opened = 0;
    loudest = 0;
    await _wait(10);
    debugPrint('The room alone: $loudest');
    await levels.cancel();
    expect(wasOpen, isFalse);
    expect(opened, 0);
  }, timeout: const Timeout(Duration(minutes: 2)));

  for (final (trouble, height) in [
    (MicrophoneTrouble.distorted, 30.0),
    (MicrophoneTrouble.tooQuiet, 0.007),
    (null, 0.4),
  ]) {
    testWidgets('a microphone with ${trouble?.name ?? 'no trouble'}', (
      _,
    ) async {
      await addTalker('Null9TestMine', height);
      await chooseForSystem('Null9TestMine');
      // It would take parts of this made up voice away, which it doesn't do with a real one.
      await app.setNoiseSuppression(NoiseSuppression.off);
      await app.join(await me.access(), isMuted: true);
      await _until('it began', () => app.state.value.isPrivate);
      if (trouble != null) {
        await _wait(40);
        expect(app.state.value.microphoneTrouble, isNull, reason: 'muted');
      }
      await app.setMuted(false);
      final watch = Stopwatch()..start();
      if (trouble == null) {
        await _wait(60);
        expect(app.state.value.microphoneTrouble, isNull);
        return;
      }
      await _until(
        'it is noticed',
        () => app.state.value.microphoneTrouble != null,
        90,
      );
      debugPrint('${trouble.name} after ${watch.elapsed.inSeconds} seconds');
      expect(app.state.value.microphoneTrouble, trouble);
      app.closeMicrophoneTrouble();
      await _wait(40);
      expect(app.state.value.microphoneTrouble, isNull, reason: 'said once');
    }, timeout: const Timeout(Duration(minutes: 4)));
  }
}
