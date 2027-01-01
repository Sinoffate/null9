import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speech/speech.dart';
import 'package:speech/src/resample.dart';

Int16List _tone(int hertz, int rate) => Int16List.fromList([
  for (var i = 0; i < rate; i++)
    (sin(2 * pi * hertz * i / rate) * 16000).round(),
]);

int _loudest(Int16List sound) =>
    sound.fold(0, (peak, sample) => max(peak, sample.abs()));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('another rate', () {
    for (final rate in [16000, 22050, 24000, 44100, 96000]) {
      test('keeps the sound at $rate', () {
        final made = resample(_tone(1000, rate), from: rate, to: speechRate);
        final wanted = _tone(1000, speechRate);
        expect(made.length, speechRate);
        // The ends have nothing beside them to work with.
        for (var i = 1000; i < 47000; i++) {
          expect(made[i], closeTo(wanted[i], 40), reason: '$i');
        }
      });
    }

    test('adds no false tones', () {
      final made = resample(_tone(40000, 96000), from: 96000, to: speechRate);
      expect(_loudest(Int16List.sublistView(made, 1000, 47000)), lessThan(40));
    });

    test('takes nothing, and very little', () {
      expect(resample(Int16List(0), from: 16000, to: speechRate), isEmpty);
      final one = Int16List.fromList([9000]);
      expect(resample(one, from: 16000, to: speechRate), hasLength(3));
    });
  });

  group('the voices of this computer', () {
    final maker = SpeechMaker.forThisSystem();

    // GitHub's Windows machines have some. The package waits up to a minute for each answer.
    const long = Timeout(Duration(minutes: 3));
    test(
      'speak on Windows',
      timeout: long,
      skip: !Platform.isWindows,
      () async {
        final voices = await maker.voices();
        expect(voices, isNotEmpty);
        for (final voice in voices) {
          expect(voice.name, isNotEmpty);
          expect(voice.language, matches(RegExp('^[a-z]{2,3}(-|\$)')));
        }
        final usual = await maker.speak(
          'Watch the door on the left, über 9000 🎉',
        );
        expect(usual.length, inInclusiveRange(speechRate, speechRate * 10));
        expect(_loudest(usual), greaterThan(1000));

        final chosen = await maker.speak('Left', voiceId: voices.last.id);
        expect(_loudest(chosen), greaterThan(1000));
        // One that was removed since.
        expect(await maker.speak('Left', voiceId: 'gone'), isNotEmpty);

        final fast = await maker.speak(
          'Watch the door on the left, über 9000 🎉',
          speed: 2,
        );
        expect(fast.length, lessThan(usual.length * 0.8));
      },
    );

    test('speaks on Linux', skip: !Platform.isLinux, () async {
      final voices = await maker.voices();
      expect(voices, const [
        SpeechVoice(id: 'slt', name: 'Flite', language: 'en-US'),
      ]);
      const text = 'Watch the door on the left, über 9000 🎉';
      final usual = await maker.speak(text);
      expect(usual.length, inInclusiveRange(speechRate, speechRate * 10));
      expect(_loudest(usual), greaterThan(1000));
      expect(await maker.speak('Left', voiceId: 'gone'), isNotEmpty);

      final fast = await maker.speak(text, speed: 2);
      expect(fast.length, lessThan(usual.length * 0.8));

      // It knows no other alphabet, and says nothing instead of failing.
      expect(await maker.speak('привет 🎉'), isEmpty);
    });
  });

  group('a phone', () {
    const channel = MethodChannel('null9/speech');
    const maker = PhoneSpeechMaker();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    late Object? Function() answer;

    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return answer();
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('lists its voices', () async {
      answer = () => [
        {'id': 'en-us-x', 'name': 'Voice 1', 'language': 'en-US'},
      ];
      expect(await maker.voices(), const [
        SpeechVoice(id: 'en-us-x', name: 'Voice 1', language: 'en-US'),
      ]);
    });

    test('hands back sound at our rate', () async {
      final sound = Int16List.fromList(List.filled(24000, 5000));
      answer = () => {'rate': 24000, 'sound': sound.buffer.asUint8List()};
      final spoken = await maker.speak('Left', voiceId: 'x', speed: 9);
      expect(spoken, hasLength(speechRate));
      expect(spoken[speechRate ~/ 2], closeTo(5000, 20));
      expect(calls.single.arguments, {
        'text': 'Left',
        'voice': 'x',
        'speed': 3,
      });
    });

    test('gives up on a phone that never answers', () {
      fakeAsync((time) {
        messenger.setMockMethodCallHandler(
          channel,
          (_) => Completer<Object?>().future,
        );
        final problems = <Object>[];
        maker.speak('Left').then<void>((_) {}, onError: problems.add);
        maker.voices().then<void>((_) {}, onError: problems.add);
        time.elapse(const Duration(seconds: 24));
        expect(problems, isEmpty);
        time.elapse(const Duration(seconds: 2));
        expect(problems, [SpeechProblem.tooSlow, SpeechProblem.tooSlow]);
      });
    });

    test('gets no more than the longest text', () async {
      answer = () => {'rate': 24000, 'sound': Uint8List(4)};
      Future<String> sent(String text) async {
        await maker.speak(text);
        return (calls.last.arguments as Map)['text'] as String;
      }

      expect(await sent('a' * longestText), hasLength(longestText));
      expect(await sent('a' * 9000), hasLength(longestText));
      final split = 'a' * (longestText - 1);
      expect(await sent('$split🎉🎉'), split);
    });

    test('says what is wrong, without the text', () async {
      answer = () => throw PlatformException(code: 'no_voice');
      await expectLater(maker.speak('Left'), throwsA(SpeechProblem.noVoice));
      answer = () => throw PlatformException(code: 'failed');
      await expectLater(maker.speak('Left'), throwsA(SpeechProblem.failed));
      answer = () => null;
      await expectLater(maker.speak('Left'), throwsA(SpeechProblem.failed));
    });
  });
}
