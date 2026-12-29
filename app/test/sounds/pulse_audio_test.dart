@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/sounds/own_sounds.dart';
import 'package:null9/sounds/sound_player.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tone_player.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/sounds/wav_reader.dart';

import 'wav.dart';

/// Needs PulseAudio with `pactl` and `parec`. It adds two silent outputs and removes them.
void main() {
  final ready = Platform.environment['NULL9_TEST_PULSE'] == '1';

  test('plays on the chosen output, and elsewhere when that is gone', () async {
    Future<String> pactl(List<String> arguments) async {
      final result = await Process.run('pactl', arguments);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return (result.stdout as String).trim();
    }

    Future<void> addOutput(String name, String description) async {
      final module = await pactl([
        'load-module',
        'module-null-sink',
        'sink_name=$name',
        'sink_properties=device.description=$description',
      ]);
      addTearDown(() => pactl(['unload-module', module]));
    }

    await addOutput('null9_a', 'Test_speaker_A');
    await addOutput('null9_b', 'Test_speaker_B');
    final before = await pactl(['get-default-sink']);
    await pactl(['set-default-sink', 'null9_a']);
    addTearDown(() => pactl(['set-default-sink', before]));

    /// The loudest sample that [output] plays meanwhile.
    Future<int> loudest(String output, Future<void> Function() play) async {
      final record = await Process.start('parec', [
        '--device=$output.monitor',
        '--format=s16le',
        '--rate=48000',
        '--channels=1',
        '--latency-msec=20',
      ]);
      final heard = BytesBuilder();
      record.stdout.listen(heard.add);
      record.stderr.transform(utf8.decoder).listen(printOnFailure);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await play();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      record.kill();
      await record.exitCode;
      final bytes = heard.takeBytes();
      return Int16List.sublistView(
        bytes,
        0,
        bytes.length & ~1,
      ).fold<int>(0, (loudest, x) => x.abs() > loudest ? x.abs() : loudest);
    }

    final player = TonePlayer.forThisSystem()!;
    Future<void> onB() =>
        player.play(Tone.mute, const ToneChoice(), speakerId: 'Test_speaker_B');
    expect(await loudest('null9_b', onB), greaterThan(3000));
    expect(await loudest('null9_a', onB), 0);
    Future<void> onGone() => player.play(
      Tone.unmute,
      const ToneChoice(),
      speakerId: 'Unplugged headphones',
    );
    expect(await loudest('null9_a', onGone), greaterThan(3000));
    expect(
      await loudest(
        'null9_a',
        () => player.play(Tone.deafen, const ToneChoice()),
      ),
      greaterThan(3000),
    );

    final folder = Directory.systemTemp.createTempSync('null9_sounds');
    addTearDown(() => folder.deleteSync(recursive: true));
    final picked = File('${folder.path}/bell.wav')..writeAsBytesSync(wav());
    final own = await OwnSounds(() async => folder).add(XFile(picked.path));
    final withOwn = TonePlayer(
      SoundPlayer.forThisSystem()!,
      OwnSounds(() async => folder),
    );
    Future<int> at(double volume) => loudest(
      'null9_a',
      () => withOwn.play(Tone.mute, ToneChoice(file: own, volume: volume)),
    );
    expect(await at(1), closeTo(16384, 800));
    expect(await at(0.1), closeTo(1638, 100));

    // A long sound can be ended early.
    final long = readWav(wav(seconds: 10), maxSeconds: 10);
    final took = Stopwatch();
    expect(
      await loudest('null9_b', () async {
        took.start();
        final playback = SoundPlayer.forJoinSounds().start(
          long,
          name: 'Join sounds',
          speakerId: 'Test_speaker_B',
        );
        await Future<void>.delayed(const Duration(seconds: 1));
        playback.stop();
        await playback.done;
        took.stop();
      }),
      closeTo(16384, 800),
    );
    expect(took.elapsedMilliseconds, lessThan(3000));
  }, skip: ready ? false : 'set NULL9_TEST_PULSE=1 where PulseAudio runs');

  test('a missing sound system breaks nothing', () async {
    await TonePlayer.forThisSystem()!.play(Tone.mute, const ToneChoice());
  });

  test('says whether all of it was played', () async {
    const player = SoundPlayer.forJoinSounds;
    SoundPlayback start() => player().start(recordingSound(), name: 'Test');
    expect(await start().done, isTrue);
    final stopped = start();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    stopped.stop();
    expect(await stopped.done, isFalse);
  }, skip: ready ? false : 'set NULL9_TEST_PULSE=1 where PulseAudio runs');

  test('says when there is no sound system', () async {
    final player = SoundPlayer.forJoinSounds();
    expect(await player.start(recordingSound(), name: 'Test').done, isFalse);
  }, skip: _hasSound() ? 'needs a computer with no sound system' : false);
}

bool _hasSound() {
  try {
    return Process.runSync('pactl', ['info']).exitCode == 0;
  } on ProcessException {
    // It is not installed. The sound system can still be.
    return Platform.environment['XDG_CURRENT_DESKTOP'] != null;
  }
}
