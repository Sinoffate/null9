// Records real calls. It needs the servers that the README describes for whisper_test, a
// microphone in which someone talks all the time, and ffmpeg to read the files.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/whispers.dart';
import 'package:soundboard/soundboard.dart';

import 'test_server.dart';

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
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

  void confirm() {
    for (final sign in state.recordings) {
      app.confirmRecording(sign.id);
    }
  }
}

/// A recording by [person], and what is in each part of it.
class _Tape {
  _Tape(this.person, this.path);

  final _Person person;
  final String path;
  final _parts = <String, (Duration, Duration)>{};

  /// Lets the call go on for a while, and remembers this part. Sound takes a moment to get
  /// into the file, so the edges are left out.
  Future<void> part(String name, {int seconds = 4}) async {
    await _wait(500);
    final from = person.app.recordingLength;
    await _wait(seconds * 1000);
    _parts[name] = (from, person.app.recordingLength);
    await _wait(300);
  }

  /// The loudness of each part, where 1 is the most that there can be.
  Future<Map<String, double>> read() async {
    final result = await Process.run('ffmpeg', [
      ...['-v', 'error', '-i', path, '-f', 's16le', '-ac', '1', '-'],
    ], stdoutEncoding: null);
    expect(result.stderr, '');
    final bytes = Uint8List.fromList(result.stdout as List<int>);
    final sound = bytes.buffer.asInt16List();
    final hours = sound.length / soundRate / 3600;
    // ignore: avoid_print
    print('MB for each hour: ${File(path).lengthSync() / hours / 1e6}');
    int sample(Duration at) => at.inMicroseconds * soundRate ~/ 1000000;
    double loudness((Duration, Duration) part) {
      final piece = sound.sublist(sample(part.$1), sample(part.$2));
      final sum = piece.fold(0.0, (sum, s) => sum + s * s);
      return sqrt(sum / piece.length) / 32768;
    }

    final all = _parts.map((name, part) => MapEntry(name, loudness(part)));
    // ignore: avoid_print
    print('Loudness: $all');
    return all;
  }
}

