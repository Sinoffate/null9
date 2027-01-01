@TestOn('linux')
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/moods/mood_output.dart';
import 'package:null9/moods/moods.dart';

/// Needs PulseAudio with `pactl` and `parec`. It adds a silent output and removes it.
void main() {
  final ready = Platform.environment['NULL9_TEST_PULSE'] == '1';

  test(
    'repeats without a gap, follows the volume and fades out',
    () async {
      Future<String> pactl(List<String> arguments) async {
        final result = await Process.run('pactl', arguments);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        return (result.stdout as String).trim();
      }

      final module = await pactl([
        'load-module',
        'module-null-sink',
        'sink_name=null9_mood',
        'sink_properties=device.description=Test_mood',
      ]);
      addTearDown(() => pactl(['unload-module', module]));
      final record = await Process.start('parec', [
        '--device=null9_mood.monitor',
        '--format=s16le',
        '--rate=48000',
        '--channels=1',
        '--latency-msec=20',
      ]);
      final bytes = BytesBuilder();
      record.stdout.listen(bytes.add);
      Future<void> wait(int seconds) =>
          Future<void>.delayed(Duration(seconds: seconds));

      final playback = MoodOutput.forThisSystem().start(
        Mood.spaceship,
        volume: 1,
        speakerId: 'Test_mood',
      );
      // Longer than the sound, which lasts 40 seconds.
      await wait(47);
      playback.volume = 0.25;
      await wait(4);
      playback.stop();
      await playback.done;
      await wait(1);
      record.kill();
      await record.exitCode;

      final all = bytes.takeBytes();
      final heard = Int16List.sublistView(all, 0, all.length & ~1);
      const part = 48000 ~/ 10;
      final loudness = [
        for (var at = 0; at + part <= heard.length; at += part)
          sqrt(
            [for (var i = at; i < at + part; i++) heard[i] * heard[i]]
                    .reduce((a, b) => a + b) /
                part,
          ),
      ];
      final first = loudness.indexWhere((x) => x > 0);
      final last = loudness.lastIndexWhere((x) => x > 0);
      final usual = Mood.spaceship.make();
      final whole = sqrt(
        usual.fold<double>(0, (sum, x) => sum + x * x) / usual.length,
      );
      // Once it has faded in, and before it gets quieter.
      for (final (n, x) in loudness.sublist(first + 10, first + 440).indexed) {
        expect(x, inInclusiveRange(whole * 0.4, whole * 2), reason: 'part $n');
      }
      final quiet = loudness.sublist(last - 25, last - 10);
      final average = quiet.reduce((a, b) => a + b) / quiet.length;
      expect(average, inInclusiveRange(whole * 0.15, whole * 0.4));
      expect(loudness.last, 0);
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: ready ? false : 'set NULL9_TEST_PULSE=1 where PulseAudio runs',
  );

  test('says when the speaker or the sound system is gone', () async {
    final playback = MoodOutput.forThisSystem().start(Mood.rain, volume: 1);
    await playback.done;
    // Changes nothing any more, and breaks nothing.
    playback
      ..volume = 0.5
      ..stop();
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
