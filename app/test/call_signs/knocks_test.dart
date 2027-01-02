import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call_signs/knocks.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';

const _open = Channel(
  id: 'open',
  name: 'Lounge',
  kind: ChannelKind.voice,
  allowsVisitors: false,
  permissions: {'view_channel', 'connect', 'speak'},
);
const _private = Channel(
  id: 'staff',
  name: 'Staff room',
  kind: ChannelKind.voice,
  allowsVisitors: true,
  permissions: {'view_channel', 'speak'},
);
const _full = Channel(
  id: 'match',
  name: 'Match 2',
  kind: ChannelKind.voice,
  allowsVisitors: false,
  temporary: Temporary(maxPeople: 2),
  permissions: {'view_channel', 'connect', 'speak'},
);

const _conflict = ApiException(ApiProblem.conflict, 'That knock is over.');

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late Session session;
  late Knocks knocks;
  late List<KnockNews> news;

  void run(
    void Function(FakeAsync time) body, {
    bool triesLater = true,
    List<Channel> channels = const [_open, _private, _full],
  }) => fakeAsync((time) {
    api = FakeNull9Api();
    final server = api.serverList.first;
    api.serverList = [
      ServerDetails(
        id: server.id,
        name: server.name,
        seq: server.seq,
        channels: [...server.channels, ...channels],
        permissions: server.permissions,
      ),
    ];
    live = FakeLive();
    calls = FakeCallService();
    final voice = voiceFor(calls);
    session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: api.account,
      connectLive: live.connect,
      voice: voice,
      onEnded: (_) {},
      triesNext: () => true,
      triesLater: () => triesLater,
    );
    knocks = session.knocks;
    news = [];
    knocks.news.listen(news.add);
    session.start();
    time.flushMicrotasks();
    live.ready({'s1': 100});
    time.flushMicrotasks();
    api.log.clear();
    body(time);
    session.dispose();
    voice.dispose();
    time.flushMicrotasks();
  });

  void tell(FakeAsync time, Map<String, Map<String, Json>> inside) {
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': const <String>[],
      'calls': inside,
    });
    time.flushMicrotasks();
  }

  void push(FakeAsync time, Map<String, Object?> message) {
    live.push(message);
    time.flushMicrotasks();
  }

  void hear(
    FakeAsync time,
    String userId, {
    String channel = 'open',
    int seconds = 120,
  }) => push(time, {
    'type': 'knock',
    'channel_id': channel,
    'user_id': userId,
    'user_name': userId.toUpperCase(),
    'username': userId,
    'message': 'Hi',
    'seconds_left': seconds,
  });

  void letIn(FakeAsync time, String channel) => push(time, {
    'type': 'knock_let_in',
    'channel_id': channel,
    'by': benId,
    'seconds_left': 120,
  });

  void knock(FakeAsync time, Channel channel, [String message = '']) {
    unawaited(knocks.knock(channel, message));
    time.flushMicrotasks();
  }

  void join(FakeAsync time, Channel channel) {
    unawaited(session.joinCall(channel));
    time.flushMicrotasks();
  }

  Iterable<String> heard() => [
    for (final one in knocks.heard) one.knock.userId,
  ];
  Iterable<String> asked() =>
      api.log.where((one) => one.contains('knock') || one.startsWith('let in'));

  group('outside', () {
    test('one can knock where it is private or full, and nowhere else', () {
      run((time) {
        expect(knocks.reasonAt(_open), null);
        expect(knocks.reasonAt(_private), KnockReason.mayNotJoin);
        expect(knocks.reasonAt(_full), null);
        tell(time, {
          'match': {benId: {}, 'cleo': {}},
        });
        expect(knocks.reasonAt(_full), KnockReason.isFull);
        tell(time, {
          'match': {benId: {}, 'ann': {}},
        });
        expect(knocks.reasonAt(_full), null, reason: 'they are in there');
        expect(
          knocks.reasonAt(
            const Channel(
              id: 'staff',
              name: 'Staff room',
              kind: ChannelKind.voice,
              allowsVisitors: false,
            ),
          ),
          null,
          reason: 'it is switched off',
        );
        expect(
          knocks.reasonAt(
            const Channel(id: 'x', name: 'x', kind: ChannelKind.voice),
          ),
          null,
          reason: 'an older server',
        );
      });
      run((time) {
        expect(knocks.reasonAt(_private), null);
      }, triesLater: false);
    });

    test('a knock waits for two minutes, and then one can try again', () {
      run((time) {
        knock(time, _private, 'About the raid');
        expect(asked(), ['knock staff About the raid']);
        expect(knocks.ownAt('staff')!.phase, KnockPhase.waiting);
        expect(knocks.ownAt('open'), null);
        time.elapse(const Duration(seconds: 119));
        expect(knocks.ownAt('staff')!.left!.value, 1);
        time.elapse(const Duration(seconds: 1));
        expect(knocks.ownAt('staff')!.phase, KnockPhase.unanswered);
        expect(news, isEmpty);
        time.elapse(const Duration(minutes: 5));
        expect(knocks.ownAt('staff'), null);
      });
    });

    test('a refused knock says why', () {
      run((time) {
        api.knockFailure = const ApiException(
          ApiProblem.tooFast,
          'Too many requests.',
        );
        knock(time, _private);
        expect(knocks.ownAt('staff'), null);
        expect(knocks.problemAt('staff'), 'Too many requests.');
        expect(knocks.problemAt('open'), null);
        api.knockFailure = null;
        knock(time, _private);
        expect(knocks.problemAt('staff'), null);
      });
    });

    test('taking it back tells the server, and a late yes is ignored', () {
      run((time) {
        knock(time, _private);
        unawaited(knocks.takeBack());
        time.flushMicrotasks();
        expect(asked().last, 'take knock back staff');
        expect(knocks.ownAt('staff'), null);
        letIn(time, 'staff');
        expect(knocks.ownAt('staff'), null);
        expect(news, isEmpty);
      });
    });

    test('knocking elsewhere takes the first one back', () {
      run((time) {
        knock(time, _private);
        knock(time, _full);
        expect(asked(), [
          'knock staff ',
          'take knock back staff',
          'knock match ',
        ]);
        expect(knocks.ownAt('staff'), null);
        expect(knocks.ownAt('match')!.phase, KnockPhase.waiting);
      });
    });

    test('being let in joins nothing by itself, and ends', () {
      run((time) {
        tell(time, {
          'staff': {benId: {}},
        });
        knock(time, _private);
        letIn(time, 'staff');
        expect(knocks.ownAt('staff')!.phase, KnockPhase.letIn);
        expect(knocks.ownAt('staff')!.by, 'Ben');
        expect((news.single as WasLetIn).channel.id, 'staff');
        expect(session.callChannel, null);
        time.elapse(const Duration(minutes: 2));
        expect(knocks.ownAt('staff')!.phase, KnockPhase.tooLate);
      });
    });

    test('the call can end before they join it', () {
      run((time) {
        tell(time, {
          'staff': {benId: {}},
        });
        knock(time, _private);
        letIn(time, 'staff');
        tell(time, {});
        expect(knocks.ownAt('staff')!.phase, KnockPhase.callOver);
      });
    });

    test('a visit ends with the call, and the microphone starts off', () {
      run((time) {
        tell(time, {
          'staff': {benId: {}},
        });
        knock(time, _private);
        letIn(time, 'staff');
        unawaited(session.joinCall(_private, isMuted: true));
        time.flushMicrotasks();
        expect(session.callChannel!.id, 'staff');
        expect(session.isVisiting, true);
        expect(calls.state.value.isMuted, true);
        expect(knocks.ownAt('staff'), null);
        expect(asked(), isNot(contains('knocks staff')));
        hear(time, 'dax', channel: 'staff');
        expect(heard(), isEmpty, reason: 'visitors let nobody in');
        unawaited(session.leaveCall());
        time.flushMicrotasks();
        expect(session.isVisiting, false);
        expect(knocks.ownAt('staff')!.phase, KnockPhase.left);
      });
    });

    test('a lost connection asks what was missed', () {
      run((time) {
        tell(time, {
          'staff': {benId: {}},
        });
        knock(time, _private);
        time.elapse(const Duration(seconds: 20));
        api.ownKnockNow = (letInBy: benId, secondsLeft: 60);
        knocks.reconnected();
        time.flushMicrotasks();
        expect(knocks.ownAt('staff')!.phase, KnockPhase.letIn);
        expect(knocks.ownAt('staff')!.left!.value, 60);
      });
    });

    test('a knock that the server forgot looks like one without an answer', () {
      run((time) {
        knock(time, _private);
        knocks.reconnected();
        time.flushMicrotasks();
        expect(knocks.ownAt('staff')!.phase, KnockPhase.waiting);
        time.elapse(const Duration(minutes: 2));
        expect(knocks.ownAt('staff')!.phase, KnockPhase.unanswered);
      });
    });
  });

  group('inside', () {
    test('knocks show in their order, and end after their time', () {
      run((time) {
        join(time, _open);
        hear(time, 'dax', seconds: 60);
        hear(time, 'eve');
        hear(time, 'dax');
        hear(time, 'fay', channel: 'staff');
        expect(heard(), ['dax', 'eve']);
        expect(news.length, 2);
        time.elapse(const Duration(minutes: 1));
        expect(heard(), ['eve']);
        expect(knocks.note, null);
      });
    });

    test('nothing shows without the switch', () {
      run((time) {
        join(time, _open);
        hear(time, 'dax');
        expect(heard(), isEmpty);
        expect(asked(), isEmpty);
      }, triesLater: false);
    });

    test('someone who joins hears of those who wait already', () {
      run((time) {
        api.knocking = [
          const Knock(
            userId: 'dax',
            name: 'Dax',
            username: 'dax',
            message: '',
            secondsLeft: 30,
          ),
        ];
        join(time, _open);
        expect(asked(), ['knocks open']);
        expect(heard(), ['dax']);
        api.knocking = [];
        knocks.reconnected();
        time.flushMicrotasks();
        expect(heard(), isEmpty, reason: 'it ended meanwhile');
      });
    });

    test('"Not now" asks the server nothing', () {
      run((time) {
        join(time, _open);
        api.log.clear();
        hear(time, 'dax');
        knocks.notNow('dax');
        expect(heard(), isEmpty);
        expect(api.log, isEmpty);
        hear(time, 'dax');
        expect(heard(), isEmpty);
        // They put it away, so who let Dax in is no news for them.
        push(time, {
          'type': 'knock_ended',
          'channel_id': 'open',
          'user_id': 'dax',
          'by': benId,
        });
        expect(knocks.note, null);
        hear(time, 'dax');
        expect(heard(), ['dax'], reason: 'a new knock');
      });
    });

    test('letting in takes the knock away', () {
      run((time) {
        join(time, _open);
        hear(time, 'dax');
        unawaited(knocks.letIn('dax'));
        expect(knocks.heard.single.isLetIn, true);
        time.flushMicrotasks();
        expect(asked().last, 'let in open dax');
        expect(heard(), isEmpty);
        expect(knocks.note, null);
      });
    });

    test('a failure keeps it, to try again', () {
      run((time) {
        join(time, _open);
        hear(time, 'dax');
        api.knockFailure = ApiException.offline;
        unawaited(knocks.letIn('dax'));
        time.flushMicrotasks();
        expect(knocks.heard.single.hasFailed, true);
        expect(knocks.heard.single.isLetIn, false);
      });
    });

    test('says who was faster, for five seconds', () {
      run((time) {
        join(time, _open);
        hear(time, 'dax');
        api.knockFailure = _conflict;
        unawaited(knocks.letIn('dax'));
        time.flushMicrotasks();
        push(time, {
          'type': 'knock_ended',
          'channel_id': 'open',
          'user_id': 'dax',
          'by': benId,
        });
        expect(heard(), isEmpty);
        expect(knocks.note, 'Ben let DAX in');
        time.elapse(const Duration(seconds: 5));
        expect(knocks.note, null);
      });
    });

    test('a knock that is over goes away, also without news of it', () {
      run((time) {
        join(time, _open);
        hear(time, 'dax');
        api.knockFailure = _conflict;
        unawaited(knocks.letIn('dax'));
        time.elapse(const Duration(seconds: 1));
        expect(heard(), isEmpty);
      });
    });

    test('leaving the call forgets them', () {
      run((time) {
        join(time, _open);
        hear(time, 'dax');
        unawaited(session.leaveCall());
        time.flushMicrotasks();
        expect(heard(), isEmpty);
      });
    });
  });
}
