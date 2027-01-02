import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show StatsReport;
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/stream_details.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_log/stream_log.dart';
import 'package:null9/stream_log/stream_summary.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../fake_call_service.dart';
import '../fake_settings_store.dart';

final _start = DateTime(2027, 1, 1, 21);

const _fine = StreamDetails(isMine: true, frameRate: 30);
const _slowLine = StreamDetails(isMine: true, limit: SendLimit.connection);
const _slowComputer = StreamDetails(isMine: true, limit: SendLimit.device);

void main() {
  late FakeSettingsStore store;
  late Settings settings;
  late FakeCallService calls;
  late StreamLog log;

  /// Runs [body] with a clock that only moves with the time that passes in it.
  void timed(void Function(FakeAsync time) body) => fakeAsync((time) {
    store = FakeSettingsStore();
    settings = Settings(store)
      ..isTestVersion = true
      ..triesLater = true;
    calls = FakeCallService();
    log = StreamLog(settings, calls, now: () => _start.add(time.elapsed))
      ..open('home ann', titleOf: (id) => 'Title of $id');
    time.flushMicrotasks();
    body(time);
    log.dispose();
  });

  void watchedBy(List<String> devices, {String? streamId = 'hills'}) =>
      calls.watching.state.value = WatchState(
        own: OwnShareState(
          channelId: 'workshop',
          streamId: streamId,
          viewers: [
            for (final device in devices)
              ShareDevice(
                identity: device,
                deviceKey: 'key of $device',
                name: 'Name of $device',
                trust: DeviceTrust.notVerified,
              ),
          ],
        ),
      );

  void become(StreamPhase phase, {ShareEncoder? encoder}) =>
      calls.streaming.state.value = StreamState(
        phase: phase,
        channelId: 'workshop',
        streamId: 'hills',
        encoder: encoder,
      );

  void begin(FakeAsync time, {ShareEncoder? encoder}) {
    become(StreamPhase.starting, encoder: encoder);
    time.elapse(const Duration(seconds: 3));
    become(StreamPhase.live, encoder: encoder);
    watchedBy([]);
  }

  void end() {
    calls.watching.state.value = const WatchState();
    calls.streaming.state.value = const StreamState();
  }

  test('a made-up slow connection gives the right minutes and reason', () {
    timed((time) {
      begin(time);
      calls.streaming.details = _fine;
      watchedBy(['mako:1']);
      time.elapse(const Duration(minutes: 14));
      calls.streaming.details = _slowLine;
      time.elapse(const Duration(minutes: 2));
      calls.streaming.details = _fine;
      time.elapse(const Duration(minutes: 30));
      calls.streaming.details = _slowComputer;
      time.elapse(const Duration(minutes: 1));
      calls.streaming.details = _fine;
      time.elapse(const Duration(minutes: 13));
      end();
      final summary = log.summaries.single;
      expect(summary.title, 'Title of hills');
      expect(summary.length, const Duration(hours: 1));
      final PictureSummary(:sent, :rough, :times) = summary.picture!;
      expect(sent.inMinutes, 60);
      expect(rough.inMinutes, 3);
      expect(
        [for (final one in times) one.trouble],
        [PictureTrouble.slowConnection, PictureTrouble.slowDevice],
      );
      expect(times.first.length.inMinutes, 2);
      expect(
        times.first.from.difference(DateTime(2027, 1, 1, 21, 14)).abs(),
        lessThan(const Duration(seconds: 6)),
      );
    });
  });

  test('a connection that is away is trouble too', () {
    timed((time) {
      begin(time);
      calls.streaming.details = _fine;
      watchedBy(['mako:1']);
      time.elapse(const Duration(minutes: 1));
      calls.streaming.details = null;
      become(StreamPhase.reconnecting);
      time.elapse(const Duration(seconds: 20));
      become(StreamPhase.live);
      calls.streaming.details = _fine;
      time.elapse(const Duration(minutes: 1));
      end();
      final one = log.summaries.single.picture!.times.single;
      expect(one.trouble, PictureTrouble.lostConnection);
      expect(one.length, const Duration(seconds: 20));
    });
  });

  test('so is one of the program that sends for a graphics card', () {
    timed((time) {
      final counts = StreamController<List<StatsReport>>.broadcast();
      calls.streaming.says = () => measureCounts(counts.stream);
      begin(time);
      watchedBy(['mako:1']);
      void send({required int seconds}) {
        for (var second = 0; second < seconds; second++) {
          counts.add([
            StatsReport('out', 'outbound-rtp', 0, {'bytesSent': 1000}),
          ]);
          time.elapse(const Duration(seconds: 1));
        }
      }

      send(seconds: 60);
      // It says nothing at all meanwhile.
      become(StreamPhase.reconnecting);
      time.elapse(const Duration(seconds: 30));
      become(StreamPhase.live);
      send(seconds: 60);
      end();
      final one = log.summaries.single.picture!.times.single;
      expect(one.trouble, PictureTrouble.lostConnection);
      expect(one.length.inSeconds, inInclusiveRange(27, 32));
      unawaited(counts.close());
    });
  });

  test('a long way to the server alone is no trouble', () {
    timed((time) {
      begin(time);
      watchedBy(['mako:1']);
      calls.streaming.details = const StreamDetails(
        isMine: true,
        roundTrip: Duration(seconds: 1),
      );
      time.elapse(const Duration(minutes: 1));
      end();
      expect(log.summaries.single.picture!.times, isEmpty);
    });
  });

  test('counts people, not devices, and measures only while one watches', () {
    timed((time) {
      begin(time);
      calls.streaming.details = _fine;
      time.elapse(const Duration(minutes: 5));
      expect(calls.streaming.isMeasured, isFalse);
      watchedBy(['mako:1', 'mako:2', 'dax:1']);
      expect(calls.streaming.isMeasured, isTrue);
      time.elapse(const Duration(minutes: 1));
      watchedBy(['ivy:1']);
      time.elapse(const Duration(minutes: 1));
      watchedBy([]);
      expect(calls.streaming.isMeasured, isFalse);
      time.elapse(const Duration(minutes: 1));
      end();
      final summary = log.summaries.single;
      expect((summary.mostViewers, summary.allViewers), (2, 3));
      expect(summary.length.inMinutes, 8);
      expect(summary.picture!.sent.inMinutes, 2);
    });
  });

  test('keeps no names and no ids of viewers', () {
    timed((time) {
      begin(time);
      watchedBy(['mako:1']);
      calls.streaming.details = _fine;
      time.elapse(const Duration(minutes: 1));
      end();
      time.flushMicrotasks();
      expect(store.saved, contains('streams.log'));
      expect(store.saved, isNot(contains('mako')));
    });
  });

  test('leaves the picture out where nothing is known about it', () {
    timed((time) {
      calls.streaming.canMeasure = false;
      begin(time);
      watchedBy(['mako:1']);
      time.elapse(const Duration(minutes: 1));
      end();
      final summary = log.summaries.single;
      expect(summary.picture, isNull);
      expect(summary.noPicture, NoPicture.unknown);
      expect(summary.allViewers, 1);
    });
  });

  test('a stream from OBS has its length and its viewers', () {
    timed((time) {
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        isStreaming: true,
      );
      watchedBy(['mako:1']);
      time.elapse(const Duration(minutes: 7));
      calls.state.value = const CallState(phase: CallPhase.inCall);
      final summary = log.summaries.single;
      expect(summary.length.inMinutes, 7);
      expect(summary.allViewers, 1);
      expect(summary.noPicture, NoPicture.obs);
      expect(summary.id, 'hills');
    });
  });

  test('a shared screen in a call is none', () {
    timed((time) {
      calls.state.value = const CallState(phase: CallPhase.inCall);
      watchedBy(['mako:1']);
      time.elapse(const Duration(minutes: 1));
      calls.watching.state.value = const WatchState();
      calls.state.value = const CallState();
      expect(log.summaries, isEmpty);
    });
  });

  test('a stream that never began leaves nothing', () {
    timed((time) {
      become(StreamPhase.starting);
      time.elapse(const Duration(seconds: 5));
      end();
      expect(log.summaries, isEmpty);
      expect(log.news, isNull);
    });
  });

  void short(FakeAsync time) {
    begin(time);
    time.elapse(const Duration(minutes: 1));
    end();
    time.flushMicrotasks();
  }

  test('tells of the last one until the person has seen it', () {
    timed((time) {
      short(time);
      expect(log.news, log.summaries.single);
      log.dismiss();
      expect(log.news, isNull);
      short(time);
      expect(log.news, isNotNull);
      become(StreamPhase.starting);
      expect(log.news, isNull);
    });
  });

  test('keeps the last ten over a restart, the newest first', () {
    timed((time) {
      for (var n = 0; n < 12; n++) {
        short(time);
      }
      expect(log.summaries, hasLength(10));
      final starts = [for (final one in log.summaries) one.startedAt];
      expect(starts, [...starts]..sort((a, b) => b.compareTo(a)));
      log.dispose();
      log = StreamLog(settings, calls)..open('home ann', titleOf: (_) => null);
      expect([for (final one in log.summaries) one.startedAt], starts);
      expect(log.news, isNull);
    });
  });

  test('deletes one, or all', () {
    timed((time) {
      short(time);
      short(time);
      final [newest, oldest] = log.summaries;
      log.delete(newest);
      expect(log.summaries, [oldest]);
      expect(log.news, isNull);
      log.deleteAll();
      time.flushMicrotasks();
      expect(log.summaries, isEmpty);
      expect(store.saved, isNot(contains('streams.log')));
    });
  });

  test('what was deleted can come back, but not after signing out', () {
    timed((time) {
      for (var n = 0; n < 3; n++) {
        short(time);
      }
      final before = log.summaries;
      log.delete(before[1])();
      expect(log.summaries, before);
      final undo = log.deleteAll();
      short(time);
      undo();
      expect(log.summaries, [log.summaries.first, ...before]);
      time.flushMicrotasks();
      expect(store.saved, contains('streams.log'));

      final late = log.deleteAll();
      log
        ..close()
        ..open('home ben', titleOf: (_) => null);
      late();
      expect(log.summaries, isEmpty);
    });
  });

  test('the line waits for the end of streamer mode', () {
    timed((time) {
      final mode = StreamerMode(settings, calls, addressOf: () => null);
      log.dispose();
      log = StreamLog(
        settings,
        calls,
        now: () => _start.add(time.elapsed),
        streamerMode: mode,
      )..open('home ann', titleOf: (_) => null);
      StreamerMode.setUse(settings, StreamerModeUse.always);
      short(time);
      expect(log.summaries, hasLength(1));
      expect(log.news, isNull);
      var told = 0;
      log.addListener(() => told++);
      StreamerMode.setUse(settings, StreamerModeUse.whileSharing);
      expect(log.news, isNotNull);
      expect(told, 1);
      short(time);
      expect(log.news, log.summaries.first);
      mode.dispose();
    });
  });

  test('signing out deletes all, also of a stream that still runs', () {
    timed((time) {
      short(time);
      begin(time);
      watchedBy(['mako:1']);
      calls.streaming.details = _fine;
      time.elapse(const Duration(minutes: 1));
      log.close();
      expect(calls.streaming.isMeasured, isFalse);
      // The stream takes a moment to end.
      become(StreamPhase.reconnecting);
      end();
      time.flushMicrotasks();
      expect(log.summaries, isEmpty);
      expect(store.saved, isNot(contains('streams.log')));
    });
  });

  test('another account does not get them', () {
    timed((time) {
      short(time);
      log.dispose();
      log = StreamLog(settings, calls)..open('home ben', titleOf: (_) => null);
      time.flushMicrotasks();
      expect(log.summaries, isEmpty);
      expect(store.saved, isNot(contains('streams.log')));
    });
  });

  test('something broken in the settings is no trouble', () {
    timed((time) {
      for (final text in ['{', '[]', '{"of":"home ann","all":[7,{}]}']) {
        settings.setChoice('streams.log', text);
        log.open('home ann', titleOf: (_) => null);
        expect(log.summaries, isEmpty);
      }
    });
  });

  test('without the switch for later things, nothing is counted', () {
    timed((time) {
      settings.triesLater = false;
      short(time);
      expect(log.summaries, isEmpty);
      expect(store.saved, isNot(contains('streams.log')));
    });
  });
}
