import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/call/watching.dart' hide Watching;
import 'package:null9/sleep_timer/sleep_timer.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';

const _channels = [
  Channel(
    id: 'workshop',
    name: 'Workshop',
    kind: ChannelKind.voice,
    permissions: FakeNull9Api.everything,
  ),
  Channel(
    id: 'lounge',
    name: 'Lounge',
    kind: ChannelKind.voice,
    permissions: FakeNull9Api.everything,
  ),
];

CallState _call({bool isTalking = false}) => CallState(
  phase: CallPhase.inCall,
  people: [
    CallPerson(
      id: 'ann:1',
      name: 'Ann',
      isMe: true,
      isMuted: false,
      isEncrypted: true,
      isTalking: isTalking,
    ),
  ],
);

/// Someone in a call at 22:40, on a clock that the test moves.
class _Person {
  _Person(this.time) {
    api.serverList = [
      const ServerDetails(
        id: 's1',
        name: 'nullHybrid',
        seq: 100,
        channels: _channels,
      ),
    ];
    session = Session(
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: FakeNull9Api.ann,
      knownDevices: KnownDevices(null),
      connectLive: live.connect,
      voice: voiceFor(calls),
      onEnded: (_) {},
    )..start();
    settle();
    live.ready({'s1': 100});
    settle();
    timer = SleepTimer(
      session,
      settings,
      clock: () => start.add(time.elapsed + slept - _before),
      keepAwake: awake.add,
    )..addListener(() => news++);
    join('workshop');
    _before = time.elapsed;
  }

  static final start = DateTime(2026, 12, 30, 22, 40);

  final FakeAsync time;

  /// What signing in and joining took.
  Duration _before = Duration.zero;
  final api = FakeNull9Api();
  final live = FakeLive();
  final calls = FakeCallService();
  final settings = Settings(FakeSettingsStore());
  late final Session session;
  late final SleepTimer timer;
  final awake = <Duration>[];
  int news = 0;

  /// How long the computer slept, while no timer ran.
  Duration slept = Duration.zero;

  void settle() => time.elapse(const Duration(milliseconds: 1));
  void wait({int minutes = 0, int seconds = 0}) =>
      time.elapse(Duration(minutes: minutes, seconds: seconds));

  void join(String id) {
    session.joinCall(session.server!.channels.firstWhere((c) => c.id == id));
    settle();
    calls.state.value = _call();
    settle();
  }

  void talk() => calls.state
    ..value = _call(isTalking: true)
    ..value = _call();

  String? get callId => session.callChannel?.id;

  void close() {
    timer.dispose();
    session.dispose();
    settle();
  }
}

