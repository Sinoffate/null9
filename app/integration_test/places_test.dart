// Puts people on the left and the right in real calls, and listens to what the speaker plays.
// It needs the servers that the README describes for private_call_test, PulseAudio's `pactl`
// and `parec`, and ffmpeg. Nothing else may play on this machine meanwhile.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/noise_removal.dart';

import 'test_server.dart';
import 'tones.dart';
import 'two_microphones.dart';
import 'watch_person.dart' show until;

const _rate = 48000;

/// High enough that the far ear hears it much lower.
const _high = 1500;

/// The two ears hear it the wrong way round to each other from the far left or right, so
/// both sides together would almost be silent.
const _opposite = 800;

class _Person {
  _Person(this.server);

  final TestPerson server;
  final app = LiveKitCallService();

  String get id => server.id;

  bool hears(int others) =>
      app.state.value.isPrivate &&
      app.state.value.people.length == others + 1 &&
      app.state.value.people.every((person) => person.isEncrypted);

  String describe() => [
    app.state.value.isPrivate,
    app.state.value.notice,
    for (final one in app.state.value.people) one.isEncrypted,
  ].join(' ');

  bool seesTalking(_Person other) => app.state.value.people.any(
    (one) => one.userId == other.id && one.isTalking,
  );
}

/// How loud the tone is in one second of [sound] from [start], in one of its channels.
double _loudness(
  Int16List sound, {
  int tone = _high,
  int channels = 1,
  int side = 0,
  int start = 0,
  int length = _rate,
}) {
  var (real, other) = (0.0, 0.0);
  for (var i = 0; i < length; i++) {
    final turn = 2 * pi * tone * i / _rate;
    final one = sound[channels * (start + i) + side];
    real += one * cos(turn);
    other += one * sin(turn);
  }
  return sqrt(real * real + other * other) / (length / 2);
}

/// The same for a tenth of a second at a time, in the first channel. It starts anew every
/// 0.01 seconds, for the last 2.5 seconds.
List<double> _steps(Int16List sound, {required int tone, int channels = 1}) {
  const length = _rate ~/ 10;
  const step = _rate ~/ 100;
  final end = sound.length ~/ channels - length;
  return [
    for (var start = end - 250 * step; start < end; start += step)
      _loudness(
        sound,
        tone: tone,
        channels: channels,
        start: start,
        length: length,
      ),
  ];
}

/// How much louder [one] is than [other], which started or ended up to half a second
/// earlier or later. They go up and down together, so they fit where that is steadiest.
double _compare(List<double> one, List<double> other) {
  var (spread, middle) = (double.infinity, 0.0);
  for (var shift = -50; shift <= 50; shift++) {
    final ratios = [
      for (var i = 50; i < 200; i++) one[i] / max(other[i + shift], 1),
    ]..sort();
    final now = ratios[135] / max(ratios[15], 0.001);
    if (now < spread) (spread, middle) = (now, ratios[75]);
  }
  // ignore: avoid_print
  print('The loudest tenth is $spread times the quietest');
  return middle;
}

typedef _Heard = ({double left, double right, List<double> steps});

