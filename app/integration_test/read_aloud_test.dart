// Reads a message out loud during a real call that is shared and recorded, and looks for the
// voice where it must not be. It needs what watch_share_test.dart needs, `parec`, and ffmpeg
// to read the recording. Nothing else may play on this machine meanwhile.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/read_aloud/read_aloud.dart';
import 'package:null9/sounds/sound_player.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/settings.dart';
import 'package:speech/speech.dart';

import '../test/fake_session_store.dart';
import '../test/fake_settings_store.dart';
import 'test_server.dart';
import 'tones.dart';
import 'two_microphones.dart';
import 'watch_person.dart';

const _voice = 1500;
const _microphone = 440;
const _game = 1000;

/// A voice that only hums.
class _Hum implements SpeechMaker {
  @override
  Future<List<SpeechVoice>> voices() async => const [];

  @override
  Future<Int16List> speak(
    String text, {
    String? voiceId,
    double speed = 1,
  }) async => Int16List.fromList([
    for (var i = 0; i < speechRate * 40; i++)
      (sin(2 * pi * _voice * i / speechRate) * 16000).round(),
  ]);
}

/// How loud a tone is in the last second of [sound], which has one channel.
double _loudness(Int16List sound, int hertz) {
  final last = Int16List.sublistView(sound, sound.length - speechRate);
  var (real, other) = (0.0, 0.0);
  for (final (i, sample) in last.indexed) {
    final turn = 2 * pi * hertz * i / speechRate;
    real += sample * cos(turn);
    other += sample * sin(turn);
  }
  return sqrt(real * real + other * other) / speechRate * 2;
}

Int16List _samples(List<int> bytes) {
  final whole = Uint8List.fromList(bytes);
  return whole.buffer.asInt16List(0, whole.length ~/ 2);
}

/// Two seconds of what a speaker plays.
Future<Int16List> _heardOn(String speaker) async {
  final listener = await Process.start('parec', [
    '--device=$speaker.monitor',
    '--rate=$speechRate',
    '--channels=1',
    '--format=s16le',
  ]);
  final bytes = <int>[];
  final listening = listener.stdout.listen(bytes.addAll);
  await until('two seconds were heard', () => bytes.length > speechRate * 4);
  listener.kill();
  await listening.cancel();
  return _samples(bytes);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('only the person hears the voice that reads', (tester) async {
    await addMicrophoneInRoom('Null9TestVoice');
    await play(
      'Null9TestVoiceRoom',
      left: _microphone,
      right: _microphone,
      isOwn: true,
    );
    await chooseForSystem('Null9TestVoice');
    // Or the microphone would hear what the others say.
    await addSpeaker('Null9TestSpeaker');
    await chooseSpeaker('Null9TestSpeaker');
    await addSpeaker('Null9TestGame');
    await play('Null9TestGame', left: _game, right: _game, isOwn: false);

    final call = await TestCall.create();
    final folder = Directory.systemTemp.createTempSync('read_aloud');
    addTearDown(() => folder.deleteSync(recursive: true));
    Future<WatchPerson> inCall() async {
      final one = await WatchPerson.start(await call.person());
      addTearDown(() async {
        await one.service.leave();
        one.session.dispose();
      });
      // Anything else would take a steady tone for noise.
      await one.service.setNoiseSuppression(NoiseSuppression.off);
      await one.join(call.channel);
      await until(
        'they are in the call',
        () => one.service.state.value.isPrivate,
      );
      return one;
    }

    final sharer = await inCall();
    final other = await inCall();
    await other.service.setMuted(true);
    await sharer.share(withSound: true);
    await other.watch(sharer, call.channel);
    await until('there is sound', () => other.watched.hasSound);
    // Both are in one app here, which plays what the other hears.
    other.watching.setVolume(other.watched, 0);
    await other.service.setVolume(
      other.service.state.value.people.firstWhere((one) => !one.isMe),
      0,
    );

    final settings = Settings(FakeSettingsStore());
    final app = AppModel(
      store: FakeSessionStore(),
      voice: sharer.session.voice,
      makeApi: (_) => throw UnimplementedError(),
      connectLive: (_, _) => throw UnimplementedError(),
      settings: settings,
    );
    final reader = ReadAloud(
      app: app,
      maker: _Hum(),
      player: SoundPlayer.forJoinSounds(),
    );
    addTearDown(reader.dispose);
    reader.choices.volume = 1;
    final reading = reader.tryVoice();
    await Future<void>.delayed(const Duration(seconds: 3));

    Future<void> hears() async {
      expect(reader.isReading, isTrue);
      final speaker = _loudness(await _heardOn('Null9TestSpeaker'), _voice);
      debugPrint('speaker: $speaker');
      expect(speaker, greaterThan(3000));
    }

    await hears();
    final microphone = await tonesOf(
      other.soundOf(other.service.room, isShare: false)!,
    );
    final share = await tonesOf(
      other.soundOf(other.service.room, isShare: true)!,
    );
    final file = '${folder.path}/call.flac';
    await sharer.service.startRecording(file);
    await Future<void>.delayed(const Duration(seconds: 3));
    await sharer.service.stopRecording();
    await hears();
    reader.stop();
    await reading;

    final decoded = await Process.run('ffmpeg', [
      ...['-v', 'error', '-i', file, '-f', 's16le', '-ac', '1', '-'],
    ], stdoutEncoding: null);
    expect(decoded.stderr, '');
    final recording = _samples(decoded.stdout as List<int>);
    debugPrint('microphone: $microphone, share: $share');
    debugPrint(
      'recording: ${_loudness(recording, _microphone)} '
      '${_loudness(recording, _voice)}',
    );

    // Each has what belongs in it.
    expect(microphone[_microphone]!.$1, greaterThan(1000));
    expect(share[_game]!.$1, greaterThan(3000));
    expect(_loudness(recording, _microphone), greaterThan(1000));
    // The voice is in none of them.
    expect(microphone[_voice]!.$1, lessThan(5));
    expect(share[_voice]!.$1, lessThan(5));
    expect(share[_voice]!.$2, lessThan(5));
    expect(_loudness(recording, _voice), lessThan(5));
  });
}
