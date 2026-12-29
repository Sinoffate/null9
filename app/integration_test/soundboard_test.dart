// Runs real calls in which people play sounds. It needs the servers that the README
// describes for whisper_test, and a microphone in which someone talks all the time.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/sound_sender.dart';
import 'package:soundboard/soundboard.dart';

import 'test_server.dart';

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> _wait(int milliseconds) =>
    Future.delayed(Duration(milliseconds: milliseconds));

const _height = 0.1;

Int16List _tone(int seconds) => Int16List.fromList([
  for (var i = 0; i < soundRate * seconds; i++)
    (sin(2 * pi * 440 * i / soundRate) * _height * 32767).round(),
]);

/// Everyone here is in one app, which has one soundboard. So only one of them can play
/// sounds in each test.
class _Person {
  _Person(this.server);

  final TestPerson server;
  final app = LiveKitCallService();

  String get id => server.id;
  CallState get state => app.state.value;

  bool hears(int others) =>
      state.phase == CallPhase.inCall &&
      state.isPrivate &&
      state.people.length == others + 1 &&
      state.people.every((person) => person.isEncrypted);

  CallPerson see(_Person other) =>
      state.people.firstWhere((person) => person.userId == other.id);

  /// What this person's app received on a track of [speaker], or null without one.
  Future<Map<dynamic, dynamic>?> received(
    _Person speaker, {
    required bool sound,
  }) async {
    for (final person in app.room!.remoteParticipants.values) {
      if (!person.identity.startsWith(speaker.id)) continue;
      for (final track in person.audioTrackPublications) {
        if ((track.name == SoundSender.trackName) != sound) continue;
        for (final report in await track.track?.receiver?.getStats() ?? []) {
          if (report.type == 'inbound-rtp') return report.values;
        }
      }
    }
    return null;
  }

  /// How high the sound of [speaker] goes for a while, where 1 is the highest.
  Future<double> loudness(
    _Person speaker, {
    required bool sound,
    int seconds = 1,
  }) async {
    Future<double> energy() async =>
        ((await received(speaker, sound: sound))?['totalAudioEnergy'] as num? ??
                0)
            .toDouble();
    final before = await energy();
    final time = Stopwatch()..start();
    await _wait(seconds * 1000);
    return sqrt((await energy() - before) / time.elapsedMilliseconds * 1000);
  }

  Iterable<LocalTrackPublication> get soundTracks => app
      .room!
      .localParticipant!
      .audioTrackPublications
      .where((track) => track.name == SoundSender.trackName);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<_Person> people;
  setUp(() async {
    call = await TestCall.create();
    people = [];
  });
  tearDown(() async {
    await Future.wait([for (final person in people) person.app.leave()]);
    for (final person in people) {
      await person.server.disconnect();
    }
  });

  Future<List<_Person>> two({bool isMuted = false}) async {
    for (var count = 0; count < 2; count++) {
      final person = _Person(await call.person());
      people.add(person);
      await person.app.join(await person.server.access(), isMuted: isMuted);
    }
    await _until(
      'two hear each other',
      () => people.every((one) => one.hears(1)),
    );
    return people;
  }

  testWidgets('others hear a sound, and nothing of the closed microphone', (
    _,
  ) async {
    final [player, listener] = await two();
    await player.app.setMuted(true);
    await _wait(1000);
    final watch = Stopwatch()..start();
    await player.app.playSound(_tone(4));
    await _until('it shows', () => listener.see(player).isPlayingSound);
    debugPrintTime('First sound shown', watch);
    expect(player.see(player).isPlayingSound, isTrue);
    expect(player.app.soundPosition, isNotNull);
    expect(player.state.isMuted, isTrue);
    expect(listener.see(player).isMuted, isTrue);
    expect(listener.see(player).isTalking, isFalse);
    await _wait(300);
    expect(
      await listener.loudness(player, sound: true),
      closeTo(_height, 0.01),
    );
    expect(await listener.loudness(player, sound: false), lessThan(0.001));
    await _until('it ends', () => !listener.see(player).isPlayingSound);
    await _until('it ends', () => player.app.soundPosition == null);

    // Nothing of the microphone comes along later either, and then nothing is sent.
    expect(await listener.loudness(player, sound: true), lessThan(0.001));
    await _wait(5000);
    final before = (await listener.received(player, sound: true))!;
    await _wait(1000);
    final after = (await listener.received(player, sound: true))!;
    expect(after['packetsReceived'], before['packetsReceived']);

    watch.reset();
    await player.app.playSound(_tone(1));
    await _until('it shows again', () => listener.see(player).isPlayingSound);
    debugPrintTime('Second sound shown', watch);
    expect(player.soundTracks.length, 1);

    // The sizes of packets don't tell which sound it is.
    await _wait(3000);
    final last = (await listener.received(player, sound: true))!;
    num change(String name) => (last[name] as num) - (after[name] as num);
    expect(change('packetsReceived'), greaterThan(150));
    expect(change('bytesReceived') % change('packetsReceived'), 0);
  });

