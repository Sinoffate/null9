import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/sound_packs/pack_choices.dart';
import 'package:null9/sound_packs/pack_in_use.dart';
import 'package:null9/sound_packs/sound_pack.dart';
import 'package:null9/sounds/own_sounds.dart';
import 'package:null9/sounds/tone_choice.dart';
import 'package:null9/sounds/tones.dart';

Int16List beep({
  double seconds = 0.2,
  double pitch = 440,
  double loudness = 0.2,
}) => Int16List.fromList([
  for (var i = 0; i < seconds * toneRate; i++)
    (sin(2 * pi * pitch * i / toneRate) * loudness * 32767).round(),
]);

double strengthOf(Int16List samples) =>
    sqrt(samples.fold(0.0, (sum, s) => sum + s * s) / samples.length) / 32768;

/// The file of a pack with [change] made to it.
List<int> file([void Function(Map<String, Object?> json)? change]) {
  final json = jsonDecode(
    utf8.decode(writeSoundPack(SoundPack('Frogs', {Tone.mute: beep()}))),
  ) as Map<String, Object?>;
  change?.call(json);
  return utf8.encode(jsonEncode(json));
}

List<int> withSound(String name, Object? sound) =>
    file((json) => (json['sounds']! as Map<String, Object?>)[name] = sound);

Matcher refuses([String words = '']) => throwsA(
  isA<SoundPackException>().having(
    (e) => '${e.title} ${e.message}',
    'words',
    contains(words),
  ),
);

