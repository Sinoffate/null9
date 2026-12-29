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

class _Heard implements SoundPlayer {
  final played = <Int16List>[];

  @override
  Future<void> play(Int16List samples, {String? speakerId}) async =>
      played.add(samples);

  @override
  SoundPlayback start(
    Int16List samples, {
    required String name,
    String? speakerId,
  }) => throw UnimplementedError();
}

void main() {
  late Directory folder;
  late OwnSounds own;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('null9_sounds');
    addTearDown(() => folder.deleteSync(recursive: true));
    own = OwnSounds(() async => folder);
  });

  XFile file(Uint8List bytes, [String name = 'Door bell.wav']) {
    final path = '${folder.path}/$name';
    File(path).writeAsBytesSync(bytes);
    return XFile(path);
  }

  Directory kept() => Directory('${folder.path}/sounds');

  test('keeps a copy that outlives the file', () async {
    final picked = file(wav());
    final sound = await own.add(picked);
    expect(sound.name, 'Door bell.wav');
    File(picked.path).deleteSync();
    expect(await own.read(sound), readWav(wav()));
    expect(
      kept().listSync().single.path,
      isNot(contains('Door')),
      reason: 'the app chooses the name',
    );
  });

  test('the same file twice is the same sound', () async {
    expect((await own.add(file(wav()))).id, (await own.add(file(wav()))).id);
    expect(kept().listSync(), hasLength(1));
  });

  test('refuses a file that is too big', () async {
    await expectLater(
      own.add(file(Uint8List(OwnSounds.maxBytes + 1))),
      throwsA(
        isA<SoundProblem>().having((p) => p.message, '', contains('2 MB')),
      ),
    );
    await expectLater(
      own.add(XFile('${folder.path}/gone.wav')),
      throwsA(isA<SoundProblem>()),
    );
  });

  test('a missing, changed or swapped copy is not played', () async {
    final sound = await own.add(file(wav()));
    final copy = kept().listSync().single as File;
    copy.writeAsBytesSync(Uint8List(1000));
    expect(await own.read(sound), isNull);
    copy.writeAsBytesSync(Uint8List(5000000));
    expect(await own.read(sound), isNull);
    copy.deleteSync();
    expect(await own.read(sound), isNull);
  });

  test('forgets the copies that nothing uses', () async {
    final a = await own.add(file(wav()));
    final b = await own.add(file(wav(seconds: 0.3)));
    await own.keepOnly([a]);
    expect(await own.read(a), isNotNull);
    expect(await own.read(b), isNull);
  });

  test('plays at its volume, and never goes silent', () async {
    final heard = _Heard();
    final player = TonePlayer(heard, own);
    final sound = await own.add(file(wav()));
    int loudest() => heard.played.last.reduce((a, b) => a > b ? a : b);

    expect(
      await player.play(Tone.mute, ToneChoice(file: sound, volume: 1)),
      isTrue,
    );
    expect(loudest(), closeTo(16384, 50));
    await player.play(Tone.mute, ToneChoice(file: sound, volume: 0.1));
    expect(loudest(), closeTo(1638, 10));

    await own.keepOnly([]);
    expect(await player.play(Tone.mute, ToneChoice(file: sound)), isFalse);
    final instead = heard.played.last;
    await player.play(Tone.mute, const ToneChoice());
    expect(instead, heard.played.last);
  });

  test('damaged choices fall back, and no path gets in', () {
    final fallback = ToneChoice.fromJson(Tone.mute, {
      'style': 'gone',
      'file': '../../secrets',
      'name': 'x',
      'volume': 'loud',
    });
    expect(fallback, const ToneChoice());
    // The original replaced this one.
    expect(
      ToneChoice.fromJson(Tone.mute, {'style': 'soft', 'volume': 0.3}),
      const ToneChoice(volume: 0.3),
    );
    expect(
      ToneChoice.fromJson(Tone.mute, {'volume': 0}).volume,
      Tone.mute.minVolume,
    );
    expect(ToneChoice.fromJson(Tone.mute, {'volume': 9}).volume, 1);
    expect(ToneChoice.fromJson(Tone.mute, {'volume': double.nan}).volume, 0.5);
    final own = ToneChoice(
      style: ToneStyle.bells,
      file: OwnSound(id: 'a' * 64, name: 'x.wav'),
      volume: 0.7,
    );
    expect(ToneChoice.fromJson(Tone.mute, own.toJson()), own);
  });
}