  testWidgets('a sound changes nothing about the voice', (_) async {
    final [player, listener] = await two();
    Future<({double loudness, double delay})> voice() async {
      final before = (await listener.received(player, sound: false))!;
      // Longer than most pauses in what is said.
      final loudness = await listener.loudness(
        player,
        sound: false,
        seconds: 5,
      );
      final after = (await listener.received(player, sound: false))!;
      num change(String name) => (after[name] as num) - (before[name] as num);
      return (
        loudness: loudness,
        delay:
            1000 *
            change('jitterBufferDelay') /
            change('jitterBufferEmittedCount'),
      );
    }

    await _wait(3000);
    // The microphone here hears the speakers, and taking that echo out would make the voice
    // quieter.
    await listener.app.setSoundboardVolume(0);
    final before = await voice();
    await player.app.playSound(_tone(7));
    await _wait(500);
    final during = await voice();
    // ignore: avoid_print
    print('Voice before a sound: $before, and during one: $during');
    expect(listener.see(player).isTalking, isTrue);
    expect(listener.see(player).isPlayingSound, isTrue);
    expect(during.loudness, greaterThan(before.loudness / 2));
    expect(during.loudness, lessThan(before.loudness * 2));
    expect(during.delay, lessThan(before.delay + 15));
    await player.app.stopSound();
    // A soundboard that sends nothing leaves nothing to check.
    await player.app.setNoiseSuppression(NoiseSuppression.off);
    await _wait(1000);
    expect(people.every((one) => one.hears(1)), isTrue);
  });

  testWidgets('listeners turn soundboards down, apart from the voice', (
    _,
  ) async {
    final [player, listener] = await two();
    await listener.app.setSoundboardVolume(0.5);
    await player.app.playSound(_tone(8));
    await _until('it shows', () => listener.see(player).isPlayingSound);
    await _wait(500);
    expect(
      await listener.loudness(player, sound: true),
      closeTo(_height / 2, 0.01),
    );
    // How loud the person is counts too.
    await listener.app.setVolume(listener.see(player), 0.5);
    await _wait(300);
    expect(
      await listener.loudness(player, sound: true),
      closeTo(_height / 4, 0.01),
    );
    await listener.app.setSoundboardVolume(0);
    await _wait(1000);
    expect(await listener.loudness(player, sound: true), lessThan(0.001));
    expect(await listener.loudness(player, sound: false), greaterThan(0.01));
  });

  testWidgets('a new sound takes the place of the last, and stopping ends it', (
    _,
  ) async {
    final [player, listener] = await two();
    // The first is still waiting for its track.
    final first = player.app.playSound(_tone(15));
    await player.app.playSound(_tone(1));
    await first;
    await _until('it shows', () => listener.see(player).isPlayingSound);
    await _until('it ends', () => player.app.soundPosition == null);
    await player.app.playSound(_tone(15));
    await _wait(500);
    await player.app.stopSound();
    await _until('it ends', () => !listener.see(player).isPlayingSound);
    expect(player.app.soundPosition, isNull);
    // Stopping counts too while a sound waits.
    final late = player.app.playSound(_tone(15));
    await player.app.stopSound();
    await late;
    await _wait(500);
    expect(player.app.soundPosition, isNull);
  });

  testWidgets('a moderator stops a sound, and no other can start', (_) async {
    final [player, listener] = await two();
    await player.app.playSound(_tone(15));
    await _until('it shows', () => listener.see(player).isPlayingSound);
    await call.moderate('PUT', player.id, 'mute');
    await _until('it ends', () => !listener.see(player).isPlayingSound);
    await _until('it stops', () => player.app.soundPosition == null);
    expect(player.soundTracks, isEmpty);
    await expectLater(
      player.app.playSound(_tone(1)),
      throwsA(isA<CallException>()),
    );
    await call.moderate('DELETE', player.id, 'mute');
    await _until('the mute is over', () => player.state.maySpeak);
    await player.app.playSound(_tone(2));
    await _until('it shows', () => listener.see(player).isPlayingSound);
    expect(player.state.isMuted, isTrue);
  });

  testWidgets('sounds go on with other noise removal', (_) async {
    final [player, listener] = await two();
    await player.app.playSound(_tone(1));
    await _until('it shows', () => listener.see(player).isPlayingSound);
    for (final choice in [
      NoiseSuppression.off,
      NoiseSuppression.builtIn,
      NoiseSuppression.strong,
    ]) {
      await player.app.setNoiseSuppression(choice);
      await _wait(500);
      await player.app.playSound(_tone(2));
      await _until('it shows', () => listener.see(player).isPlayingSound);
      expect(player.soundTracks.length, 1);
      expect(
        await listener.loudness(player, sound: true),
        closeTo(_height, 0.02),
      );
    }
  });

  testWidgets('sounds come back after the connection was rebuilt', (_) async {
    final [player, listener] = await two();
    await player.app.playSound(_tone(15));
    await _until('it shows', () => listener.see(player).isPlayingSound);
    await player.app.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'it reconnects',
      () => player.state.phase == CallPhase.reconnecting,
    );
    await _until('all is back', () => people.every((one) => one.hears(1)));
    await player.app.playSound(_tone(3));
    await _until('it shows', () => listener.see(player).isPlayingSound);
    await _wait(300);
    expect(
      await listener.loudness(player, sound: true),
      closeTo(_height, 0.01),
    );
  });

  testWidgets('leaving stops a sound at once', (_) async {
    final [player, listener] = await two();
    await player.app.playSound(_tone(15));
    await _until('it shows', () => listener.see(player).isPlayingSound);
    await player.app.leave();
    expect(const SoundboardOutput().position, isNull);
    await expectLater(
      player.app.playSound(_tone(1)),
      throwsA(isA<CallException>()),
    );
  });
}

// ignore: avoid_print
void debugPrintTime(String what, Stopwatch watch) =>
    // ignore: avoid_print
    print('$what after ${watch.elapsedMilliseconds} ms');
