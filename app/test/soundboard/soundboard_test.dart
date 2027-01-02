import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/soundboard/board_sound.dart';
import 'package:null9/soundboard/sound_files.dart';
import 'package:null9/soundboard/soundboard.dart';
import 'package:null9/state/settings.dart';
import 'package:soundboard/soundboard.dart' show SoundException, SoundProblem;

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import 'fake_sounds.dart';

void main() {
  late FakeCallService calls;
  late Settings settings;
  late FakeSoundFiles files;
  late FakeSoundPlayer player;
  late Soundboard board;

  Soundboard make() => Soundboard(
    calls: calls,
    settings: settings,
    player: player,
    speakerId: () => 's2',
    files: files,
  );

  setUp(() {
    calls = FakeCallService()
      ..state.value = const CallState(phase: CallPhase.inCall);
    settings = Settings(FakeSettingsStore());
    files = FakeSoundFiles();
    player = FakeSoundPlayer();
    board = make();
    addTearDown(() => board.dispose());
  });

  Future<BoardSound> add(String name) async {
    files.pickNext(name);
    expect(await board.add(), isNull);
    return board.sounds.last;
  }

  group('adding a file', () {
    test('names the sound after it, and keeps it for the next start', () async {
      final sound = await add('Air horn.wav');
      expect(sound.name, 'Air horn');
      expect(sound.length, const Duration(seconds: 3));
      expect(files.saved.keys, [sound.id]);
      final next = make();
      addTearDown(next.dispose);
      expect(next.sounds.single.toJson(), sound.toJson());
    });

    test('shortens a long name', () async {
      final sound = await add('${'a' * 90}.mp3');
      expect(sound.name, 'a' * Soundboard.longestName);
    });

    test('does nothing when none is picked', () async {
      expect(await board.add(), isNull);
      expect(board.sounds, isEmpty);
    });

    test('does not read one that is too large', () async {
      files.picked = (
        name: 'film.wav',
        size: Soundboard.largestFile + 1,
        read: () => fail('It was read.'),
      );
      expect(
        await board.add(),
        'film.wav was not added. It has 6 MB, and a sound file can have 5 MB.',
      );
      expect(board.sounds, isEmpty);
    });

    for (final (failure, words) in [
      (
        const SoundException(SoundProblem.unreadable),
        'It is damaged, or it is not a WAV, OGG Vorbis or MP3 file.',
      ),
      (
        const SoundException(
          SoundProblem.tooLong,
          length: Duration(minutes: 3, seconds: 10),
        ),
        'It is 3 minutes long, and a sound can last 15 seconds.',
      ),
      (
        const SoundException(SoundProblem.tooLong),
        'It is too long. A sound can last 15 seconds.',
      ),
      (
        const SoundException(SoundProblem.silent),
        'There is nothing to hear in it.',
      ),
      (
        const FileSystemException('full'),
        'It could not be read, or there is no room left on this device.',
      ),
    ]) {
      test('says why not: $words', () async {
        files
          ..pickNext('a.mp3')
          ..failure = failure;
        expect(await board.add(), 'a.mp3 was not added. $words');
        expect(board.sounds, isEmpty);
        expect(files.saved, isEmpty);
      });
    }
  });

  test('names and volumes are kept', () async {
    final sound = await add('a.wav');
    board
      ..rename(sound, 'Ta-da')
      ..setVolume(sound, 0.5);
    final saved = loadSounds(settings).single;
    expect((saved.name, saved.volume), ('Ta-da', 0.5));
  });

  test('removing one deletes its file and stops it', () async {
    final sound = await add('a.wav');
    await board.press(sound);
    await board.remove(sound);
    expect(calls.soundPosition, isNull);
    expect(files.saved, isEmpty);
    expect(loadSounds(settings), isEmpty);
  });

  group('settings that someone changed by hand', () {
    const good =
        '{"id":"0123456789abcdef","name":"a","file":"a.wav","length":900,'
        '"volume":7}';
    for (final (saved, count) in [
      ('[', 0),
      ('{}', 0),
      ('[3, null, $good]', 1),
      // The id is the name of a file.
      ('[${good.replaceFirst('0123456789abcdef', '../../secret')}]', 0),
      ('[${good.replaceFirst('900', '0')}]', 0),
    ]) {
      test(saved, () {
        settings.setChoice('soundboard.sounds', saved);
        final sounds = loadSounds(settings);
        expect(sounds, hasLength(count));
        for (final sound in sounds) {
          expect(sound.volume, 1);
        }
      });
    }
  });

  group('a press', () {
    test('comes after a typed line, unless it is taken back', () async {
      final sound = await add('One.wav');
      await calls.playSound(Int16List(9), use: SentSound.line);
      final press = board.press(sound);
      await pumpEventQueue();
      expect(board.isHeld, isTrue);
      expect(calls.sentSound, SentSound.line);
      calls.soundPosition = null;
      await press;
      expect(board.isHeld, isFalse);
      expect(calls.sentSound, SentSound.board);
      await board.stop();

      await calls.playSound(Int16List(9), use: SentSound.line);
      final again = board.press(sound);
      await pumpEventQueue();
      await board.press(sound);
      await again;
      expect(board.playing, isNull);
      expect(calls.sentSound, SentSound.line);
    });

    test('is over when a moderator mutes the person meanwhile', () async {
      final sound = await add('One.wav');
      await calls.playSound(Int16List(9), use: SentSound.line);
      final press = board.press(sound);
      await pumpEventQueue();
      calls
        ..soundPosition = null
        ..state.value = const CallState(
          phase: CallPhase.inCall,
          maySpeak: false,
        );
      await press;
      expect(board.playing, isNull);
      expect(calls.sentSound, isNull);
    });

    test('plays into the call and to the person, at its volume', () async {
      final sound = await add('a.wav');
      board.setVolume(sound, 0.5);
      await board.press(board.sounds.single);
      expect(board.playing?.id, sound.id);
      expect(calls.playedSound, files.sound);
      expect(calls.soundVolume, 0.5);
      expect(player.played.single.samples.first, 50);
      expect(player.played.single.speakerId, 's2');
    });

    test('of the same sound stops it', () async {
      final sound = await add('a.wav');
      await board.press(sound);
      await board.press(sound);
      expect(board.playing, isNull);
      expect(calls.soundPosition, isNull);
      expect(player.played.single.isOver, isTrue);
    });

    test('of another one replaces it', () async {
      final one = await add('a.wav');
      final two = await add('b.wav');
      await board.press(one);
      await board.press(two);
      expect(board.playing, two);
      expect([for (final one in player.played) one.isOver], [true, false]);
    });

    test('is silent for someone who is deafened', () async {
      final sound = await add('a.wav');
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        isDeafened: true,
      );
      await board.press(sound);
      expect(calls.playedSound, isNotNull);
      expect(player.played, isEmpty);
    });

    test('that fails leaves nothing playing', () async {
      final sound = await add('a.wav');
      calls.soundError = const CallException('No.');
      await expectLater(board.press(sound), throwsA(isA<CallException>()));
      expect(board.playing, isNull);
      expect(player.played, isEmpty);
    });

    test('says so when the file is gone', () async {
      final sound = await add('a.wav');
      files.saved.clear();
      await expectLater(
        board.press(sound),
        throwsA(
          isA<CallException>().having(
            (error) => error.message,
            'message',
            contains('The file of a is gone'),
          ),
        ),
      );
      expect(calls.playedSound, isNull);
      expect(board.playing, isNull);
    });
  });

  testWidgets('a sound that has ended is over', (tester) async {
    final sound = await add('a.wav');
    await board.press(sound);
    calls.soundPosition = const Duration(seconds: 1);
    await tester.pump(const Duration(milliseconds: 200));
    expect(board.position, const Duration(seconds: 1));
    calls.soundPosition = null;
    await tester.pump(const Duration(milliseconds: 200));
    expect(board.playing, isNull);
    // The end of it is still on its way to the person's ears.
    expect(player.played.single.isOver, isFalse);
  });

  test('losing the right to speak ends it for the person too', () async {
    final sound = await add('a.wav');
    await board.press(sound);
    calls
      ..soundPosition = null
      ..state.value = const CallState(phase: CallPhase.inCall, maySpeak: false);
    expect(board.playing, isNull);
    expect(player.played.single.isOver, isTrue);
  });

  test('trying one out never reaches the call', () async {
    final sound = await add('a.wav');
    final trying = board.tryOut(sound);
    await pumpEventQueue();
    expect(board.trying, sound);
    expect(calls.playedSound, isNull);
    player.played.single.stop();
    await trying;
    expect(board.trying, isNull);
  });

  test('sounds are kept as files, and what is damaged is refused', () async {
    final folder = Directory.systemTemp.createTempSync('null9_sounds');
    addTearDown(() => folder.deleteSync(recursive: true));
    final files = SystemSoundFiles(() async => folder);
    const id = '0123456789abcdef';
    expect(await files.load(id), isNull);
    await files.save(id, Int16List.fromList([1, -2, 3]));
    expect(await files.load(id), [1, -2, 3]);
    File('${folder.path}/sounds/$id.pcm').writeAsBytesSync([1, 0, 9]);
    expect(await files.load(id), [1]);
    File('${folder.path}/sounds/$id.pcm').writeAsBytesSync(Uint8List(1 << 21));
    expect(await files.load(id), isNull);
    await files.delete(id);
    await files.delete(id);
    expect(await files.load(id), isNull);
  });

  test('lengths are easy to read', () {
    expect(lengthInWords(const Duration(milliseconds: 200)), '1 second');
    expect(lengthInWords(const Duration(milliseconds: 2600)), '3 seconds');
    expect(lengthInWords(const Duration(seconds: 190)), '3 minutes');
  });
}
