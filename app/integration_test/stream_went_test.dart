// How a stream went, over a real connection that gets slow: a real Null9 server, a real
// media server, and the app from its session down. The README says how to run it.
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_log/stream_log.dart';
import 'package:null9/stream_log/stream_summary.dart';

import '../test/fake_settings_store.dart';
import 'test_server.dart';
import 'watch_person.dart';

/// Makes the connection slow, and fast again.
final slow = Platform.environment['NULL9_TEST_SLOW'];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<StreamSummary> stream({required bool getsSlow}) async {
    final call = await TestCall.create();
    final sharer = await WatchPerson.start(await call.person());
    final viewer = await WatchPerson.start(await call.person());
    final log = StreamLog(
      Settings(FakeSettingsStore())
        ..isTestVersion = true
        ..triesLater = true,
      sharer.service,
    )..open('test', titleOf: (_) => null);
    try {
      final made = (await sharer.session.startStream(
        sharer.session.server!.channels.firstWhere(
          (one) => one.id == call.channel,
        ),
        title: 'Hills',
        source: (await sharer.service.shareSources()).first,
        frameRate: 30,
        withSound: false,
      ))!;
      await until(
        'the stream is on',
        () =>
            sharer.service.streaming.state.value.phase == StreamPhase.live &&
            viewer.watching.canWatchStream(call.channel, made.id),
      );
      viewer.watching.watch(call.channel, sharer.id, streamId: made.id);
      await viewer.sees(sharer);
      await Future<void>.delayed(const Duration(seconds: 45));
      if (getsSlow) {
        final name = slow!.split(' ');
        Future<void> turn(String how) async {
          final done = await Process.run(name.first, [...name.skip(1), how]);
          expect(done.exitCode, 0, reason: '${done.stderr}');
        }

        await turn('on');
        await Future<void>.delayed(const Duration(seconds: 40));
        await turn('off');
        await Future<void>.delayed(const Duration(seconds: 30));
      }
      await sharer.session.streams.stop(made);
      await until('it is counted', () => log.summaries.isNotEmpty);
      return log.summaries.single;
    } finally {
      log.dispose();
      for (final person in [sharer, viewer]) {
        await person.service.leave();
        person.session.dispose();
      }
    }
  }

  testWidgets('a good connection is smooth, also in the beginning', (_) async {
    final summary = await stream(getsSlow: false);
    expect(summary.picture!.times, isEmpty);
    expect(summary.picture!.sent.inSeconds, inInclusiveRange(40, 60));
    expect((summary.mostViewers, summary.allViewers), (1, 1));
  });

  testWidgets('a slow one is named, with its time', (_) async {
    final summary = await stream(getsSlow: true);
    final time = summary.picture!.times.reduce(
      (a, b) => a.length > b.length ? a : b,
    );
    expect(time.trouble, PictureTrouble.slowConnection);
    final from = time.from.difference(summary.startedAt).inSeconds;
    expect(from, inInclusiveRange(40, 75));
    expect(time.length.inSeconds, inInclusiveRange(25, 75));
  }, skip: slow == null);
}
