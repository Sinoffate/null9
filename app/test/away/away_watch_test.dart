import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/away/away_watch.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_voice.dart';

const _workshop = Channel(
  id: 'workshop',
  name: 'Workshop',
  kind: ChannelKind.voice,
  permissions: FakeNull9Api.everything,
);
const _away = Channel(
  id: 'away',
  name: 'Away',
  kind: ChannelKind.voice,
  permissions: FakeNull9Api.everything,
);

ServerDetails _server({
  List<Channel> channels = const [_workshop, _away],
  Away? away = const Away(channelId: 'away', minutes: 20),
}) => ServerDetails(
  id: 's1',
  name: 'nullHybrid',
  seq: 100,
  channels: channels,
  away: away,
);

CallState _call({bool isTalking = false, bool isSharing = false}) => CallState(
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
  shares: [
    if (isSharing)
      const CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
  ],
);

/// Someone in a call, on a clock that the test moves.
class _Person {
  _Person(this.time, {ServerDetails? server}) {
    api.serverList = [server ?? _server()];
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
    watch = AwayWatch(
      session: session,
      idleTime: () async {
        readings++;
        final since = lastInput;
        return since == null ? null : time.elapsed - since;
      },
      askStillThere: () => sounds++,
    );
    join('workshop');
  }

  final FakeAsync time;
  final api = FakeNull9Api();
  final live = FakeLive();
  final calls = FakeCallService();
  late final Session session;
  late final AwayWatch watch;
  int readings = 0;
  int sounds = 0;

  /// Null where the system does not say.
  Duration? lastInput = Duration.zero;

  void settle() => time.elapse(const Duration(milliseconds: 1));
  void wait({int minutes = 0, int seconds = 0}) =>
      time.elapse(Duration(minutes: minutes, seconds: seconds));
  void use() => lastInput = time.elapsed;

  void join(String id) {
    session.joinCall(session.server!.channels.firstWhere((c) => c.id == id));
    settle();
    calls.state.value = _call();
    use();
  }

  void talk() => calls.state
    ..value = _call(isTalking: true)
    ..value = _call();

  String? get callId => session.callChannel?.id;

  void close() {
    watch.dispose();
    session.dispose();
    settle();
  }
}

