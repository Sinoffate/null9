import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/aside/step_aside.dart';
import 'package:null9/call/whispers.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late Session session;
  late StepAside aside;
  late List<String> news;

  /// Runs [body] in a call with Bo and Cy.
  void inCall(
    void Function(FakeAsync time) body, {
    bool triesLater = true,
    bool hasAside = true,
    bool showsWhispers = true,
    Set<String> permissions = const {
      'view_channel',
      'connect',
      'speak',
      'whisper',
    },
  }) => fakeAsync((time) {
    api = FakeNull9Api()
      ..grant = CallGrant(
        url: FakeNull9Api().grant.url,
        token: FakeNull9Api().grant.token,
        hasAside: hasAside,
      );
    api.memberList = [
      ...api.memberList,
      const Member(id: 'bo', username: 'bo', displayName: 'Bo'),
      const Member(id: 'cy', username: 'cy', displayName: 'Cy'),
    ];
    final server = api.serverList.first;
    api.serverList = [
      ServerDetails(
        id: server.id,
        name: server.name,
        seq: server.seq,
        channels: [
          ...server.channels,
          Channel(
            id: 'lounge',
            name: 'Lounge',
            kind: ChannelKind.voice,
            permissions: permissions,
          ),
        ],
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
    )..showsWhispers = showsWhispers;
    aside = session.aside;
    news = [];
    aside.news.listen((one) => news.add(one.words));
    session.start();
    time.flushMicrotasks();
    live.ready({'s1': 100});
    time.flushMicrotasks();
    session.joinCall(
      session.server!.channels.firstWhere((one) => one.id == 'lounge'),
    );
    time.flushMicrotasks();
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': const <String>[],
      'calls': {
        'lounge': {
          session.account.id: <String, Object?>{},
          'bo': <String, Object?>{},
          'cy': <String, Object?>{},
          'dee': {'aside': true},
        },
      },
    });
    time.flushMicrotasks();
    body(time);
    session.dispose();
    voice.dispose();
    time.flushMicrotasks();
  });

  /// Says how things stand, as the server does.
  void tell(
    FakeAsync time, {
    Set<String>? inside,
    Set<String> waiting = const {},
    String id = 'corner',
    List<Json> asks = const [],
  }) {
    live.push({
      'type': 'aside',
      'channel_id': 'lounge',
      'mine': inside == null
          ? null
          : {
              'id': id,
              'inside': [session.account.id, ...inside],
              'waiting': waiting.toList(),
            },
      'asks': asks,
    });
    time.flushMicrotasks();
  }

  void tellEnd(FakeAsync time, String reason) {
    live.push({
      'type': 'aside_ended',
      'channel_id': 'lounge',
      'id': 'corner',
      'reason': reason,
    });
    tell(time);
  }

  Json askOf(String by, {List<String> others = const [], int left = 60}) => {
    'id': 'corner',
    'by': by,
    'people': [by, session.account.id, ...others],
    'seconds_left': left,
  };

  Iterable<String> asked() => api.log.where((one) => one.contains('aside '));

  /// Bo says yes to this person.
  void goWithBo(FakeAsync time) {
    aside.ask({'bo'});
    time.flushMicrotasks();
    tell(time, inside: {}, waiting: {'bo'});
    tell(time, inside: {'bo'});
    calls.showAside();
    time.flushMicrotasks();
  }

  test('is offered only where it works', () {
    inCall((time) {
      expect(aside.isOffered, isTrue);
      // Dee is aside with someone else.
      expect(aside.candidates, {'bo', 'cy'});
      session.leaveCall();
      time.flushMicrotasks();
      expect(aside.isOffered, isFalse);
    });
    inCall((time) => expect(aside.isOffered, isFalse), triesLater: false);
    inCall((time) => expect(aside.isOffered, isFalse), hasAside: false);
    // An app that can't show who whispers, as on a phone.
    inCall((time) => expect(aside.isOffered, isFalse), showsWhispers: false);
    inCall(
      (time) => expect(aside.isOffered, isFalse),
      permissions: const {'view_channel', 'connect', 'speak'},
    );
  });

  test('the call hears this person until someone comes', () {
    inCall((time) {
      aside.ask({'bo', 'cy'});
      time.flushMicrotasks();
      expect(asked(), ['ask aside lounge bo cy']);
      tell(time, inside: {}, waiting: {'bo', 'cy'});
      expect(aside.isWaiting, isTrue);
      expect(aside.waiting, {'bo', 'cy'});
      expect(calls.whisperLog, isEmpty);

      tell(time, inside: {'bo'}, waiting: {'cy'});
      expect(calls.whisperLog, ['aside bo']);
      expect((aside.isWaiting, aside.isAside), (false, true));
      tell(time, inside: {'bo', 'cy'});
      expect(calls.whisperLog, ['aside bo', 'aside bo cy']);
      // Bo went back.
      tell(time, inside: {'cy'});
      expect(calls.whisperLog.last, 'aside cy');
      expect(news, [
        'You stepped aside with Bo. The call does not hear you',
        'Cy came along',
        'Bo went back to the call',
      ]);
    });
  });

  test('only those whom this person agreed to ever hear them', () {
    inCall((time) {
      api.notAsked = {'cy'};
      aside.ask({'bo', 'cy'});
      time.flushMicrotasks();
      expect(aside.notAsked, {'cy'});
      // Nobody asked them, whatever the server says.
      tell(time, inside: {'bo', 'cy', 'eve'});
      expect(calls.whisperLog, ['aside bo']);
      expect(aside.people, {'bo'});
    });
    inCall((time) {
      tell(
        time,
        asks: [
          askOf('bo', others: ['cy']),
        ],
      );
      aside.answer(aside.asks.single, yes: true);
      time.flushMicrotasks();
      tell(time, inside: {'bo', 'eve'});
      expect(calls.whisperLog, ['aside bo']);
    });
  });

  test('a server can not put someone aside who did not say yes', () {
    inCall((time) {
      tell(time, inside: {'bo'});
      expect(calls.whisperLog, isEmpty);
      expect(aside.isAside, isFalse);
      // It is told that they are not there.
      expect(api.log, contains('come back lounge'));
    });
    inCall((time) {
      tell(time, asks: [askOf('bo')]);
      aside.answer(aside.asks.single, yes: false);
      time.flushMicrotasks();
      tell(time, inside: {'bo'});
      expect(calls.whisperLog, isEmpty);
    });
  });

  test('a question waits for an answer, and ends by itself', () {
    inCall((time) {
      tell(
        time,
        asks: [
          askOf('bo', others: ['cy'], left: 5),
        ],
      );
      expect(news, ['Bo asks you to step aside']);
      final ask = aside.asks.single;
      expect(ask.by, 'bo');
      expect(aside.othersIn(ask), {'cy'});
      // The same again is no news.
      tell(
        time,
        asks: [
          askOf('bo', others: ['cy'], left: 4),
        ],
      );
      expect(news, hasLength(1));
      time.elapse(const Duration(seconds: 6));
      expect(aside.asks, isEmpty);
    });
    inCall((time) {
      tell(time, asks: [askOf('bo')]);
      aside.answer(aside.asks.single, yes: false);
      // It is gone at once.
      expect(aside.asks, isEmpty);
      time.flushMicrotasks();
      expect(asked(), ['answer aside lounge corner false']);
      expect(calls.whisperLog, isEmpty);
    });
    inCall((time) {
      tell(time, asks: [askOf('bo')]);
      api.asideFailure = const ApiException(
        ApiProblem.conflict,
        'That question is over.',
      );
      aside.answer(aside.asks.single, yes: true);
      time.flushMicrotasks();
      expect(aside.problem, 'That question is over.');
      tell(time, inside: {'bo'});
      expect(calls.whisperLog, isEmpty);
    });
  });

  test('an app that can not do it says no at once', () {
    inCall((time) {
      tell(time, asks: [askOf('bo')]);
      time.flushMicrotasks();
      expect(aside.asks, isEmpty);
      expect(news, isEmpty);
      expect(asked(), ['answer aside lounge corner false']);
      tell(time, asks: [askOf('bo')]);
      time.flushMicrotasks();
      expect(asked(), hasLength(1));
    }, showsWhispers: false);
  });

  test('going back leaves the microphone as it was', () {
    inCall((time) {
      goWithBo(time);
      aside.comeBack();
      expect(calls.whisperLog.last, 'back true');
      time.flushMicrotasks();
      expect(api.log, contains('come back lounge'));
      expect(calls.state.value.isMuted, isFalse);
      expect((aside.isAside, aside.note), (false, null));
      // What the server said before it knew.
      final before = calls.whisperLog.length;
      tell(time, inside: {'bo'});
      expect(calls.whisperLog, hasLength(before));
      tell(time);
      expect(aside.note, isNull);
    });
  });

  test('whoever did not go back themselves is muted, and told so', () {
    for (final (reason, note) in [
      ('alone', AsideNote.alone),
      ('removed', AsideNote.removed),
    ]) {
      inCall((time) {
        goWithBo(time);
        tellEnd(time, reason);
        expect(calls.whisperLog.last, 'back false');
        expect(calls.state.value.isMuted, isTrue);
        expect(aside.note, note);
        expect(news.last, endsWith('You are muted'));
        // It is there until they read it or unmute.
        time.elapse(const Duration(minutes: 5));
        expect(aside.note, note);
        calls.setMuted(false);
        time.flushMicrotasks();
        expect(aside.note, isNull);
      });
    }
  });

  test('nobody came, and nothing changed for the microphone', () {
    inCall((time) {
      aside.ask({'bo'});
      time.flushMicrotasks();
      tell(time, inside: {}, waiting: {'bo'});
      tellEnd(time, 'nobody_came');
      expect(aside.note, AsideNote.nobodyCame);
      expect(calls.whisperLog, isEmpty);
      expect(calls.state.value.isMuted, isFalse);
      time.elapse(const Duration(seconds: 11));
      expect(aside.note, isNull);
    });
  });

  test('a fault ends it, with the microphone closed', () {
    // The keys failed for good.
    inCall((time) {
      goWithBo(time);
      calls.showAside(isReady: false, problem: WhisperProblem.failed);
      time.flushMicrotasks();
      expect(calls.whisperLog.last, 'back false');
      expect(aside.note, AsideNote.broke);
      expect(calls.state.value.isMuted, isTrue);
      expect(api.log, contains('come back lounge'));
    });
    // Nobody can hear them for too long.
    inCall((time) {
      goWithBo(time);
      calls.showAside(isReady: false);
      time.elapse(StepAside.patience - const Duration(seconds: 1));
      expect(aside.isAside, isTrue);
      calls.showAside();
      time.elapse(const Duration(minutes: 1));
      expect(aside.isAside, isTrue);
      calls.showAside(isReady: false);
      time.elapse(StepAside.patience);
      expect(aside.note, AsideNote.broke);
    });
    // The server has started again and knows nothing of it.
    inCall((time) {
      goWithBo(time);
      live.ready({'s1': 100});
      time.flushMicrotasks();
      expect(calls.whisperLog.last, 'back false');
      expect(aside.note, AsideNote.broke);
    });
    // It went on meanwhile.
    inCall((time) {
      goWithBo(time);
      api.asideView = AsideView(
        mine: (
          id: 'corner',
          inside: {session.account.id, 'bo'},
          waiting: const {},
        ),
      );
      live.ready({'s1': 100});
      time.flushMicrotasks();
      expect(aside.isAside, isTrue);
      expect(calls.whisperLog, isNot(contains('back false')));
    });
  });

  test('the next call does not hear someone who was aside', () {
    inCall((time) {
      goWithBo(time);
      expect(session.staysClosed, isTrue);
      aside.comeBack();
      time.flushMicrotasks();
      expect(session.staysClosed, isFalse);
    });
  });

  test('leaving the call forgets everything', () {
    inCall((time) {
      goWithBo(time);
      tell(time, inside: {'bo'}, asks: [askOf('cy')]);
      session.leaveCall();
      time.flushMicrotasks();
      expect(aside.asks, isEmpty);
      expect((aside.isAside, aside.isWaiting), (false, false));
      expect(aside.note, isNull);
    });
  });

  test('a question that did not get through says why', () {
    inCall((time) {
      api.asideFailure = const ApiException(
        ApiProblem.conflict,
        'Nobody you picked can step aside now.',
      );
      aside.ask({'bo'});
      time.flushMicrotasks();
      expect(aside.problem, 'Nobody you picked can step aside now.');
      expect(aside.isWaiting, isFalse);
    });
  });
}
