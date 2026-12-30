// Real calls in which the noise remover rests. See ../README.md.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/microphone_use.dart';
// ignore: implementation_imports
import 'package:livekit_client/src/audio/audio_frame_capture.dart';
import 'package:voice_cleaner/voice_cleaner.dart';

import 'two_microphones.dart';

CallAccess _access(String person) => CallAccess.parse(
  server: Platform.environment['NULL9_TEST_SERVER'] ?? '',
  token: Platform.environment['NULL9_TEST_TOKEN_$person'] ?? '',
  testKey: 'integration test key',
);

const _rate = 48000;
const _microphone = 'Null9TestVoice';
const _room = '${_microphone}Room';

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Three syllables like those of a voice. The noise remover takes a steady sound away.
final _word = () {
  final sound = Int16List(_rate);
  var turn = 0.0;
  for (var i = 0; i < sound.length; i++) {
    final seconds = i / _rate;
    turn += 2 * pi * (150 + 30 * sin(2 * pi * seconds * 1.5)) / _rate;
    var now = 0.0;
    for (var tone = 1; tone <= 25; tone++) {
      now += sin(tone * turn) / tone;
    }
    sound[i] = (5000 * now * pow(sin(pi * seconds * 3), 2)).round();
  }
  return sound;
}();

/// Plays what is said in the room of a microphone, and the quiet noise of that room.
class _Mouth {
  _Mouth._(this._player);

  final Process _player;

  static Future<_Mouth> openIn(String room) async {
    final random = Random(1);
    final noise = await _play(room);
    final second = Int16List.fromList([
      for (var i = 0; i < _rate; i++) random.nextInt(61) - 30,
    ]);
    unawaited(_repeat(noise, second));
    return _Mouth._(await _play(room));
  }

  void say() => _player.stdin.add(_word.buffer.asUint8List());

  void sayAgainAndAgain() => unawaited(_repeat(_player, _word));

  static Future<Process> _play(String room) async {
    final player = await Process.start('pacat', [
      '--device=$room',
      '--rate=$_rate',
      '--channels=1',
      '--format=s16le',
      '--latency-msec=20',
    ]);
    player.stdin.done.ignore();
    addTearDown(player.kill);
    return player;
  }

  static Future<void> _repeat(Process player, Int16List sound) async {
    var isOver = false;
    addTearDown(() => isOver = true);
    try {
      while (!isOver) {
        player.stdin.add(sound.buffer.asUint8List());
        await player.stdin.flush();
      }
    } on Object {
      // The test is over.
    }
  }
}

/// What someone hears of the other one, as the loudness of every 10 ms.
class _Ear {
  final pieces = <double>[];
  final _capture = createAudioFrameCapture();

