import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/tournaments/models.dart';
import 'package:null9/tournaments/tournaments.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';
import 'fake_tournament_api.dart';

void main() {
  late FakeNull9Api api;
  late Tournaments tournaments;

  setUp(() {
    api = FakeNull9Api();
    api.tournaments.put(tournamentWith(guests(4)));
    tournaments = Tournaments(api.tournaments);
  });

  int asked(String what) => api.log.where((line) => line == what).length;

  test('loads what is on screen, and again after a change', () async {
    addTearDown(tournaments.dispose);
    expect(tournaments.lists['s1'], isNull);
    tournaments.lists.show('s1');
    tournaments.whole.show('t1');
    await pumpEventQueue();
    expect(tournaments.lists['s1']!.single.title, 'Rocket League cup');
    expect(tournaments.whole['t1']!.entrants.length, 4);

    api.tournaments.change('t1', results: {0: const MatchResult(winner: 0)});
    tournaments.changed('s1', 't1');
    await pumpEventQueue();
    expect(tournaments.lists['s1']!.single.played, 1);
    expect(tournaments.whole['t1']!.played, 1);

    // Nobody looks at it any more, so it waits until someone does.
    tournaments.whole.hide('t1');
    tournaments.changed('s1', 't1');
    await pumpEventQueue();
    expect(asked('tournament t1'), 2);
    tournaments.whole.show('t1');
    await pumpEventQueue();
    expect(asked('tournament t1'), 3);
    tournaments.whole
      ..hide('t1')
      ..show('t1');
    await pumpEventQueue();
    expect(asked('tournament t1'), 3);
  });

  test('asks once more if something changed while it loaded', () async {
    addTearDown(tournaments.dispose);
    final hold = api.tournaments.hold = Completer();
    tournaments.whole.show('t1');
    await pumpEventQueue();
    tournaments
      ..changed('s1', 't1')
      ..changed('s1', 't1');
    api.tournaments.hold = null;
    hold.complete();
    await pumpEventQueue();
    expect(asked('tournament t1'), 2);
  });

  test('says that one is gone, and does not ask for it again', () {
    fakeAsync((async) {
      tournaments.whole.show('t1');
      async.flushMicrotasks();
      api.tournaments.all.clear();
      tournaments.changed('s1', 't1');
      async.flushMicrotasks();
      expect(tournaments.whole['t1'], isNull);
      expect(tournaments.whole.isGone('t1'), isTrue);
      async.elapse(const Duration(minutes: 1));
      expect(asked('tournament t1'), 2);
      tournaments.dispose();
    });
  });

  test('tries again by itself, and keeps what it had', () {
    fakeAsync((async) {
      tournaments.lists.show('s1');
      async.flushMicrotasks();
      api.failure = ApiException.offline;
      tournaments.changed('s1');
      async.flushMicrotasks();
      expect(tournaments.lists['s1'], isNotNull);
      expect(tournaments.lists.problemOf('s1'), ApiException.offline);
      api.failure = null;
      async.elapse(const Duration(seconds: 10));
      expect(tournaments.lists.problemOf('s1'), isNull);
      tournaments.dispose();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('takes the answer to a change of its own at once', () async {
    addTearDown(tournaments.dispose);
    tournaments.whole.show('t1');
    await pumpEventQueue();
    final match = tournaments.whole['t1']!.matches.first;
    final now = await tournaments.change(
      (api) => api.setResult('t1', match, const MatchResult(winner: 0)),
    );
    expect(now.played, 1);
    expect(tournaments.whole['t1'], same(now));
    expect(asked('tournament t1'), 1);
  });

  group('live', () {
    late FakeLive live;
    late Session session;
    var triesLater = true;

    setUp(() async {
      triesLater = true;
      live = FakeLive();
      session = Session(
        knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (n) => {n}),
        address: ServerAddress.parse('voice.example.org'),
        api: api,
        account: FakeNull9Api.ann,
        connectLive: live.connect,
        voice: voiceFor(FakeCallService()),
        onEnded: (_) {},
        triesLater: () => triesLater,
      );
      addTearDown(session.dispose);
      session.start();
      await pumpEventQueue();
      live.ready({'s1': 100});
      await pumpEventQueue();
      session.tournaments.lists.show('s1');
      session.tournaments.whole.show('t1');
      await pumpEventQueue();
      api.log.clear();
    });

    test('a change loads only what it is about', () async {
      live.push({
        'type': 'event',
        'server_id': 's1',
        'seq': 101,
        'kind': 'tournament_changed',
        'channel_id': 'netcode',
        'tournament_id': 't1',
      });
      await pumpEventQueue();
      expect(api.log, ['tournaments of s1', 'tournament t1']);
    });

    test('whoever leaves and other access count too', () async {
      for (final kind in ['member_left', 'access_changed']) {
        api.log.clear();
        live.event(kind, 101);
        await pumpEventQueue();
        expect(api.log, containsAll(['tournaments of s1', 'tournament t1']));
      }
      api.log.clear();
      live.push({'type': 'resync', 'server_id': 's1', 'seq': 200});
      await pumpEventQueue();
      expect(api.log, containsAll(['tournaments of s1', 'tournament t1']));
    });

    test('a match that can be played is told', () async {
      api.tournaments
        ..put(
          tournamentWith(const [
            Entrant(name: 'Kit'),
            Entrant(name: 'Lou'),
            Entrant(name: 'Max'),
            Entrant(userIds: ['ann']),
          ]),
        )
        ..put(
          tournamentWith(
            [
              ...guests(3),
              const Entrant(userIds: ['ann']),
            ],
            id: 't2',
            kind: TournamentKind.everyone,
            title: 'Table football',
          ),
        );
      final told = <String>[];
      session.readyMatches.listen(
        (ready) => told.add('${ready.title}: ${ready.detail}'),
      );
      final news = <ReadyMatch>[];
      session.readyMatches.listen(news.add);
      Future<void> ready(String id, {String channel = 'netcode'}) async {
        for (var number = 0; number < 4; number++) {
          live.push({
            'type': 'match_ready',
            'channel_id': channel,
            'tournament_id': id,
            'number': number,
          });
        }
        await pumpEventQueue();
      }

      // Of a server that the app doesn't know yet.
      await ready('t1', channel: 'elsewhere');
      expect(told, isEmpty);
      // Only the one that Ann plays in.
      await ready('t1');
      expect(told, ['You play Kit now: Semifinal 1 of 2, Rocket League cup']);
      // A table only once.
      await ready('t2');
      await ready('t2');
      expect(told.length, 2);
      expect(told.last, endsWith(': Table football'));
      // One that was held back is still there afterwards.
      expect((await session.stillReady(news.last))?.id, 't2');
      triesLater = false;
      await ready('t1');
      expect(told.length, 2);
    });
  });
}