void main() {
  test('a pack comes back as it was shared', () async {
    final pack = SoundPack('Zoë’s bells', {
      for (final tone in packTones) tone: beep(pitch: 300 + 50.0 * tone.index),
    });
    final read = await readSoundPack(writeSoundPack(pack));
    expect(read.name, pack.name);
    expect(read.sounds, pack.sounds);
  });

  test('refuses anything that Null9 would not have written', () {
    for (final bad in [
      utf8.encode('<script>'),
      [0xff],
      utf8.encode('[]'),
      file((json) => json['more'] = 1),
      file((json) => json.remove('name')),
      file((json) => json['name'] = ' x'),
      file((json) => json['name'] = 'a\u202eb'),
      file((json) => json['sounds'] = <String, Object?>{}),
      file((json) => json['sounds'] = [1]),
      withSound('mute', null),
      withSound('mute', ''),
      withSound('mute', base64Encode([1, 2, 3])),
      withSound('mute', 'https://example.org/x.wav'),
      withSound('unmute', base64Encode(Uint8List(3 * toneRate * 2 + 2))),
      List.filled(largestSoundPack + 1, 0x20),
    ]) {
      expect(() => readSoundPackHere(bad), refuses());
    }
    expect(
      () => readSoundPackHere(file((json) => json['null9_sounds'] = 2)),
      refuses('newer version'),
    );
  });

  test('holds no sound that nobody may change', () {
    final sound = base64Encode(Uint8List(200));
    for (final name in ['recording', 'whisper', 'nobody_hears', 'join_sound']) {
      expect(() => readSoundPackHere(withSound(name, sound)), refuses());
    }
  });

  test('a sound that is too loud gets quieter, and others stay', () {
    final loud = beep(loudness: 1);
    final soft = beep(loudness: 0.1);
    final pack = SoundPack('x', {Tone.mute: loud, Tone.unmute: soft});
    expect(strengthOf(loud), greaterThan(0.7));
    expect(strengthOf(pack.sounds[Tone.mute]!), closeTo(0.2, 0.01));
    expect(pack.sounds[Tone.unmute], soft);

    // Reading it again changes nothing more, or nobody could tell that they use it already.
    expect(pack.quieted, {Tone.mute});
    for (var pitch = 200; pitch < 2000; pitch += 37) {
      final once = SoundPack('x', {
        Tone.mute: beep(pitch: pitch.toDouble(), loudness: 0.9),
      });
      final twice = SoundPack('x', once.sounds);
      expect(twice.quieted, isEmpty);
      expect(twice.ids, once.ids);
    }

    // Also when it comes from someone whose app did not do that.
    final bytes = ByteData(loud.lengthInBytes);
    for (final (i, sample) in loud.indexed) {
      bytes.setInt16(i * 2, sample, Endian.little);
    }
    final read = readSoundPackHere(
      withSound('mute', base64Encode(bytes.buffer.asUint8List())),
    );
    expect(strengthOf(read.sounds[Tone.mute]!), closeTo(0.2, 0.01));
  });

  test('no pack makes muting silent', () {
    final still = Int16List(toneRate ~/ 5);
    for (final nothing in [
      still,
      beep(loudness: 0.01),
      // Loud, but nobody hears it.
      Int16List(toneRate ~/ 5)..fillRange(0, toneRate ~/ 5, 32767),
      beep(pitch: 10, loudness: 1),
      beep(pitch: 22000, loudness: 1),
    ]) {
      for (final tone in Tone.values.where((tone) => tone.minVolume > 0)) {
        expect(() => SoundPack('x', {tone: nothing}), refuses('too quiet'));
      }
    }
    // It would come after the next sound, or after someone spoke.
    final late = Int16List.fromList([...Int16List(toneRate ~/ 2), ...beep()]);
    expect(() => SoundPack('x', {Tone.mute: late}), refuses('too quiet'));
    final soon = Int16List.fromList([...Int16List(toneRate ~/ 5), ...beep()]);
    expect(SoundPack('x', {Tone.mute: soon}).sounds, hasLength(1));
    // Someone can turn these off anyway.
    expect(SoundPack('x', {Tone.join: still}).sounds, hasLength(1));
  });

  test('every sound of a pack can be a built-in one', () {
    for (final style in ToneStyle.values) {
      final pack = SoundPack('x', {
        for (final tone in packTones) tone: tone.samples(style),
      });
      expect(writeSoundPack(pack).length, lessThan(largestSoundPack));
    }
  });

  test('says when the sounds are too long together', () {
    final pack = SoundPack('x', {
      for (final tone in packTones) tone: beep(seconds: 3),
    });
    expect(
      () => writeSoundPack(pack),
      refuses('about 7 seconds Yours last 24. '),
    );
    expect(() => SoundPack('x', {Tone.join: beep(seconds: 3.1)}), refuses());
  });

  test('knows a file by its ending and size', () {
    expect(mayBeSoundPack(name: 'A.Null9Sounds', size: 10), isTrue);
    expect(mayBeSoundPack(name: 'a.null9theme', size: 10), isFalse);
    expect(mayBeSoundPack(name: 'a.null9sounds', size: 1000001), isFalse);
    final attached = soundPackAttachment(
      'Zoë’s bells',
      writeSoundPack(SoundPack('Zoë’s bells', {Tone.mute: beep()})),
    );
    expect(attached.name, 'zo-s-bells.null9sounds');
  });

  group('choosing', () {
    late OwnSounds own;
    setUp(() {
      final folder = Directory.systemTemp.createTempSync('null9_packs');
      addTearDown(() => folder.deleteSync(recursive: true));
      own = OwnSounds(() async => folder);
    });

    test('a pack plays, the rest is built in, and volumes stay', () async {
      final before = {
        Tone.mute: const ToneChoice(style: ToneStyle.bells, volume: 0.3),
        Tone.join: const ToneChoice(style: ToneStyle.retro, volume: 0),
      };
      final pack = SoundPack('Frogs', {Tone.mute: beep()});
      final after = await choicesFor(pack, before, own);
      expect(after.keys, unorderedEquals(packTones));
      expect(after[Tone.mute]!.file!.name, 'Frogs');
      expect(after[Tone.mute]!.volume, 0.3);
      expect(await own.read(after[Tone.mute]!.file!), pack.sounds[Tone.mute]);
      expect(after[Tone.join], const ToneChoice(volume: 0));
      expect(after[Tone.arrive], const ToneChoice());
    });

    test('a pack leaves sounds alone that no pack holds', () async {
      final before = {Tone.hand: const ToneChoice(volume: 0.3)};
      final pack = SoundPack('Frogs', {Tone.mute: beep()});
      final after = await choicesFor(pack, before, own);
      expect(after[Tone.hand], before[Tone.hand]);
      expect(isPack(pack.ids, after), isTrue);
      expect(tonesToShare({Tone.hand: after[Tone.mute]!}), isEmpty);
    });

    test('says when there is no room for the sounds', () async {
      final folder = Directory.systemTemp.createTempSync('null9_packs');
      addTearDown(() => folder.deleteSync(recursive: true));
      // Nothing can be written below a file.
      final file = File('${folder.path}/file')..createSync();
      final full = OwnSounds(() async => Directory(file.path));
      await expectLater(
        choicesFor(SoundPack('Frogs', {Tone.mute: beep()}), {}, full),
        refuses('disk may be full'),
      );
    });

    test('undo has the files from before', () async {
      final mine = await own.keep(beep(pitch: 700), 'Mine.wav');
      final before = {Tone.mute: ToneChoice(file: mine)};
      await choicesFor(SoundPack('Frogs', {Tone.mute: beep()}), before, own);
      expect(await own.read(mine), beep(pitch: 700));
    });

    test('shares what differs from the original sounds', () async {
      final mine = await own.keep(beep(), 'Mine.wav');
      final file = await packOf('Mix', {
        Tone.mute: ToneChoice(file: mine, volume: 0.1),
        Tone.unmute: const ToneChoice(style: ToneStyle.bells),
        Tone.join: const ToneChoice(volume: 1),
      }, own);
      final pack = readSoundPackHere(file);
      expect(pack.name, 'Mix');
      expect(pack.sounds.keys, [Tone.mute, Tone.unmute]);
      expect(pack.sounds[Tone.mute], beep());
    });

    test('says why there is nothing to share', () async {
      await expectLater(packOf('x', {}, own), refuses('original sounds'));
      final gone = OwnSound(id: 'a' * 64, name: 'Gone.wav');
      await expectLater(
        packOf('x', {Tone.deafen: ToneChoice(file: gone)}, own),
        refuses('Deafen'),
      );
    });
  });
}
