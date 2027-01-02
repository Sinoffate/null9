// Runs real calls in which someone types and a computer's voice reads it out. It needs what
// soundboard_test needs, and a voice on this device.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/sound_sender.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/type_to_talk/type_to_talk.dart';
import 'package:soundboard/soundboard.dart' show soundRate;
import 'package:speech/speech.dart';

import '../test/fake_settings_store.dart';
import 'test_server.dart';

/// Ten words.
const _line = 'Wait for me at the north gate, I need two';

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> _wait(int milliseconds) =>
    Future.delayed(Duration(milliseconds: milliseconds));

Int16List _tone(int seconds) => Int16List.fromList([
  for (var i = 0; i < soundRate * seconds; i++)
    (sin(2 * pi * 440 * i / soundRate) * 3000).round(),
]);

class _Person {
  _Person(this.server);

  final TestPerson server;
  final app = LiveKitCallService();
  late final talk = TypeToTalk(
    calls: app,
    settings: Settings(FakeSettingsStore()),
    maker: SpeechMaker.forThisSystem(),
    player: null,
    speakerId: () => null,
  );

  CallState get state => app.state.value;

  bool get isReady =>
      state.phase == CallPhase.inCall &&
      state.isPrivate &&
      state.people.length == 2;

  CallPerson see(_Person other) =>
      state.people.firstWhere((person) => person.userId == other.server.id);

  void say(String text) => talk
    ..draft = text
    ..say();

  /// How much sound of [speaker] has arrived here on a track.
  Future<double> energy(_Person speaker, {required bool sound}) async {
    for (final person in app.room!.remoteParticipants.values) {
      if (!person.identity.startsWith(speaker.server.id)) continue;
      for (final track in person.audioTrackPublications) {
        if ((track.name == SoundSender.trackName) != sound) continue;
        for (final report in await track.track?.receiver?.getStats() ?? []) {
          if (report.type == 'inbound-rtp') {
            return ((report.values['totalAudioEnergy'] as num?) ?? 0)
                .toDouble();
          }
        }
      }
    }
    return 0;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<_Person> people;

  /// Two people who are muted from the start, so nothing but lines and sounds is ever sent.
  Future<List<_Person>> two() async {
    call = await TestCall.create();
    people = [];
    for (var count = 0; count < 2; count++) {
      final person = _Person(await call.person());
      people.add(person);
      await person.app.join(await person.server.access(), isMuted: true);
    }
    await _until(
      'two are in the call',
      () => people.every((one) => one.isReady),
    );
    return people;
  }

  tearDown(() async {
    for (final person in people) {
      person.talk.dispose();
      await person.app.leave();
      await person.server.disconnect();
    }
  });

  testWidgets('ten typed words are heard within 2 seconds, while muted', (
    _,
  ) async {
    expect(_line.split(' '), hasLength(10));
    final [typist, listener] = await two();
    final microphone = await listener.energy(typist, sound: false);
    for (final which in ['First', 'Second']) {
      final before = await listener.energy(typist, sound: true);
      final watch = Stopwatch()..start();
      typist.say(_line);
      // Much more than the silence between lines, and much less than a word.
      while (await listener.energy(typist, sound: true) < before + 1e-5) {
        if (watch.elapsed > const Duration(seconds: 10)) fail('Nothing came');
        await _wait(10);
      }
      watch.stop();
      // ignore: avoid_print
      print('$which line heard after ${watch.elapsedMilliseconds} ms');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      await _until('it shows', () => listener.see(typist).isReadingOut);
      final seen = listener.see(typist);
      expect(
        (listener.state.isPrivate, seen.isMuted, seen.isTalking),
        (true, true, false),
      );
      expect(typist.see(typist).isReadingOut, isTrue);
      expect(typist.state.isMuted, isTrue);
      await _until('it ends', () => typist.talk.reading == null);
      await _until('it ends', () => !listener.see(typist).isReadingOut);
    }
    expect(typist.talk.problem, isNull);
    // Nothing of the microphone came along.
    expect(
      await listener.energy(typist, sound: false) - microphone,
      lessThan(1e-6),
    );
  });

  testWidgets('a line is as loud as the person, whatever sounds are', (
    _,
  ) async {
    final [typist, listener] = await two();
    await listener.app.setSoundboardVolume(0);
    await typist.app.playSound(_tone(3));
    await _until('it shows', () => listener.see(typist).isPlayingSound);
    expect(listener.see(typist).isReadingOut, isFalse);
    await _wait(500);
    var before = await listener.energy(typist, sound: true);
    await _wait(500);
    expect(await listener.energy(typist, sound: true) - before, lessThan(1e-6));

    // It waits for the sound, and never plays over it.
    typist.say('$_line. $_line. $_line.');
    await _wait(300);
    expect(typist.app.sentSound, SentSound.board);
    await _until('it shows', () => listener.see(typist).isReadingOut);
    await _wait(1000);
    // The track is a new one, so it starts from nothing.
    expect(await listener.energy(typist, sound: true), greaterThan(1e-4));

    await listener.app.setVolume(listener.see(typist), 0);
    await _wait(1000);
    before = await listener.energy(typist, sound: true);
    await _wait(500);
    expect(await listener.energy(typist, sound: true) - before, lessThan(1e-6));
    expect(listener.see(typist).isTalking, isFalse);
    expect(typist.talk.reading, isNotNull);
  });

  testWidgets('a moderator stops a line and those that wait', (_) async {
    final [typist, listener] = await two();
    typist
      ..say(_line)
      ..say(_line);
    await _until('it shows', () => listener.see(typist).isReadingOut);
    await call.moderate('PUT', typist.server.id, 'mute');
    await _until('it ends', () => !listener.see(typist).isPlayingSound);
    await _until('it stops', () => typist.talk.reading == null);
    expect(typist.talk.waiting, isEmpty);
    expect(typist.app.sentSound, isNull);
    typist.say(_line);
    expect(typist.talk.reading, isNull);
    await call.moderate('DELETE', typist.server.id, 'mute');
    await _until('the mute is over', () => typist.state.maySpeak);
    typist.talk.say();
    await _until('it shows', () => listener.see(typist).isReadingOut);
    expect(typist.state.isMuted, isTrue);
  });
}