/// How loud both sides of [speaker] are now, or in the last second of [during].
Future<_Heard> _listen(
  String speaker, {
  int tone = _high,
  Future<void> Function()? during,
}) async {
  if (during == null) {
    await Future<void>.delayed(const Duration(milliseconds: 1500));
  }
  final ears = await Process.start('parec', [
    '--device=$speaker.monitor',
    '--rate=$_rate',
    '--channels=2',
    '--format=s16le',
    '--latency-msec=50',
  ]);
  final bytes = BytesBuilder();
  final listening = ears.stdout.listen(bytes.add);
  await (during?.call() ??
      Future<void>.delayed(const Duration(milliseconds: 1700)));
  ears.kill();
  await listening.asFuture<void>();
  final all = bytes.toBytes();
  final sound = all.buffer.asInt16List(0, all.length ~/ 4 * 2);
  final start = sound.length ~/ 2 - _rate;
  final heard = (
    left: _loudness(sound, tone: tone, channels: 2, start: start),
    right: _loudness(sound, tone: tone, channels: 2, side: 1, start: start),
    steps: during == null ? <double>[] : _steps(sound, tone: tone, channels: 2),
  );
  // ignore: avoid_print
  print('$speaker: ${heard.left} on the left, ${heard.right} on the right');
  return heard;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const speaker = 'Null9TestSpeaker';
  late TestCall call;
  late List<_Person> people;

  setUp(() async {
    call = await TestCall.create();
    people = [];
    await addMicrophoneInRoom('Null9TestVoice');
    await chooseForSystem('Null9TestVoice');
  });
  tearDown(() async {
    for (final person in people) {
      await person.app.leave();
      await person.server.disconnect();
    }
  });

  Future<void> talk(int tone) =>
      play('Null9TestVoiceRoom', left: tone, right: tone, isOwn: true);

  Future<_Person> join({bool prepares = true}) async {
    final person = _Person(await call.person());
    people.add(person);
    person.app.preparesPlaces = prepares;
    // Anything else would take a steady tone for noise.
    await person.app.setNoiseSuppression(NoiseSuppression.off);
    await person.app.join(await person.server.access(), isMuted: false);
    return person;
  }

  /// Lets the first of [all] listen without talking, and the others talk and hear nobody.
  Future<List<_Person>> begin(List<_Person> all) async {
    await until(
      'they hear each other',
      () => all.every((one) => one.hears(all.length - 1)),
      () => all.map((one) => one.describe()).join('; '),
    );
    await all.first.app.setMuted(true);
    for (final other in all.skip(1)) {
      for (final one in other.app.state.value.people) {
        if (one.userId != other.id) await other.app.setVolume(one, 0);
      }
    }
    return all;
  }

  Future<List<_Person>> three() async =>
      begin([await join(), await join(), await join()]);

  testWidgets('people are heard from where they were put', (_) async {
    await talk(_high);
    await addSpeaker(speaker);
    await chooseSpeaker(speaker);
    final [listener, ben, cleo] = await three();

    var heard = await _listen(speaker);
    expect(heard.left, greaterThan(200));
    expect(heard.right, closeTo(heard.left, heard.left * 0.02));

    await listener.app.setPlaces({ben.id: -85, cleo.id: 85});
    expect(listener.app.placingProblem.value, isNull);
    await cleo.app.setMuted(true);
    heard = await _listen(speaker);
    expect(heard.left, greaterThan(heard.right * 2));
    expect(listener.seesTalking(ben), isTrue);

    await ben.app.setMuted(true);
    await cleo.app.setMuted(false);
    heard = await _listen(speaker);
    expect(heard.right, greaterThan(heard.left * 2));

    await listener.app.setPlaces({ben.id: -85, cleo.id: -85});
    heard = await _listen(speaker);
    expect(heard.left, greaterThan(heard.right * 2));

    await listener.app.setPlaces(null);
    heard = await _listen(speaker);
    expect(heard.left, greaterThan(200));
    expect(heard.right, closeTo(heard.left, heard.left * 0.02));
  });

  testWidgets('a recording knows nothing of places', (_) async {
    await talk(_opposite);
    await addSpeaker(speaker);
    await chooseSpeaker(speaker);
    final [listener, ben, cleo] = await three();
    await cleo.app.setMuted(true);
    final folder = Directory.systemTemp.createTempSync('places');
    addTearDown(() => folder.deleteSync(recursive: true));

    // The echo removal hears the same tone and turns it down now and then, so only what
    // was recorded and heard at the same moment can be compared. The first answer says how
    // loud the recording is beside the left ear.
    Future<(double, _Heard)> record(
      String name, {
      Map<String, double>? places,
    }) async {
      final path = '${folder.path}/$name.flac';
      final heard = await _listen(
        speaker,
        tone: _opposite,
        during: () async {
          await listener.app.startRecording(path);
          for (final other in [ben, cleo]) {
            for (final sign in other.app.state.value.recordings) {
              other.app.confirmRecording(sign.id);
            }
          }
          await until(
            'everyone agreed',
            () => listener.app.state.value.ownRecording!.missing.isEmpty,
          );
          if (places != null) await listener.app.setPlaces(places);
          await Future<void>.delayed(const Duration(seconds: 3));
          await listener.app.stopRecording();
        },
      );
      final read = await Process.run('ffmpeg', [
        ...['-v', 'error', '-i', path, '-f', 's16le', '-ac', '1', '-'],
      ], stdoutEncoding: null);
      final sound = Uint8List.fromList(read.stdout as List<int>).buffer
          .asInt16List();
      final recorded = _compare(_steps(sound, tone: _opposite), heard.steps);
      // ignore: avoid_print
      print('Recorded $name: $recorded of the left ear');
      return (recorded, heard);
    }

    final (middle, before) = await record('middle');
    expect(before.right, greaterThan(200));
    expect(middle, closeTo(1, 0.1));

    // The place comes while it records, and is there before the next one starts.
    for (final name in ['moved', 'placed']) {
      final (recorded, heard) = await record(name, places: {ben.id: -85});
      expect(heard.left, greaterThan(200));
      expect(heard.left / heard.right, greaterThan(1.4), reason: name);
      // Both sides together would be 0.2.
      expect(recorded, closeTo(0.73, 0.1), reason: name);
    }
  });

  testWidgets('a speaker with one channel is noticed', (_) async {
    await talk(_high);
    await addSpeaker(speaker, channels: 1);
    await chooseSpeaker(speaker);
    final [listener, ben, _] = await three();
    await listener.app.setPlaces({ben.id: -85});
    await until(
      'it is noticed',
      () => listener.app.placingProblem.value == PlacingProblem.oneChannel,
    );
  });

  testWidgets('a call that did not prepare says so', (_) async {
    await talk(_high);
    await addSpeaker(speaker);
    await chooseSpeaker(speaker);
    final [listener, ben] = await begin([
      await join(prepares: false),
      await join(),
    ]);
    await listener.app.setPlaces({ben.id: -85});
    await until(
      'it is noticed',
      () => listener.app.placingProblem.value == PlacingProblem.failed,
    );
    final heard = await _listen(speaker);
    expect(heard.left, greaterThan(200));
    expect(heard.right, closeTo(heard.left, heard.left * 0.02));
  });
}
