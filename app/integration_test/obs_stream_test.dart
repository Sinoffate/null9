// A stream from a real OBS: a real Null9 server, a real media server, and the app from its
// session down. The README says how to run it.
// ignore_for_file: implementation_imports
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show RemoteTrack;
import 'package:null9/call/call_service.dart';
import 'package:null9/call/watching.dart';

import 'test_server.dart';
import 'watch_person.dart';

/// Starts an OBS that streams with [_password], and ends with its process.
final _obs = Platform.environment['NULL9_TEST_OBS']!;
final _password = Platform.environment['NULL9_TEST_OBS_TOKEN']!;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late WatchPerson streamer;
  late WatchPerson viewer;
  late List<String> problems;
  Process? obs;

  CallState state() => streamer.service.state.value;

  setUp(() async {
    problems = [];
    call = await TestCall.create();
    streamer = await WatchPerson.start(
      await call.person(),
      withSharePart: true,
    );
    viewer = await WatchPerson.start(await call.person());
    for (final one in [streamer, viewer]) {
      await one.join(call.channel);
      await until(
        'they are in the call',
        () => one.service.state.value.isPrivate,
      );
    }
  });
  tearDown(() async {
    obs?.kill();
    await obs?.exitCode;
    for (final one in [streamer, viewer]) {
      await one.service.leave();
      one.session.dispose();
    }
  });

  Future<bool> wait([String? password]) => streamer.service.startStream(
    password: password ?? _password,
    onProblem: problems.add,
  );

  RemoteTrack? sound() => viewer.soundOf(viewer.service.room, isShare: true);

  /// Waits until some sound comes from OBS. Its scene must not be silent.
  Future<void> hears() async {
    await until('there is sound', () => sound() != null, viewer.describe);
    final before = await countOf(sound(), 'totalAudioEnergy');
    await untilMoreThan(sound()!, 'totalAudioEnergy', before + 0.001);
  }

  testWidgets('people see and hear it, also after a mute', (tester) async {
    final hasBegun = wait();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(state().shares, isEmpty);
    obs = await Process.start(_obs, const []);
    expect(await hasBegun.timeout(const Duration(seconds: 40)), isTrue);
    expect(state().isStreaming, isTrue);
    expect(state().isSharingSound, isTrue);
    await viewer.watch(streamer, call.channel);
    await hears();
    // Nobody needs another size, so this is what OBS made.
    expect(await viewer.incoming('frameHeight'), greaterThan(0));

    await call.moderate('PUT', streamer.id, 'mute');
    await until('it is muted', () => !state().isSharingSound);
    expect(state().shareNotice, contains('without sound'));
    await until('the sound is gone', () => sound() == null);
    await viewer.sees(streamer);
    expect(sound(), isNull);

    await call.moderate('DELETE', streamer.id, 'mute');
    await hears();
    await viewer.sees(streamer);
    expect(state().isSharingSound, isTrue);

    // Stopping it in OBS ends the share, without a word.
    final notice = state().shareNotice;
    obs!.kill();
    await until('the share is over', () => state().shares.isEmpty);
    expect(state().shareNotice, notice);
    await until(
      'the viewer knows',
      () => viewer.watched.end == WatchEnd.over,
      viewer.describe,
    );
  });

  testWidgets('it waits, says what is wrong, and can be stopped', (
    tester,
  ) async {
    final other = '$_password-other';
    final first = wait(other);
    obs = await Process.start(_obs, const []);
    await until('OBS was refused', () => problems.isNotEmpty);
    expect(problems.single, contains('Bearer Token'));
    expect(state().shares, isEmpty);
    await streamer.service.stopShare();
    expect(await first, isFalse);
    expect(state().shareNotice, isNull);
    // The port is free again at once.
    final second = wait();
    await Future<void>.delayed(const Duration(seconds: 1));
    await streamer.service.stopShare();
    expect(await second, isFalse);
  });

  testWidgets('it says so when another program has the port', (tester) async {
    final other = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      CallService.streamPort,
    );
    await expectLater(
      wait(),
      throwsA(
        isA<CallException>().having(
          (error) => error.message,
          'message',
          contains('Another program'),
        ),
      ),
    );
    await other.close();
  });
}