void main() {
  void run(
    String about,
    void Function(_Person person) body, {
    ServerDetails? server,
  }) => test(about, () {
    fakeAsync((time) {
      final person = _Person(time, server: server);
      body(person);
      person.close();
      expect(time.pendingTimers, isEmpty);
    });
  });

  run('leaves someone alone while they stream', (person) {
    final streaming = person.calls.streaming.state;
    streaming.value = const StreamState(phase: StreamPhase.live);
    person.wait(minutes: 60);
    expect(person.readings, 0);
    expect(person.callId, 'workshop');
    // Afterwards the time counts anew.
    streaming.value = const StreamState();
    person.wait(minutes: 18);
    expect(person.watch.secondsLeft, isNull);
    person.wait(minutes: 2, seconds: 5);
    expect(person.callId, 'away');
  });

  run('waits 5 minutes, even if the server says less', (person) {
    person.wait(minutes: 3, seconds: 55);
    expect(person.readings, 0);
    expect(person.watch.secondsLeft, isNull);
    person.wait(seconds: 6);
    expect(person.watch.secondsLeft, isNotNull);
    expect(person.callId, 'workshop');
    person.wait(seconds: 61);
    expect(person.callId, 'away');
    expect(person.session.movedAway!.minutes, 5);
  }, server: _server(away: const Away(channelId: 'away', minutes: 1)));

  run('asks a minute before, and then moves this device, muted', (person) {
    person.wait(minutes: 18, seconds: 55);
    expect(person.watch.secondsLeft, isNull);
    expect(person.readings, 0);
    person.wait(seconds: 6);
    expect(person.watch.secondsLeft, greaterThan(55));
    expect(person.sounds, 1);
    person.wait(seconds: 50);
    expect(person.callId, 'workshop');
    person.wait(seconds: 12);
    expect(person.callId, 'away');
    expect(person.calls.state.value.isMuted, isTrue);
    expect(person.watch.secondsLeft, isNull);
    final moved = person.session.movedAway!;
    expect(
      (moved.from.id, moved.to.id, moved.minutes),
      ('workshop', 'away', 20),
    );
    expect(person.sounds, 1);
    expect(person.api.log.where((line) => line == 'call away'), hasLength(1));
    // Nobody is moved out of the away channel.
    person.wait(minutes: 60);
    expect(person.callId, 'away');
    expect(person.sounds, 1);
  });

  run('leaves someone alone who plays without talking', (person) {
    for (var i = 0; i < 60; i++) {
      person
        ..wait(minutes: 1)
        ..use();
    }
    expect(person.callId, 'workshop');
    expect(person.sounds, 0);
    // It reads this no more often than it has to.
    expect(person.readings, lessThan(10));
  });

  run('leaves someone alone who talks without touching anything', (person) {
    for (var i = 0; i < 12; i++) {
      person
        ..wait(minutes: 10)
        ..talk();
    }
    expect(person.callId, 'workshop');
    expect(person.sounds, 0);
  });

  run('never moves anyone when the system does not say', (person) {
    person
      ..lastInput = null
      ..wait(minutes: 180);
    expect(person.callId, 'workshop');
    expect(person.sounds, 0);
  });

  run('closes the question once the person does something', (person) {
    for (final act in [
      person.use,
      person.talk,
      person.watch.iAmHere,
      () => person.lastInput = null,
    ]) {
      person
        ..use()
        ..watch.iAmHere()
        ..wait(minutes: 19, seconds: 30);
      expect(person.watch.secondsLeft, isNotNull);
      act();
      person.wait(seconds: 2);
      expect(person.watch.secondsLeft, isNull);
      person.wait(minutes: 1);
      expect(person.callId, 'workshop');
    }
  });

  run('does not move someone who shares a screen', (person) {
    person.calls.state.value = _call(isSharing: true);
    person.wait(minutes: 60);
    expect(person.callId, 'workshop');
    // Sharing counts as being there.
    person.calls.state.value = _call();
    person.wait(minutes: 10);
    expect(person.sounds, 0);
  });

  for (final (about, server) in [
    ('the setting is off', _server(away: null)),
    (
      'the channel was deleted',
      _server(away: const Away(channelId: null, minutes: 20)),
    ),
    (
      'the person may not join the channel',
      _server(
        channels: [
          _workshop,
          const Channel(
            id: 'away',
            name: 'Away',
            kind: ChannelKind.voice,
            permissions: {'view_channel'},
          ),
        ],
      ),
    ),
  ]) {
    run('does nothing when $about', server: server, (person) {
      person.wait(minutes: 60);
      expect(person.callId, 'workshop');
      expect(person.readings, 0);
      expect(person.sounds, 0);
    });
  }

  run(
    'follows a setting that changes during the call',
    server: _server(away: null),
    (person) {
      person.wait(minutes: 30);
      person.api.serverList = [
        _server(away: const Away(channelId: 'away', minutes: 5)),
      ];
      person.live.event('server_updated', 101);
      person.wait(minutes: 3);
      expect(person.sounds, 0);
      person.wait(minutes: 3);
      expect(person.callId, 'away');
    },
  );

  run('offers the way back, still muted', (person) {
    person.wait(minutes: 21);
    expect(person.session.wayBack!.id, 'workshop');
    person.session.leaveAway();
    person.settle();
    expect(person.callId, 'workshop');
    expect(person.calls.state.value.isMuted, isTrue);
    expect(person.session.movedAway, isNull);
  });

  run('has no way back to a channel that is gone', (person) {
    person.wait(minutes: 21);
    person.api.serverList = [
      _server(channels: const [_away]),
    ];
    person.live.event('channels_changed', 101);
    person.settle();
    expect(person.session.movedAway, isNotNull);
    expect(person.session.wayBack, isNull);
  });

  run('forgets the move after leaving or staying', (person) {
    person.wait(minutes: 21);
    person.session.stayAway();
    expect(person.session.movedAway, isNull);
    expect(person.callId, 'away');
    person
      ..join('workshop')
      ..wait(minutes: 21);
    expect(person.session.movedAway, isNotNull);
    person.session.leaveCall();
    person.settle();
    expect(person.session.movedAway, isNull);
  });

  run('stays in the call when the server refuses, and asks again later', (
    person,
  ) {
    person.api.callFailure = ApiException.offline;
    person.wait(minutes: 21);
    expect(person.callId, 'workshop');
    expect(person.session.callNotice, isNull);
    person.wait(minutes: 10);
    expect(person.sounds, 1);
  });

  run('says why the call ended when the away channel could not be joined', (
    person,
  ) {
    person.wait(minutes: 19, seconds: 30);
    person.calls.joinError = const CallException('No network.');
    person.wait(minutes: 1);
    expect(person.callId, isNull);
    expect(person.session.callNotice, contains('You were quiet'));
    expect(person.session.callNotice, contains('No network.'));
    expect(person.session.callToRetry!.id, 'workshop');
  });
}
