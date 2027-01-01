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
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/sound_sender.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/call/whisper_agreement.dart';
import 'package:null9/call/whispers.dart';
import 'package:soundboard/soundboard.dart';

import 'test_server.dart';
import 'two_microphones.dart';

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

const _rate = 48000;

/// Four words like those of a voice, and a pause.
Int16List _words(double height, double pitch) {
  final sound = Int16List(_rate * 5 ~/ 2);
  var turn = 0.0;
  for (var i = 0; i < _rate * 2; i++) {
    final seconds = i / _rate;
    turn += 2 * pi * (pitch + 30 * sin(2 * pi * seconds * 1.5)) / _rate;
    var now = 0.0;
    for (var tone = 1; tone <= 25; tone++) {
      // The strongest tones are near 700 Hz, as in "ah".
      final away = (tone * pitch - 700) / 250;
      now += sin(tone * turn) * (0.15 + 1 / (1 + away * away));
    }
    now *= pow(sin(pi * seconds * 2), 2) / 5.1;
    // As a microphone that is set too loud does.
    sound[i] = (now * height).clamp(-1, 1) * 32767 ~/ 1;
  }
  return sound;
}

/// Adds the microphone [name] of someone who talks this loud, where 1 is all there is.
Future<void> _addTalker(
  String name,
  double height, [
  double pitch = 200,
]) async {
  await addMicrophoneInRoom(name);
  final player = await Process.start('pacat', [
    '--device=${name}Room',
    '--rate=$_rate',
    '--channels=1',
    '--format=s16le',
    '--latency-msec=30',
  ]);
  player.stdin.done.ignore();
  final words = _words(height, pitch).buffer.asUint8List();
  var isOver = false;
  addTearDown(() {
    isOver = true;
    player.kill();
  });
  unawaited(() async {
    try {
      while (!isOver) {
        player.stdin.add(words);
        await player.stdin.flush();
      }
    } on Object {
      // The test is over.
    }
  }());
}

/// What the copies of this program do.
Future<void> _talk(Map<String, Object?> call) async {
  final server = await TestCall.from(call).person();
  final app = LiveKitCallService();
  // Nothing evens out the sound of music before it is sent.
  await app.setSound(const VoiceSound(mode: SoundMode.music));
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

  Future<_Talker> talker(String microphone, double height, double pitch) async {
    await _addTalker(microphone, height, pitch);
    final process = await Process.start(
      Platform.environment['NULL9_TEST_PROGRAM']!,
      [],
      environment: {
        _variable: jsonEncode({
          ...call.toJson(),
          'listener': me.id,
          'microphone': microphone,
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

  for (final (trouble, height) in [
    (MicrophoneTrouble.distorted, 30.0),
    (MicrophoneTrouble.tooQuiet, 0.007),
    (null, 0.4),
  ]) {
    testWidgets('a microphone with ${trouble?.name ?? 'no trouble'}', (
      _,
    ) async {
      await _addTalker('Null9TestMine', height);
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
