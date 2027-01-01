// The private room in which someone hears themselves back, with real sound: a real Null9
// server, a real media server, and the call around it. The README says how to run it.
// Nothing else may play on this machine meanwhile.
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/call_room.dart';
import 'package:null9/call/check_room.dart';
import 'package:null9/call/incoming_tracks.dart';
import 'package:null9/call/livekit_check_room.dart';
import 'package:null9/call/microphone_use.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call_check/findings.dart';
import 'package:null9/call_check/sound_check.dart';
import 'package:null9/sounds/sound_player.dart';

import 'talkers.dart';
import 'test_server.dart';
import 'tones.dart';
import 'two_microphones.dart';
import 'watch_person.dart';

/// How much of [sound] is a tone of [hertz].
double toneIn(Int16List sound, int hertz) {
  var x = 0.0, y = 0.0;
  for (var i = 0; i < sound.length; i++) {
    final angle = 2 * pi * hertz * i / 48000;
    x += sound[i] * cos(angle);
    y += sound[i] * sin(angle);
  }
  return sound.isEmpty ? 0 : 2 * sqrt(x * x + y * y) / sound.length;
}

/// Set it while the machine throws away some of what goes to the media server.
final _isLossy = Platform.environment['NULL9_TEST_LOSS'] != null;

/// The other tests listen to what comes back.
class _NoPlayer implements SoundPlayer {
  @override
  Future<void> play(Int16List samples, {String? speakerId}) async {}

  @override
  SoundPlayback start(
    Int16List samples, {
    required String name,
    String? speakerId,
  }) => _Played();
}

class _Played implements SoundPlayback {
  @override
  Future<bool> get done async => true;

