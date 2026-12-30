// Reading and playing are tested in rust/. This tests that Dart can use them.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundboard/soundboard.dart';
import 'package:soundboard/src/library.dart' as rust;

/// A WAV file with one channel of [samples] at [rate].
Uint8List _wav(List<int> samples, {int rate = 48000}) {
  final data = Int16List.fromList(samples).buffer.asUint8List();
  final header = ByteData(44)
    ..setUint32(4, 36 + data.length, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, data.length, Endian.little);
  final file = header.buffer.asUint8List();
  for (final (at, word) in [
    (0, 'RIFF'),
    (8, 'WAVE'),
    (12, 'fmt '),
    (36, 'data'),
  ]) {
    file.setAll(at, word.codeUnits);
  }
  return Uint8List.fromList([...file, ...data]);
}

Matcher _fails(SoundProblem problem) => throwsA(
  isA<SoundException>().having((error) => error.problem, 'problem', problem),
);

void main() {
  test('uses only the WebRTC that came with the app', () {
    expect(
      webRtcPath('linux', '/opt/null9/null9'),
      '/opt/null9/lib/libflutter_webrtc_plugin.so',
    );
    expect(
      webRtcPath('windows', r'C:\Apps\Null9\null9.exe'),
      r'C:\Apps\Null9\flutter_webrtc_plugin.dll',
    );
  });

  test('reads a file at any rate', () async {
    final sound = await readSound(
      _wav([for (var i = 0; i < 24000; i++) i % 80 * 200 - 8000], rate: 24000),
    );
    expect(lengthOf(sound).inMilliseconds, closeTo(1000, 30));
  });

  for (final name in ['tone.mp3', 'tone.ogg']) {
    test('reads $name', () async {
      final sound = await readSound(
        File('rust/tests/sounds/$name').readAsBytesSync(),
      );
      expect(lengthOf(sound), greaterThan(const Duration(milliseconds: 100)));
    });
  }

  test('says what is wrong with others', () async {
    await expectLater(
      readSound(Uint8List.fromList('not a sound'.codeUnits)),
      _fails(SoundProblem.unreadable),
    );
    await expectLater(readSound(Uint8List(0)), _fails(SoundProblem.unreadable));
    await expectLater(
      readSound(_wav(List.filled(48000, 0))),
      _fails(SoundProblem.silent),
    );
    await expectLater(
      readSound(_wav(List.filled(16 * 48000, 5000))),
      _fails(SoundProblem.tooLong),
    );
  });

  // Phones have no Rust half. Leaving a call stops the soundboard there too.
  test('leaves the Rust half alone on phones', () async {
    // Takes the sound in place of WebRTC. It only reads, on any thread.
    final rust.Capture capture = DynamicLibrary.process().lookup('strnlen');
    using((arena) {
      final sound = arena<Int16>(soundRate);
      rust.play(sound, soundRate, capture);
    });
    const SoundboardOutput(system: 'android').stop();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(const SoundboardOutput().position, isNotNull);

    const SoundboardOutput().stop();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(const SoundboardOutput().position, isNull);
  });
}