  static Future<_Ear> of(LiveKitCallService person) async {
    final ear = _Ear();
    final track = person
        .room!
        .remoteParticipants
        .values
        .single
        .audioTrackPublications
        .single
        .track!;
    ear._capture.frameStream.listen((piece) {
      final data = Uint8List.fromList(piece.data).buffer.asInt16List();
      final sum = data.fold(0.0, (sum, one) => sum + one * one);
      ear.pieces.add(sqrt(sum / data.length));
    });
    final isStarted = await ear._capture.start(
      track: track.mediaStreamTrack,
      rendererId: 'ear${DateTime.now().microsecondsSinceEpoch}',
      sampleRate: _rate,
      channels: 1,
      format: AudioFormat.Int16,
    );
    expect(isStarted, isTrue);
    addTearDown(ear._capture.stop);
    return ear;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late LiveKitCallService a;
  late LiveKitCallService b;
  setUp(() {
    a = LiveKitCallService();
    b = LiveKitCallService();
  });
  tearDown(() async {
    await a.leave();
    await b.leave();
  });

  /// Everything here shares one noise remover, so b keeps their microphone closed.
  Future<_Ear> join({required bool isOpen}) async {
    await addMicrophoneInRoom(_microphone);
    await chooseForSystem(_microphone);
    await b.join(_access('B'), microphoneOpen: false, isMuted: true);
    await a.join(_access('A'), microphoneOpen: isOpen);
    CallPerson? heard() =>
        b.state.value.people.where((person) => !person.isMe).firstOrNull;
    await _until('b hears a', () => heard()?.isEncrypted ?? false);
    await _until(
      'the noise remover runs',
      () => a.noiseRemoval.cleaner.status == CleanerStatus.cleaning,
    );
    return _Ear.of(b);
  }

  const rested = Duration(seconds: 4);

  testWidgets('a closed or muted microphone sends nothing, however loud', (
    _,
  ) async {
    final ear = await join(isOpen: false);
    (await _Mouth.openIn(_room)).sayAgainAndAgain();
    await Future<void>.delayed(const Duration(seconds: 2));
    ear.pieces.clear();
    await Future<void>.delayed(rested);
    expect(ear.pieces.length, greaterThan(200));
    expect(ear.pieces.reduce(max), 0, reason: 'closed');

    // What opens the microphone listens on, but hears nothing while muted.
    var loudest = 0.0;
    a.voiceLevel.listen((level) => loudest = max(loudest, level));
    await _until('a voice can open the microphone', () => loudest > 0.01);
    await a.setMuted(true);
    await a.setMicrophoneOpen(true);
    await Future<void>.delayed(MicrophoneUse.delay * 1.5);
    loudest = 0;
    ear.pieces.clear();
    await Future<void>.delayed(rested);
    expect(loudest, 0, reason: 'the noise remover rests');
    expect(ear.pieces.reduce(max), 0, reason: 'muted');

    ear.pieces.clear();
    await a.setMuted(false);
    await _until('b hears a', () => ear.pieces.any((one) => one > 100));
    expect(loudest, greaterThan(0.01));
  });

  for (final (what, setOpen) in <(String, Future<void> Function(bool))>[
    ('unmuting', (isOpen) => a.setMuted(!isOpen)),
    ('pressing the talk key', (isOpen) => a.setMicrophoneOpen(isOpen)),
  ]) {
    testWidgets('the first word after $what arrives in full', (_) async {
      final ear = await join(isOpen: true);
      final mouth = await _Mouth.openIn(_room);

      /// Opens the microphone, and says a word at the same moment. Answers after how many pieces of
      /// 10 ms b heard it, and how loud it was.
      Future<(int, double)> openAndSay() async {
        await setOpen(false);
        await Future<void>.delayed(const Duration(seconds: 1));
        ear.pieces.clear();
        await Future<void>.delayed(rested);
        expect(ear.pieces.reduce(max), 0);
        ear.pieces.clear();
        unawaited(setOpen(true));
        mouth.say();
        await _until('the word is over', () => ear.pieces.length >= 200);
        final start = ear.pieces.indexWhere((one) => one > 100);
        expect(start, greaterThan(0), reason: 'b hears a');
        return (
          start,
          sqrt(ear.pieces.fold(0.0, (sum, one) => sum + one * one) / 100),
        );
      }

      // The volume settles first.
      for (var i = 0; i < 3; i++) {
        await openAndSay();
      }
      // The same with a noise remover that never rested.
      final awake = <(int, double)>[];
      final resting = <(int, double)>[];
      const holding = 'the test';
      for (var i = 0; i < 5; i++) {
        MicrophoneUse.shared.add(holding);
        awake.add(await openAndSay());
        MicrophoneUse.shared.remove(holding);
        resting.add(await openAndSay());
      }
      debugPrint('awake: $awake, resting: $resting');
      double middle(Iterable<num> all) =>
          (all.toList()..sort())[all.length ~/ 2].toDouble();
      expect(
        middle(resting.map((one) => one.$1)),
        lessThan(middle(awake.map((one) => one.$1)) + 5),
        reason: 'it starts as early',
      );
      expect(
        middle(resting.map((one) => one.$2)),
        greaterThan(middle(awake.map((one) => one.$2)) * 0.9),
        reason: 'and is as loud',
      );
    });
  }
}