void main() {
  void run(String about, void Function(_Person person) body) => test(about, () {
    fakeAsync((time) {
      final person = _Person(time);
      body(person);
      person.close();
      expect(time.pendingTimers, isEmpty);
    });
  });

  group('a set time', () {
    run('leaves then, after a minute with a sign', (person) {
      person.timer.set(const SleepPlan.after(60));
      expect(person.timer.endsAt, DateTime(2026, 12, 30, 23, 40));
      person.wait(minutes: 58, seconds: 58);
      expect(person.timer.secondsLeft, isNull);
      person.wait(seconds: 2);
      expect(person.timer.secondsLeft, 60);
      person.wait(seconds: 12);
      expect(person.timer.secondsLeft, 48);
      person.wait(seconds: 47);
      expect(person.callId, 'workshop');
      person.wait(seconds: 1);
      expect(person.callId, isNull);
      expect(person.calls.leaveCount, 1);
      expect(person.timer.plan, isNull);
      expect(person.timer.secondsLeft, isNull);
      final left = person.timer.left!;
      expect(left.channel.name, 'Workshop');
      expect(left.at, DateTime(2026, 12, 30, 23, 40));
      expect(left.whileAsleep, isFalse);
      person.timer.dismissLeft();
      expect(person.timer.left, isNull);
    });

    run('can be a time of the day, tomorrow if it is over', (person) {
      person.timer.set(const SleepPlan.at(23 * 60 + 15));
      expect(person.timer.endsAt, DateTime(2026, 12, 30, 23, 15));
      person.timer.set(const SleepPlan.at(6 * 60));
      expect(person.timer.endsAt, DateTime(2026, 12, 31, 6));
      person.timer.set(const SleepPlan.at(22 * 60 + 40));
      expect(person.timer.endsAt, DateTime(2026, 12, 31, 22, 40));
    });

    run('talking before the last minute changes nothing', (person) {
      person.timer.set(const SleepPlan.after(30));
      person.wait(minutes: 20);
      person.talk();
      person.wait(minutes: 10);
      expect(person.callId, isNull);
    });

    for (final (how, stay) in <(String, void Function(_Person))>[
      ('a press', (person) => person.timer.stay()),
      ('a word', (person) => person.talk()),
    ]) {
      run('$how in the last minute turns it off', (person) {
        person.timer.set(const SleepPlan.after(30));
        person.wait(minutes: 29, seconds: 30);
        expect(person.timer.secondsLeft, 30);
        stay(person);
        expect(person.timer.plan, isNull);
        expect(person.timer.secondsLeft, isNull);
        expect(person.timer.note, SleepNote.stayed);
        person.wait(seconds: 11);
        expect(person.timer.note, isNull);
        person.wait(minutes: 60);
        expect(person.callId, 'workshop');
      });
    }

    run('"Leave now" does not wait', (person) {
      person.timer.set(const SleepPlan.after(30));
      person.wait(minutes: 29, seconds: 30);
      person.timer.leaveNow();
      person.settle();
      expect(person.callId, isNull);
      expect(person.timer.left, isNotNull);
    });
  });

  group('being quiet', () {
    run('counts from the last word', (person) {
      person.timer.set(const SleepPlan.quiet(15));
      expect(person.timer.minutesLeft, 15);
      person.wait(minutes: 10);
      expect(person.timer.minutesLeft, 5);
      person.talk();
      expect(person.timer.minutesLeft, 15);
      person.wait(minutes: 14, seconds: 30);
      expect(person.timer.secondsLeft, 30);
      person.wait(seconds: 30);
      expect(person.callId, isNull);
    });

    run('does not begin while someone goes on talking', (person) {
      person.timer.set(const SleepPlan.quiet(15));
      person.calls.state.value = _call(isTalking: true);
      person.wait(minutes: 40);
      expect(person.callId, 'workshop');
      expect(person.timer.minutesLeft, 15);
      person.calls.state.value = _call();
      person.wait(minutes: 15);
      expect(person.callId, isNull);
    });

    run('starts again after "Stay"', (person) {
      person.timer.set(const SleepPlan.quiet(15));
      person.wait(minutes: 14, seconds: 30);
      person.timer.stay();
      expect(person.timer.secondsLeft, isNull);
      expect(person.timer.minutesLeft, 15);
      person.wait(minutes: 14);
      expect(person.callId, 'workshop');
      person.wait(minutes: 1);
      expect(person.callId, isNull);
    });
  });

  group('a computer that slept', () {
    for (final plan in const [SleepPlan.after(60), SleepPlan.quiet(60)]) {
      run('past the end leaves as it wakes, with ${plan.kind}', (person) {
        person.timer.set(plan);
        person.wait(minutes: 5);
        person.slept = const Duration(hours: 8);
        person.wait(seconds: 1);
        expect(person.callId, isNull);
        expect(person.timer.left!.whileAsleep, isTrue);
      });
    }

    run('for less has the rest of the time', (person) {
      person.timer.set(const SleepPlan.after(60));
      person.wait(minutes: 5);
      person.slept = const Duration(minutes: 50);
      person.wait(seconds: 1);
      expect(person.callId, 'workshop');
      person.wait(minutes: 5);
      expect(person.callId, isNull);
      expect(person.timer.left!.whileAsleep, isFalse);
    });
  });

  group('holds for one call:', () {
    run('leaving ends it', (person) {
      person.timer.set(const SleepPlan.after(60));
      person.session.leaveCall();
      person.settle();
      expect(person.timer.plan, isNull);
      expect(person.timer.note, isNull);
      expect(person.timer.left, isNull);
      person.wait(minutes: 5);
      person.join('lounge');
      expect(person.timer.note, isNull);
      person.wait(minutes: 60);
      expect(person.callId, 'lounge');
    });

    run('moving says that it is off, and can set it again', (person) {
      person.timer.set(const SleepPlan.after(60));
      person.wait(minutes: 20);
      person.join('lounge');
      expect(person.timer.plan, isNull);
      expect(person.timer.note, SleepNote.off);
      person.timer.setAgain();
      expect(person.timer.note, isNull);
      // The time that was set, and not another hour.
      expect(person.timer.endsAt, DateTime(2026, 12, 30, 23, 40));
    });

    run('what it says about that goes away after a minute', (person) {
      person.timer.set(const SleepPlan.quiet(15));
      person.join('lounge');
      expect(person.timer.note, SleepNote.off);
      person.wait(minutes: 1);
      expect(person.timer.note, isNull);
    });

    run('a lost connection does not end it', (person) {
      person.timer.set(const SleepPlan.after(60));
      person.calls.state.value = const CallState(phase: CallPhase.reconnecting);
      person.wait(minutes: 1);
      person.calls.state.value = _call();
      expect(person.timer.plan, isNotNull);
      person.calls.state.value = const CallState(phase: CallPhase.reconnecting);
      person.wait(minutes: 59);
      expect(person.callId, isNull);
    });

    run('it can not be set outside a call', (person) {
      person.session.leaveCall();
      person.settle();
      person.timer.set(const SleepPlan.after(60));
      expect(person.timer.plan, isNull);
    });
  });

  run('ends the streams of this person and those they watch', (person) {
    final share = WatchedShare(
      id: 7,
      channelId: 'lounge',
      userId: 'tess',
      name: 'Tess',
      phase: WatchPhase.watching,
    );
    person.calls.watching.state.value = WatchState(watched: [share]);
    person.calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
    );
    person.timer.set(const SleepPlan.after(30));
    expect(person.timer.endsOwnShare, isTrue);
    person.wait(minutes: 30);
    expect(person.callId, isNull);
    expect(person.calls.watching.asked, ['close 7']);
    expect(person.calls.streaming.stops, 1);
  });

  run('leaving never opens the microphone or mutes', (person) {
    person.timer.set(const SleepPlan.after(30));
    final before = person.calls.state.value;
    person.wait(minutes: 29, seconds: 30);
    expect(person.calls.state.value, same(before));
  });

  run('tells the screens only when they have something new', (person) {
    person.timer.set(const SleepPlan.after(60));
    person.news = 0;
    person.wait(minutes: 58);
    // A set time shows no count.
    expect(person.news, 0);
    person.timer.set(const SleepPlan.quiet(60));
    person.news = 0;
    person.wait(minutes: 10);
    expect(person.news, 10);
  });

  run('keeps a phone awake for as long as it is set', (person) {
    person.wait(minutes: 5);
    expect(person.awake, isEmpty);
    person.timer.set(const SleepPlan.after(60));
    person.wait(minutes: 10);
    expect(person.awake, hasLength(11));
    // Each one lasts until after the next.
    expect(
      person.awake.toSet().single,
      greaterThan(const Duration(minutes: 1)),
    );
    person.timer.turnOff();
    person.wait(minutes: 10);
    expect(person.awake, hasLength(11));
  });

  run('offers what was used last, and an hour at first', (person) {
    expect(person.timer.last, const SleepPlan.after(60));
    for (final plan in const [
      SleepPlan.after(120),
      SleepPlan.at(1420),
      SleepPlan.quiet(15),
    ]) {
      person.timer.set(plan);
      expect(person.timer.last, plan);
    }
    for (final broken in [
      '',
      'after',
      'after 0',
      'at 1440',
      'nap 5',
      'quiet x',
    ]) {
      person.settings.setChoice('sleep_timer.last', broken);
      expect(person.timer.last, const SleepPlan.after(60), reason: broken);
    }
  });
}