  @override
  void stop() {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<WatchPerson> people;

  setUp(() async {
    call = await TestCall.create();
    people = [];
    await addMicrophoneInRoom('Null9TestVoice');
    await play('Null9TestVoiceRoom', left: 440, right: 440, isOwn: true);
    await chooseForSystem('Null9TestVoice');
    await addSpeaker('Null9TestSpeaker');
    await chooseSpeaker('Null9TestSpeaker');
  });
  tearDown(() async {
    for (final person in people) {
      await person.service.leave();
      person.session.dispose();
    }
  });

  Future<WatchPerson> person() async {
    final one = await WatchPerson.start(await call.person());
    await one.service.setNoiseSuppression(NoiseSuppression.off);
    people.add(one);
    return one;
  }

  testWidgets('hears a sentence back, and nobody else does', (tester) async {
    final ann = await person();
    final ben = await person();
    for (final one in [ann, ben]) {
      await one.join(call.channel);
      await until(
        'they are in the call',
        () => one.service.state.value.isPrivate,
        () => '${one.service.state.value.notice} ${one.session.callNotice}',
      );
    }
    await until(
      'ben hears ann',
      () => ben.service.state.value.people.any(
        (one) => !one.isMe && one.isEncrypted,
      ),
      () =>
          '${ann.service.state.value.people} ${ann.service.state.value.isMuted}',
    );

    final pause = ann.service.check.pause(onUnmute: () {})!;
    expect(ann.service.state.value.isMuted, isTrue);
    final place = await ann.session.api.startSoundCheck();
    final room = LiveKitCheckRoom(ann.service.check);
    await room.open(place);
    final said = await room.record(const Duration(seconds: 6), onLevel: (_) {});
    debugPrint(
      'back: ${said.sound.length / 48000} s, ${toneIn(said.sound, 440)}, '
      'loudest ${loudestOf(said.levels)}, sent ${room.way?.sent.lost} '
      '${room.way?.sent.jitter}, received ${room.way?.received.lost}, '
      'ping ${room.way?.ping}',
    );
    expect(said.sound.length / 48000, greaterThan(5));
    expect(toneIn(said.sound, 440), greaterThan(500));
    expect(room.way?.sent.lost, lessThan(0.02));
    expect(room.way?.received.lost, lessThan(0.02));
    expect(room.way?.ping, isNotNull);
    expect(
      ben.service.state.value.people.where((one) => !one.isMe).single.isMuted,
      isTrue,
    );
    await room.close();
    await ann.session.api.endSoundCheck();
    await pause.end(opensAgain: true);
    expect(ann.service.state.value.isMuted, isFalse);
    await until(
      'ben hears ann again',
      () => ben.service.state.value.people.any(
        (one) => !one.isMe && !one.isMuted && one.isEncrypted,
      ),
    );
  });

  /// A whole check as the window does it, without a call.
  Future<Findings> check() async {
    final ann = await person();
    final check = SoundCheck(
      voice: ann.session.voice,
      api: ann.session.api,
      makeRoom: ann.service.check.makeRoom,
      player: _NoPlayer(),
      isMutedByModerator: () => false,
      network: () async => null,
    );
    addTearDown(check.dispose);
    unawaited(check.start());
    await until('it asks', () => check.step == CheckStep.asking);
    check.answer(Heard.well);
    debugPrint(
      check.findings.copied(at: DateTime.now(), system: '-', version: '-'),
    );
    return check.findings;
  }

  testWidgets('finds nothing wrong on a good connection', (tester) async {
    expect((await check()).troubles, isEmpty);
  }, skip: _isLossy);

  for (final (what, height, troubles) in [
    ('a microphone that is set too loud', 30.0, [Trouble.distorted]),
    ('a loud voice', 0.8, <Trouble>[]),
  ]) {
    testWidgets('tells how $what is', (tester) async {
      await addTalker('Null9TestTalker', height);
      await chooseForSystem('Null9TestTalker');
      expect((await check()).troubles, troubles);
      // Also where the sentence stays on this device.
      final room = people.single.service.check.makeRoom();
      await room.open(null);
      final said = await room.record(SoundCheck.sentence, onLevel: (_) {});
      await room.close();
      expect(said.isDistorted, troubles.isNotEmpty);
      expect(MicrophoneUse.trouble.heard, isNotNull);
    }, skip: _isLossy);
  }

  testWidgets('says that packets get lost', (tester) async {
    final found = await check();
    expect(found.troubles, contains(Trouble.lost));
    expect(found.first.title, startsWith('Your connection loses '));
  }, skip: !_isLossy);

  testWidgets('plays the voice back from this device without a room', (
    tester,
  ) async {
    final ann = await person();
    final room = ann.service.check.makeRoom();
    await room.open(null);
    final said = await room.record(const Duration(seconds: 3), onLevel: (_) {});
    await room.close();
    expect(toneIn(said.sound, 440), greaterThan(500));
    expect(room.way, isNull);
  }, skip: _isLossy);

  testWidgets('stops at once when someone else gets in', (tester) async {
    final ann = await person();
    // The room of a check takes only two. So this uses that of a call, where a server that
    // lies could let in more.
    final others = [for (var i = 0; i < 2; i++) await call.person()];
    others.add(await call.person());
    final [mine, hearing, stranger] = [
      for (final one in others)
        await ask('POST', '/channels/${call.channel}/call', token: one.token)
            as Map,
    ];
    final room = LiveKitCheckRoom(ann.service.check);
    await room.open(
      CheckPlace(
        server: mine['url'] as String,
        sendToken: mine['token'] as String,
        hearToken: hearing['token'] as String,
      ),
    );
    final sent = room
        .rooms
        .first
        .localParticipant!
        .audioTrackPublications
        .single
        .track!
        .mediaStreamTrack;
    final recording = room.record(const Duration(seconds: 20), onLevel: (_) {});
    final failed = expectLater(
      recording,
      throwsA(
        isA<CheckRoomException>().having(
          (error) => error.failure,
          'failure',
          CheckFailure.notPrivate,
        ),
      ),
    );
    expect(sent.enabled, isTrue);
    final encryption = await CallEncryption.withTestKey('another key');
    final listener = callRoom(
      const RoomOptions(),
      CallConnections(decrypt: encryption.decrypt, encrypt: encryption.encrypt),
    );
    await listener.connect(
      stranger['url'] as String,
      stranger['token'] as String,
      connectOptions: callConnection,
    );
    await failed;
    expect(sent.enabled, isFalse);
    await room.close();
    await listener.dispose();
  });
}