final _isSilent = lessThan(0.0001);
final _isVoice = greaterThan(0.005);
final _isTone = closeTo(_height / sqrt2, 0.005);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<_Person> people;
  late Directory folder;
  setUp(() async {
    call = await TestCall.create();
    people = [];
    folder = Directory.systemTemp.createTempSync('recording');
  });
  tearDown(() async {
    await Future.wait([for (final person in people) person.app.leave()]);
    for (final person in people) {
      await person.server.disconnect();
    }
    folder.deleteSync(recursive: true);
  });

  Future<_Person> join({bool isMuted = false}) async {
    final person = _Person(await call.person());
    people.add(person);
    await person.app.join(await person.server.access(), isMuted: isMuted);
    return person;
  }

  Future<List<_Person>> two() async {
    final both = [await join(), await join()];
    await _until('two hear each other', () => both.every((p) => p.hears(1)));
    return both;
  }

  Future<_Tape> record(_Person person) async {
    final path = '${folder.path}/call.flac';
    await person.app.startRecording(path);
    expect(person.state.ownRecording?.hasBegun, isTrue);
    return _Tape(person, path);
  }

  testWidgets('only those who saw the sign are recorded, and no muted moment', (
    _,
  ) async {
    final [ann, bob] = await two();
    await ann.app.setMuted(true);
    final starting = ann.app.startRecording('${folder.path}/call.flac');
    await _until('the sign is up', () => bob.state.recordings.isNotEmpty);
    expect(bob.state.recordings.single.userId, ann.id);
    expect(ann.state.ownRecording?.hasBegun, isFalse);
    expect(File('${folder.path}/call.flac').existsSync(), isFalse);
    await starting;
    final tape = _Tape(ann, '${folder.path}/call.flac');
    expect(ann.state.ownRecording!.missing.single, startsWith(bob.id));
    await tape.part('nobody');
    await ann.app.setMuted(false);
    await tape.part('ann');
    await ann.app.setMicrophoneOpen(false);
    await tape.part('between presses');
    await ann.app.setMuted(true);

    bob.confirm();
    await _until('it is known', () => ann.state.ownRecording!.missing.isEmpty);
    await tape.part('bob');
    await ann.app.setDeafened(true);
    await tape.part('deafened');
    await ann.app.setDeafened(false);
    await ann.app.setVolume(ann.see(bob), 0);
    await tape.part('left out');
    await ann.app.setVolume(ann.see(bob), 1);
    await bob.app.setMuted(true);
    await tape.part('bob muted');

    await ann.app.stopRecording();
    expect(ann.state.ownRecording, isNull);
    expect(ann.state.lastRecording?.path, tape.path);
    expect(ann.state.lastRecording?.problem, isNull);
    await _until('the sign is gone', () => bob.state.recordings.isEmpty);
    final heard = await tape.read();
    expect(heard, {
      'nobody': _isSilent,
      'ann': _isVoice,
      'between presses': _isSilent,
      'bob': _isVoice,
      'deafened': _isSilent,
      'left out': _isSilent,
      'bob muted': _isSilent,
    });
  });

  testWidgets('sounds are recorded as loud as they are heard', (_) async {
    final [ann, bob] = await two();
    await ann.app.setMuted(true);
    await bob.app.setMuted(true);
    final tape = await record(ann);
    bob.confirm();
    await bob.app.playSound(_tone(15));
    await _until('it shows', () => ann.see(bob).isPlayingSound);
    await tape.part('full', seconds: 2);
    await ann.app.setSoundboardVolume(0.5);
    await tape.part('half', seconds: 2);
    await bob.app.stopSound();
    await _wait(1000);
    // Her own, which she does not hear from the call.
    // Both share one soundboard here, so it also comes from Bob.
    await ann.app.setSoundboardVolume(0);
    await ann.app.playSound(_tone(15));
    await tape.part('own', seconds: 2);
    await ann.app.stopSound();
    await ann.app.stopRecording();
    expect(await tape.read(), {
      'full': _isTone,
      'half': closeTo(_height / sqrt2 / 2, 0.005),
      'own': _isTone,
    });
  });

  testWidgets('no whisper is recorded, whoever hears it', (_) async {
    final [ann, bob] = await two();
    final tape = await record(ann);
    bob.confirm();
    for (final (from, to) in [(ann, bob), (bob, ann)]) {
      await from.app.setWhisperTargets([
        WhisperTarget(channelId: call.channel, people: {to.id}, keyId: 'key'),
      ]);
    }
    WhisperTo sent(_Person person) => person.state.whispers.sent.single;
    for (final person in people) {
      await _until('it is ready', () => sent(person).isReady);
    }
    await tape.part('both');
    await bob.app.setMuted(true);
    await ann.app.setMuted(true);
    for (final (name, person, other) in [
      ('own whisper', ann, bob),
      ('whisper to her', bob, ann),
    ]) {
      await person.app.startWhisper('key');
      await _until(
        'it is heard',
        () => other.state.whispers.toMe.any((whisper) => whisper.isTalking),
      );
      await tape.part(name);
      await person.app.stopWhisper();
      await _wait(1000);
    }
    await ann.app.stopRecording();
    expect(await tape.read(), {
      'both': _isVoice,
      'own whisper': _isSilent,
      'whisper to her': _isSilent,
    });
  });

  testWidgets('losing the Null9 server ends it at once, for good', (_) async {
    final [ann, bob] = await two();
    final tape = await record(ann);
    await tape.part('before', seconds: 2);
    await ann.server.disconnect();
    expect(ann.state.ownRecording, isNull);
    await _until('the file is closed', () => ann.state.lastRecording != null);
    expect(ann.state.lastRecording!.problem, contains("can't be reached"));
    final size = File(tape.path).lengthSync();
    await _until('the sign is gone', () => bob.state.recordings.isEmpty);
    await ann.server.connect();
    await _wait(3000);
    expect(ann.state.ownRecording, isNull);
    expect(bob.state.recordings, isEmpty);
    expect(File(tape.path).lengthSync(), size);
    expect(await tape.read(), {'before': _isVoice});
  });

  testWidgets('who joins later is muted, and not recorded before the sign', (
    _,
  ) async {
    final [ann, bob] = await two();
    await ann.app.setMuted(true);
    await bob.app.setMuted(true);
    final tape = await record(ann);
    bob.confirm();
    final cat = await join();
    expect(cat.state.recordings.single.userId, ann.id);
    expect(cat.state.isMuted, isTrue);
    await _until(
      'all are there',
      () => people.every((person) => person.state.people.length == 3),
    );
    await cat.app.setMuted(false);
    await _until('she talks', () => ann.see(cat).isTalking);
    expect(ann.state.ownRecording!.missing.single, startsWith(cat.id));
    await tape.part('no sign');
    cat.confirm();
    await _until('it is known', () => ann.state.ownRecording!.missing.isEmpty);
    await tape.part('with the sign');
    // Leaving closes the file too.
    await ann.app.leave();
    await _until('the sign is gone', () => bob.state.recordings.isEmpty);
    expect(await tape.read(), {
      'no sign': _isSilent,
      'with the sign': _isVoice,
    });
  });

  testWidgets('it goes on after the media connection was rebuilt', (_) async {
    final [ann, bob] = await two();
    await ann.app.setMuted(true);
    final tape = await record(ann);
    bob.confirm();
    await tape.part('before');
    await ann.app.room!.sendSimulateScenario(fullReconnect: true);
    await _until(
      'it reconnects',
      () => ann.state.phase == CallPhase.reconnecting,
    );
    // Nothing of hers can be checked while she is muted.
    await _until('he is back', () => ann.hears(1));
    await tape.part('others after');
    await bob.app.setMuted(true);
    await ann.app.setMuted(false);
    await tape.part('own after');
    await ann.app.stopRecording();
    expect(await tape.read(), {
      'before': _isVoice,
      'others after': _isVoice,
      'own after': _isVoice,
    });
  });
}
