// Measures how fast a watched picture appears, and what viewers who come and go cost the
// others. It prints numbers for docs/watch-keys.md. The README says how to run it.
@Timeout(Duration(minutes: 4))
library;

// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show RemoteTrack;

import 'test_server.dart';
import 'watch_person.dart';

/// Watches one viewer's picture for as long as it is not stopped, and keeps the longest
/// time without a new one.
class _Stops {
  _Stops(this.viewer) {
    _done = _run();
  }

  final WatchPerson viewer;
  final gaps = <int>[];
  var _isOn = true;
  late final Future<void> _done;

  Future<void> _run() async {
    var last = await viewer.pictures();
    final since = Stopwatch()..start();
    while (_isOn) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final now = await viewer.pictures();
      if (now == last) continue;
      last = now;
      gaps.add(since.elapsedMilliseconds);
      since.reset();
    }
    gaps.add(since.elapsedMilliseconds);
  }

  Future<List<int>> stop() async {
    _isOn = false;
    await _done;
    return gaps..sort();
  }
}

String _summary(List<int> sorted) =>
    'median ${sorted[sorted.length ~/ 2]}, longest ${sorted.last} ms';

/// The port of this computer on which [track] arrives.
Future<int> _portOf(RemoteTrack track) async {
  final reports = await track.receiver!.getStats();
  final pair = reports.firstWhere(
    (one) => one.type == 'candidate-pair' && one.values['nominated'] == true,
  );
  final local = reports.firstWhere(
    (one) => one.id == pair.values['localCandidateId'],
  );
  return (local.values['port'] as num).toInt();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('7, 11, 12. how fast it is, and what others notice', (
    tester,
  ) async {
    final withSharePart = sharePart != null;
    final call = await TestCall.create();
    final people = <WatchPerson>[];
    addTearDown(() async {
      for (final one in people) {
        await one.service.leave();
        one.session.dispose();
      }
    });
    Future<WatchPerson> person({bool withSharePart = false}) async {
      final one = await WatchPerson.start(
        await call.person(),
        withSharePart: withSharePart,
      );
      people.add(one);
      return one;
    }

    final sharer = await person(withSharePart: withSharePart);
    await sharer.join(call.channel);
    await until('in the call', () => sharer.service.state.value.isPrivate);
    await sharer.share();

    /// The time from the press to the first picture that was decoded.
    Future<int> open(WatchPerson viewer) async {
      await until(
        'there is something to watch',
        () =>
            viewer.session
                .callers(call.channel)[sharer.id]
                ?.watchGroups
                .isNotEmpty ??
            false,
      );
      final time = Stopwatch()..start();
      viewer.watching.watch(call.channel, sharer.id);
      while (viewer.watching.state.value.watched.isEmpty ||
          await viewer.pictures() == 0) {
        if (time.elapsed > const Duration(seconds: 25)) {
          fail('No picture. ${viewer.describe()}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      return time.elapsedMilliseconds;
    }

    // One at a time: this one computer decodes for all of them.
    final others = int.parse(Platform.environment['NULL9_VIEWERS'] ?? '4');
    final first = await person();
    final times = [await open(first)];
    for (var i = 0; i < others; i++) {
      times.add(await open(await person()));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    print('MEASURED press to picture, viewer by viewer: $times ms');

    final quiet = _Stops(first);
    await Future<void>.delayed(const Duration(seconds: 8));
    print('MEASURED nobody comes: ${_summary(await quiet.stop())}');

    // One more viewer loses some of what arrives. Needs root, so it is only done when asked.
    if (Platform.environment['NULL9_TEST_LOSS'] case final part?) {
      final unlucky = people[people.length - 2];
      final track = unlucky.watching.trackOf(unlucky.watched)! as RemoteTrack;
      final port = await _portOf(track);
      Future<void> loss(String change) async {
        final done = await Process.run('iptables', [
          change, 'INPUT', '-p', 'udp', '--dport', '$port', //
          '-m', 'statistic', '--mode', 'random', '--probability', part, //
          '-j', 'DROP',
        ]);
        expect(done.exitCode, 0, reason: '${done.stderr}');
      }

      await loss('-I');
      addTearDown(() => loss('-D'));
    }

    final track = first.watching.trackOf(first.watched)! as RemoteTrack;
    final keysBefore = await countOf(track, 'keyFramesDecoded');
    final busy = _Stops(first);
    final again = <int>[];
    final guest = people.last;
    final random = Random(1);
    final time = Stopwatch()..start();
    while (time.elapsed < const Duration(seconds: 20)) {
      guest.watching.close(guest.watched);
      await Future<void>.delayed(
        Duration(milliseconds: 500 + random.nextInt(500)),
      );
      again.add(await open(guest));
      await Future<void>.delayed(
        Duration(milliseconds: 500 + random.nextInt(500)),
      );
    }
    print(
      'MEASURED someone comes and goes ${again.length} times: '
      '${_summary(await busy.stop())}; '
      'key frames ${await countOf(track, 'keyFramesDecoded') - keysBefore}; '
      'press to picture for them $again ms',
    );
    expect(times.last, lessThan(5000));
  });
}
