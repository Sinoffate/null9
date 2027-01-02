import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/waiting_list/call_waiting_list.dart';
import 'package:null9/waiting_list/followed_list.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';
import '../permissions/open_app.dart' show people;
import 'fake_waiting_list_api.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late Session session;
  var triesLater = true;

  CallWaitingList waiting() => session.waiting;
  FakeWaitingListApi lists() => api.waitingLists;

  void serve({
    bool isNew = true,
    Set<String> may = FakeNull9Api.everything,
    Temporary? temporary,
  }) => api.serverList = [
    ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      permissions: may,
      hasWaitingList: isNew,
      channels: [
        Channel(
          id: 'workshop',
          name: 'Workshop',
          kind: ChannelKind.voice,
          permissions: may,
          temporary: temporary,
        ),
      ],
    ),
  ];

  Future<void> start() async {
    live = FakeLive();
    final voice = voiceFor(FakeCallService());
    session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: api.account,
      connectLive: live.connect,
      voice: voice,
      onEnded: (_) {},
      triesLater: () => triesLater,
    );
    addTearDown(() {
      session.dispose();
      voice.dispose();
    });
    session.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  }

  Future<void> join() async {
    await session.joinCall(session.server!.channels.single);
    await pumpEventQueue();
  }

  Future<void> hear(Json? list, {bool isTurn = false}) async {
    live.push(waitingNews(list, isTurn: isTurn));
    await pumpEventQueue();
  }

  Future<void> begin([Json? list]) async {
    if (list != null) lists().lists['workshop'] = list;
    await start();
    await join();
    api.log.clear();
  }

  setUp(() {
    triesLater = true;
    api = FakeNull9Api()..memberList = people;
    serve();
  });

  group('Is offered', () {
    test('in a call, and gone with it', () async {
      await begin(waitingJson(playing: ['tess']));
      expect(waiting().isOffered, isTrue);
      expect(waiting().list!.playing.single.userId, 'tess');
      await session.leaveCall();
      await pumpEventQueue();
      expect(waiting().isOffered, isFalse);
      expect(waiting().list, isNull);
    });

    test('not without the switch, and asks for nothing', () async {
      triesLater = false;
      await start();
      await join();
      expect(waiting().isOffered, isFalse);
      expect(api.log, isNot(contains(startsWith('waiting'))));
    });

    test('not on an older server', () async {
      serve(isNew: false);
      await start();
      await join();
      expect(waiting().isOffered, isFalse);
      expect(api.log, isNot(contains(startsWith('waiting'))));
    });

    test('not in the channel of a team', () async {
      serve(temporary: const Temporary(splitFrom: 'lobby'));
      await start();
      await join();
      expect(waiting().isOffered, isFalse);
    });
  });

  test('a list of another channel changes nothing', () async {
    await begin();
    live.push(
      waitingNews(waitingJson(playing: ['tess']), channel: 'elsewhere'),
    );
    await pumpEventQueue();
    expect(waiting().list, isNull);
  });

  test('what was missed is loaded after a lost connection', () async {
    await begin(waitingJson(playing: ['tess']));
    lists().lists['workshop'] = waitingJson(playing: ['mako'], step: 'step-2');
    live.push({'type': 'resync', 'server_id': 's1', 'seq': 120});
    await pumpEventQueue();
    expect(waiting().list!.playing.single.userId, 'mako');
    // Nobody was there when it happened, so it is no news.
    expect(waiting().note, isNull);
  });

  test('a live update wins over an answer from before', () async {
    await begin(waitingJson(playing: ['tess']));
    final hold = lists().holdShow = Completer<void>();
    final load = FollowedList(session, 'workshop');
    addTearDown(load.dispose);
    await hear(waitingJson(playing: ['mako'], step: 'step-2'));
    hold.complete();
    await pumpEventQueue();
    expect(load.list!.playing.single.userId, 'mako');
  });

  test('tries again when the list can not be loaded', () async {
    await begin(waitingJson(playing: ['tess']));
    lists().missingAnswers = 2;
    final load = FollowedList(
      session,
      'workshop',
      retryAfter: const Duration(milliseconds: 1),
    );
    addTearDown(load.dispose);
    await pumpEventQueue();
    expect(load.isLoaded, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(load.list!.playing.single.userId, 'tess');
  });

  group('Joining', () {
    test('is asked of everyone else in the call, once', () async {
      await begin();
      await hear(waitingJson(playing: ['tess']));
      expect(waiting().isAsking, isTrue);
      expect(waiting().question, 'Tess started a waiting list');
      waiting().decline();
      expect(waiting().isAsking, isFalse);
      await hear(waitingJson(playing: ['tess', 'mako']));
      expect(waiting().isAsking, isFalse);
      // Another list is another question.
      await hear(null);
      await hear(waitingJson(playing: ['mako']));
      expect(waiting().isAsking, isTrue);
      expect(waiting().question, 'Mako started a waiting list');
    });

    test('names nobody where that is not known', () async {
      await begin(waitingJson(playing: ['mako', 'tess']));
      expect(waiting().question, 'This call has a waiting list');
    });

    test('is not asked of whoever started it', () async {
      await begin();
      await hear(waitingJson(playing: ['ann']));
      expect(waiting().isAsking, isFalse);
    });

    test('is not asked without the permission to write', () async {
      serve(may: const {'view_channel', 'connect', 'speak'});
      await begin(waitingJson(playing: ['tess']));
      expect(waiting().isAsking, isFalse);
      expect(waiting().mayTakePart, isFalse);
    });

    test('is not asked again of someone who left the list', () async {
      await begin(waitingJson(playing: ['tess', 'ann']));
      await waiting().leave();
      await hear(waitingJson(playing: ['tess']));
      expect(api.log, ['waiting leave workshop']);
      expect(waiting().isAsking, isFalse);
    });
  });

  group('The own turn', () {
    Future<void> comeIn() => hear(
      waitingJson(
        playing: ['mako 1', 'ann?'],
        waiting: ['tess'],
        next: ['tess'],
        seats: 2,
        step: 'step-2',
        last: ('round_over', 'mako'),
      ),
      isTurn: true,
    );

    setUp(
      () => begin(
        waitingJson(playing: ['tess', 'mako'], waiting: ['ann'], seats: 2),
      ),
    );

    test('says who made way, until the person answers', () async {
      expect(waiting().turn, isNull);
      await comeIn();
      final turn = waiting().turn!;
      expect(turn.whoWentOut, 'Tess went out.');
      expect((turn.channel, turn.seats), ('Workshop', 2));
      // The same one, whatever else happens on the list.
      await hear(
        waitingJson(playing: ['mako 1', 'ann?'], seats: 3, step: 'step-3'),
      );
      expect(waiting().turn, same(turn));
      await waiting().answer(isIn: true);
      expect(api.log, ['waiting in workshop']);
      await hear(
        waitingJson(playing: ['mako 1', 'ann'], seats: 3, step: 'step-3'),
      );
      expect(waiting().turn, isNull);
    });

    test('"Not now" holds until the person is back', () async {
      await comeIn();
      await waiting().answer(isIn: false);
      await hear(
        waitingJson(
          playing: ['mako 1', 'tess?'],
          waiting: ['ann-'],
          seats: 2,
          step: 'step-2',
        ),
      );
      expect(waiting().turn, isNull);
      expect(waiting().isSittingOut, isTrue);
      expect(waiting().ownPlace, 1);
      await waiting().comeBack();
      expect(api.log, [
        'waiting sit out workshop true',
        'waiting sit out workshop false',
      ]);
    });
  });

  test('a turn from before this device joined is still one', () async {
    await begin(waitingJson(playing: ['tess', 'ann?'], seats: 2));
    expect(waiting().turn, isNotNull);
    expect(waiting().turn!.whoWentOut, isEmpty);
  });

  group('What just happened', () {
    Future<void> after(Json now) async {
      await begin(
        waitingJson(
          playing: ['tess', 'mako'],
          waiting: ['vee', 'ann'],
          next: ['vee'],
          seats: 2,
        ),
      );
      await hear(now);
    }

    for (final (name, now, text) in [
      (
        'someone ended the round',
        waitingJson(
          playing: ['mako 1', 'vee?'],
          waiting: ['ann', 'tess'],
          step: 'step-2',
          last: ('round_over', 'mako'),
        ),
        'Mako ended the round. Vee plays, and Tess waits.',
      ),
      (
        'nobody could come in',
        waitingJson(
          playing: ['tess 1', 'mako 1'],
          waiting: ['vee', 'ann'],
          step: 'step-2',
          last: ('round_over', 'mako'),
        ),
        'Mako ended the round. Nobody changes.',
      ),
      (
        'two came in',
        waitingJson(
          playing: ['vee?', 'ann?'],
          waiting: ['tess', 'mako'],
          step: 'step-2',
          last: ('round_over', 'tess'),
        ),
        'Tess ended the round. You and Vee play, and Tess and Mako wait.',
      ),
      (
        'someone who plays sits out',
        waitingJson(playing: ['tess', 'vee?'], waiting: ['mako-', 'ann']),
        'Mako sits out. Vee plays.',
      ),
      (
        'someone was replaced',
        waitingJson(
          playing: ['tess', 'vee?'],
          waiting: ['mako-', 'ann'],
          step: 'step-2',
          last: ('replaced', 'tess'),
        ),
        'Mako sits out. Vee plays.',
      ),
      (
        'someone who played left the list',
        waitingJson(playing: ['tess', 'vee?'], waiting: ['ann']),
        'Mako is off the list. Vee plays.',
      ),
      (
        'someone took a step back',
        waitingJson(
          playing: ['tess', 'mako'],
          waiting: ['vee', 'ann'],
          step: 'step-2',
          last: ('taken_back', 'tess'),
        ),
        'Tess took the last step back.',
      ),
      (
        'the numbers changed',
        waitingJson(
          playing: ['tess', 'mako'],
          waiting: ['vee', 'ann'],
          seats: 2,
          change: 2,
          step: 'step-2',
          last: ('changed', 'tess'),
        ),
        'Tess changed the numbers: 2 can play, and 2 change after a round.',
      ),
      (
        'someone joined the line',
        waitingJson(playing: ['tess', 'mako'], waiting: ['vee', 'ann', 'dax']),
        null,
      ),
    ]) {
      test('is said when $name', () async {
        await after(now);
        expect(waiting().note?.text, text);
      });
    }

    test('can be taken back from there, once', () async {
      await after(
        waitingJson(
          playing: ['mako', 'vee?'],
          waiting: ['ann', 'tess'],
          step: 'step-2',
          last: ('round_over', 'mako'),
        ),
      );
      expect(waiting().mayTakeNoteBack, isTrue);
      expect(waiting().lastStepAt, isNotNull);
      await waiting().takeBack();
      expect(api.log, ['waiting take back workshop step-2']);
    });

    test('goes after 10 seconds', () {
      fakeAsync((async) {
        unawaited(
          after(
            waitingJson(
              playing: ['mako', 'vee?'],
              waiting: ['ann', 'tess'],
              step: 'step-2',
              last: ('round_over', 'mako'),
            ),
          ),
        );
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 9));
        expect(waiting().note, isNotNull);
        async.elapse(const Duration(seconds: 2));
        expect(waiting().note, isNull);
      });
    });
  });

  group('"Round over"', () {
    const clash = ApiException(ApiProblem.conflict, 'Someone was faster.');
    final before = waitingJson(
      playing: ['tess', 'ann'],
      waiting: ['vee'],
      next: ['vee'],
      seats: 2,
    );

    test('goes along with the step that the person saw', () async {
      await begin(before);
      expect(await waiting().endRound(), isTrue);
      expect(api.log, ['waiting round over workshop step-1']);
    });

    test('of two people at the same moment counts once', () async {
      await begin(before);
      lists()
        ..failure = clash
        ..lists['workshop'] = waitingJson(
          playing: ['ann', 'vee?'],
          waiting: ['tess'],
          step: 'step-2',
          last: ('round_over', 'tess'),
        );
      expect(await waiting().endRound(), isFalse);
      expect(waiting().note!.text, 'Tess ended the round already.');
      // It is not sent again with the new step.
      expect(
        api.log.where((one) => one.startsWith('waiting round')),
        hasLength(1),
      );
    });

    test('that the server refuses for another reason says so', () async {
      await begin(before);
      lists().failure = clash;
      await expectLater(waiting().endRound(), throwsA(clash));
      expect(waiting().note, isNull);
    });
  });

  test('only someone who plays can take another one instead', () async {
    await begin(
      waitingJson(playing: ['ann', 'tess?', 'mako'], next: ['vee'], seats: 3),
    );
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': <String>[],
      'calls': {
        'workshop': {
          for (final id in ['ann', 'tess', 'mako']) id: <String, Object>{},
        },
      },
    });
    await pumpEventQueue();
    String? instead(String id) =>
        waiting().insteadOf(waiting().list!.player(id)!);
    expect(instead('tess'), 'vee');
    expect(instead('mako'), isNull);
    expect(instead('ann'), isNull);
    // Mako said yes, and then left the call.
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': <String>[],
      'calls': {
        'workshop': {
          for (final id in ['ann', 'tess']) id: <String, Object>{},
        },
      },
    });
    await pumpEventQueue();
    expect(instead('mako'), 'vee');
    await hear(waitingJson(playing: ['mako'], waiting: ['ann'], next: ['ann']));
    expect(instead('mako'), isNull);
  });
}
