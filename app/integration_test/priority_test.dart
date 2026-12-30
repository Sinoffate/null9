// Runs real calls with a priority speaker in them. It needs the servers that the README
// describes for whisper_test, and a microphone in which someone talks all the time.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/whisper_agreement.dart';
import 'package:null9/call/whispers.dart';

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

  /// The energy of what this person's app has played of [speaker].
  Future<double> _energyOf(_Person speaker, {required bool whispers}) async {
    var energy = 0.0;
    for (final person in app.room!.remoteParticipants.values) {
      if (!person.identity.startsWith(speaker.id)) continue;
      for (final track in person.audioTrackPublications) {
        if (Whisper.isName(track.name) != whispers) continue;
        for (final report in await track.track?.receiver?.getStats() ?? []) {
          if (report.type != 'inbound-rtp') continue;
          energy += report.values['totalAudioEnergy'] as num? ?? 0;
        }
      }
    }
    return energy;
  }

  /// How loud [speaker] is next to [other], who has the same microphone. 1 is as loud.
  /// Energy goes with the square of the volume.
  Future<double> compare(
    _Person speaker,
    _Person other, {
    bool isWhisper = false,
  }) async {
    Future<List<double>> now() => Future.wait([
      _energyOf(speaker, whispers: isWhisper),
      _energyOf(other, whispers: false),
    ]);
    final before = await now();
    // The one arrives a little later than the other. In less time, a pause in the speech
    // that only one of them reached counts for too much.
    await _wait(8000);
    final after = await now();
    return (after[0] - before[0]) / (after[1] - before[1]);
  }
}

Matcher _volume(double volume) => closeTo(volume * volume, 0.25 * volume);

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

  Future<List<_Person>> three() async {
    for (var count = 0; count < 3; count++) {
      final person = _Person(await call.person());
      people.add(person);
      await person.app.join(await person.server.access());
    }
    await _until(
      'three hear each other',
      () => people.every((one) => one.hears(2)),
    );
    return people;
  }

  testWidgets('others are quieter while the priority speaker talks', (_) async {
    final [listener, leader, other] = await three();
    expect(await listener.compare(other, leader), _volume(1));
    await leader.app.setMuted(true);
    await listener.app.setPrioritySpeakers({leader.id}, others: 0.4);
    await _wait(1500);
    expect(listener.state.isPriorityHeard, isFalse);

    await leader.app.setMuted(false);
    await _until('it is noticed', () => listener.state.isPriorityHeard);
    await _wait(500);
    expect(await listener.compare(other, leader), _volume(0.4));
    // They still show as talking, and their own volume is what it was.
    expect(listener.see(other).isTalking, isTrue);
    expect(listener.see(other).volume, 1);
    // Someone who has not asked for it hears no change.
    expect(leader.state.isPriorityHeard, isFalse);

    // A volume that the person chose counts too, and comes back.
    await listener.app.setVolume(listener.see(other), 0.5);
    await _wait(500);
    expect(await listener.compare(other, leader), _volume(0.2));
    await listener.app.setPrioritySpeakers({leader.id}, others: 1);
    expect(listener.state.isPriorityHeard, isFalse);
    await _wait(1000);
    expect(await listener.compare(other, leader), _volume(0.5));
    await listener.app.setVolume(listener.see(other), 1);

    // Leaders do not make each other quieter.
    await listener.app.setPrioritySpeakers({leader.id, other.id}, others: 0.4);
    await _until('it is noticed', () => listener.state.isPriorityHeard);
    await _wait(1000);
    expect(await listener.compare(other, leader), _volume(1));
  });

  testWidgets('it ends with a mute, a moderator, deafening and silence', (
    _,
  ) async {
    final [listener, leader, _] = await three();
    Future<void> isOn({required bool isOn}) => _until(
      'it is ${isOn ? 'on' : 'off'}',
      () => listener.state.isPriorityHeard == isOn,
    );
    await listener.app.setPrioritySpeakers({leader.id}, others: 0.4);
    await isOn(isOn: true);
    await leader.app.setMuted(true);
    await isOn(isOn: false);
    await leader.app.setMuted(false);
    await isOn(isOn: true);

    await listener.app.setDeafened(true);
    await isOn(isOn: false);
    await _wait(1000);
    expect(listener.state.isPriorityHeard, isFalse);
    await listener.app.setDeafened(false);
    await isOn(isOn: true);

    // Someone whom the listener silenced does not make anyone quieter.
    await listener.app.setVolume(listener.see(leader), 0);
    await isOn(isOn: false);
    await listener.app.setVolume(listener.see(leader), 1);
    await isOn(isOn: true);

    await call.moderate('PUT', leader.id, 'mute');
    await isOn(isOn: false);
    await call.moderate('DELETE', leader.id, 'mute');
    await _wait(1500);
    expect(listener.state.isPriorityHeard, isFalse);
    await leader.app.setMuted(false);
    await isOn(isOn: true);

    await leader.app.leave();
    await isOn(isOn: false);
  });

  testWidgets('whispers have nothing to do with it', (_) async {
    final [listener, leader, other] = await three();
    await listener.app.setPrioritySpeakers({leader.id}, others: 0.1);
    await other.app.setWhisperTargets([
      WhisperTarget(
        keyId: 'k',
        channelId: other.server.channelId,
        people: {listener.id},
      ),
    ]);
    await _until(
      'the whisper is ready',
      () =>
          other.state.whispers.sent.isNotEmpty &&
          other.state.whispers.sent.every((one) => one.isReady),
    );
    await other.app.startWhisper('k');
    await _until('it is noticed', () => listener.state.isPriorityHeard);
    await _wait(1000);
    // It would be near 0.01 if the whisper were quieter. The two are not the same track, so
    // they differ a little.
    expect(
      await listener.compare(other, leader, isWhisper: true),
      inInclusiveRange(0.5, 2),
    );
    await other.app.stopWhisper();

    // A priority speaker who whispers does not make anyone quieter.
    await listener.app.setPrioritySpeakers({other.id}, others: 0.1);
    await other.app.startWhisper('k');
    await _wait(2000);
    expect(listener.state.whispers.toMe.single.isTalking, isTrue);
    expect(listener.state.isPriorityHeard, isFalse);
    await other.app.stopWhisper();
  });
}
