import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/stream_speaker.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../fake_call_service.dart';
import '../fake_voice.dart';

void main() {
  late FakeCallService calls;
  late VoiceInput input;
  final access = CallAccess.parse(
    server: 'ws://127.0.0.1:7880',
    token: 'a.b.c',
    testKey: 'a key for this test',
  );
  const onDesk = VoiceSettings(speakerId: 's2', streamsSpeakerId: 's1');

  void run(
    VoiceSettings settings,
    void Function(FakeAsync) body, {
    bool joins = true,
  }) => fakeAsync((async) {
    calls = FakeCallService();
    input = voiceFor(calls, settings: settings);
    if (joins) input.join(access);
    async.flushMicrotasks();
    body(async);
    input.dispose();
    async.flushMicrotasks();
  });

  test('streams go to their own speaker during a call only', () {
    run(onDesk, joins: false, (async) {
      expect(calls.streamSpeaker, isNull);
      input.join(access);
      async.flushMicrotasks();
      expect(calls.streamSpeaker?.id, 's1');
      expect(calls.speaker?.id, 's2');
      expect(input.speakerForStreams, 's1');
      expect(input.notice, isNull);
      calls.leave();
      async.elapse(VoiceInput.deviceCheck);
      expect(calls.streamSpeaker, isNull);
    });
  });

  test('also while watching without a call', () {
    run(onDesk, joins: false, (async) {
      calls.watching.state.value = WatchState(
        watched: [
          WatchedShare(
            id: 1,
            channelId: 'workshop',
            userId: 'mako',
            name: 'Mako',
            phase: WatchPhase.values.first,
          ),
        ],
      );
      async.flushMicrotasks();
      expect(calls.streamSpeaker?.id, 's1');
      calls.watching.state.value = const WatchState();
      async.flushMicrotasks();
      expect(calls.streamSpeaker, isNull);
    });
  });

  test('without a choice, or with the same speaker, nothing is moved', () {
    for (final settings in const [
      VoiceSettings(speakerId: 's2'),
      VoiceSettings(speakerId: 's2', streamsSpeakerId: 's2'),
    ]) {
      run(settings, (async) => expect(calls.streamSpeaker, isNull));
    }
  });

  test('a new choice counts at once', () {
    run(const VoiceSettings(speakerId: 's2'), (async) {
      input.change(input.settings.withStreamsSpeaker('s1'));
      async.flushMicrotasks();
      expect(calls.streamSpeaker?.id, 's1');
      input.change(input.settings.withStreamsSpeaker(null));
      async.flushMicrotasks();
      expect(calls.streamSpeaker, isNull);
    });
  });

  test('unplugging brings the streams to the voices, and says so', () {
    run(onDesk, (async) {
      final all = calls.speakerList;
      calls.speakerList = [all.last];
      async.elapse(VoiceInput.deviceCheck);
      expect(calls.streamSpeaker, isNull);
      expect(input.speakerForStreams, 's2');
      expect(
        input.notice,
        'Desk speakers was unplugged. Streams now play where the voices do.',
      );
      input.dismissNotice();
      async.elapse(VoiceInput.deviceCheck * 3);
      expect(input.notice, isNull, reason: 'once is enough');
      calls.speakerList = all;
      async.elapse(VoiceInput.deviceCheck);
      expect(calls.streamSpeaker?.id, 's1');
      expect(
        input.notice,
        'Desk speakers is connected again. Streams play there.',
      );
    });
  });

  test('unplugging the voices puts them where the streams are', () {
    run(onDesk, (async) {
      calls.speakerList = [calls.speakerList.first];
      async.elapse(VoiceInput.deviceCheck);
      expect(calls.speaker?.id, 's1');
      expect(calls.streamSpeaker?.id, 's1');
    });
  });

  test('a speaker that does not work is not tried over and over', () {
    run(onDesk, (async) {
      calls.streamSpeakerState = (
        status: StreamSpeakerStatus.failed,
        late: Duration.zero,
      );
      async.elapse(VoiceInput.deviceCheck);
      expect(calls.streamSpeaker, isNull);
      expect(
        input.notice,
        'Null9 can\'t play on Desk speakers. Streams play where the voices do.',
      );
      input.dismissNotice();
      async.elapse(VoiceInput.deviceCheck * 3);
      expect(calls.streamSpeaker, isNull);
      expect(input.notice, isNull);
    });
  });

  test('says once if the speaker is too late for the echo removal', () {
    run(onDesk, (async) {
      void late(int milliseconds) => calls.streamSpeakerState = (
        status: StreamSpeakerStatus.playing,
        late: Duration(milliseconds: milliseconds),
      );
      late(200);
      async.elapse(VoiceInput.deviceCheck);
      expect(input.notice, isNull);
      late(300);
      async.elapse(VoiceInput.deviceCheck);
      expect(calls.streamSpeaker?.id, 's1');
      expect(input.notice, startsWith('Desk speakers plays late'));
      input.dismissNotice();
      async.elapse(VoiceInput.deviceCheck * 3);
      expect(input.notice, isNull);
    });
  });
}
