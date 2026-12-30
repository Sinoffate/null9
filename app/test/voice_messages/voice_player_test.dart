import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/voice_messages/voice_player.dart';
import 'package:voice_messages/voice_messages.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';
import 'fake_output.dart';

void main() {
  late FakeCallService calls;
  late FakeOutput output;
  late Settings settings;
  late VoicePlayer player;
  late VoiceMessage message;

  VoicePlayer newPlayer() => VoicePlayer(
    calls: calls,
    speakerId: () => 'Headphones',
    settings: settings,
    output: output,
  );

  setUp(() async {
    calls = FakeCallService();
    output = FakeOutput();
    settings = Settings(FakeSettingsStore());
    player = newPlayer();
    addTearDown(() => player.dispose());
    final recording = VoiceRecording()..add(Uint8List(voiceRate * 2 * 20));
    message = (await VoiceMessage.read(recording.finish()!))!;
  });

  test('plays one at a time, on the chosen speaker', () async {
    final first = player.play('a', message);
    await pumpEventQueue();
    expect(player.playing, 'a');
    expect(output.last.speakerId, 'Headphones');
    output.last.heard = 5000;
    final second = player.play('b', message);
    expect(output.last.isOver, isTrue);
    expect(await first, isTrue);
    await pumpEventQueue();
    expect(player.playing, 'b');
    expect(player.placeOf('a'), 5000);
    output.last.end();
    expect(await second, isTrue);
    expect(player.playing, isNull);
  });

  test('goes on where it was left, and starts over after its end', () async {
    player.play('a', message).ignore();
    await pumpEventQueue();
    output.last.heard = 5000;
    player.pause();
    player.play('a', message).ignore();
    await pumpEventQueue();
    expect(output.last.from, 5000);
    output.last.heard = 100;
    expect(player.placeOf('a'), 5100);
    output.last.end();
    await pumpEventQueue();
    expect(player.placeOf('a'), 0);
  });

  test('jumps, now or once it plays', () async {
    await player.jump('a', message, 7000);
    expect(output.started, isEmpty);
    expect(player.placeOf('a'), 7000);
    player.play('a', message).ignore();
    await pumpEventQueue();
    expect(output.last.from, 7000);
    player.jump('a', message, 90).ignore();
    await pumpEventQueue();
    expect(output.started, hasLength(2));
    expect(output.last.from, 90);
  });

  test('changes its speed at once, and remembers it', () async {
    player.play('a', message).ignore();
    await pumpEventQueue();
    output.last.heard = 300;
    player.changeSpeed().ignore();
    await pumpEventQueue();
    expect((output.last.from, output.last.speed), (300, 1.5));
    player.pause();
    await player.changeSpeed();
    expect(output.started, hasLength(2), reason: 'nothing plays by itself');
    final saved = newPlayer();
    addTearDown(saved.dispose);
    expect(saved.speed, 2);
    await player.changeSpeed();
    expect(player.speed, 1);
  });

  test('stops when a call begins', () async {
    player.play('a', message).ignore();
    await pumpEventQueue();
    calls.state.value = const CallState(phase: CallPhase.joining);
    expect(player.playing, isNull);
    expect(output.last.isOver, isTrue);
    // The person may still want to hear one.
    player.play('a', message).ignore();
    await pumpEventQueue();
    calls.state.value = const CallState(phase: CallPhase.inCall);
    expect(player.playing, 'a');
  });

  test('says when there is no sound', () async {
    final playing = player.play('a', message);
    await pumpEventQueue();
    output.last.end(isWhole: false);
    expect(await playing, isFalse);
    output.isBroken = true;
    expect(await player.play('a', message), isFalse);
    expect(player.playing, isNull);
  });
}
