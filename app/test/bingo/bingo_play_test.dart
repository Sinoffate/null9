import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/bingo/bingo_play.dart';

import 'fake_server.dart';
import 'games.dart';

void main() {
  late FakeBingoServer server;
  late BingoPlay play;

  setUp(() {
    server = FakeBingoServer();
    play = BingoPlay(
      server,
      me: 'ann',
      game: read(gameJson(marks: {1: 2})),
    );
  });
  tearDown(() => play.dispose());

  void hear(Map<String, Object?> json) => play.update(read(json));

  group('a mark', () {
    test('shows at once, and is sent', () async {
      play.toggle(1);
      expect(play.marked, {1});
      expect(play.marksOf(1), 3);
      await pumpEventQueue();
      expect(server.asked, ['mark 1 1/']);
      hear(gameJson(marked: {1}, marks: {1: 3}));
      expect(play.marksOf(1), 3);
      play.toggle(1);
      expect(play.marked, isEmpty);
      expect(play.marksOf(1), 2);
      await pumpEventQueue();
      expect(server.asked.last, 'mark 1 /1');
    });

    test('made while another one is on its way goes after it', () async {
      server.holds = Completer();
      play
        ..toggle(1)
        ..toggle(2)
        ..toggle(1);
      await pumpEventQueue();
      expect(server.asked, ['mark 1 1/']);
      // The server has the first one, but the person took it back already.
      hear(gameJson(marked: {1}));
      expect(play.marked, {2});
      server.holds!.complete();
      server.holds = null;
      await pumpEventQueue();
      expect(server.asked, ['mark 1 1/', 'mark 1 2/1']);
      hear(gameJson(marked: {2}));
      expect(play.marked, {2});
    });

    test('without a connection is kept, and sent with the others', () async {
      play
        ..isConnected = false
        ..toggle(1)
        ..toggle(4);
      await pumpEventQueue();
      expect(server.asked, isEmpty);
      expect(play.marked, {1, 4});
      play.isConnected = true;
      await pumpEventQueue();
      expect(server.asked, ['mark 1 1,4/']);
    });

    test('that did not get through is sent again', () {
      fakeAsync((async) {
        server.failure = ApiException.offline;
        play.toggle(1);
        async.flushMicrotasks();
        expect(play.marked, {1});
        expect(play.problem, isNull);
        server.failure = null;
        async.elapse(const Duration(seconds: 5));
        expect(server.asked, ['mark 1 1/', 'mark 1 1/']);
        async.elapse(const Duration(minutes: 1));
        expect(server.asked, hasLength(2));
      });
    });

    test('that the server refuses is taken back, with the reason', () async {
      server.failure = const ApiException(ApiProblem.refused, 'No.');
      play.toggle(1);
      await pumpEventQueue();
      expect(play.marked, isEmpty);
      expect(play.problem, 'No.');
    });

    test('is for one card, and never lands on a new one', () async {
      play
        ..isConnected = false
        ..toggle(1);
      hear(gameJson(deal: 2));
      play.isConnected = true;
      await pumpEventQueue();
      expect(play.marked, isEmpty);
      expect(server.asked, isEmpty);
    });

    test('of another device of this person shows too', () async {
      play.toggle(1);
      await pumpEventQueue();
      hear(gameJson(marked: {1, 2}));
      hear(gameJson(marked: {2}));
      expect(play.marked, {2});
    });
  });

  group('"Bingo!"', () {
    test('waits for the server to know of the line', () async {
      hear(gameJson(marked: {0, 1}));
      expect(play.canCall, isFalse);
      server.holds = Completer();
      play.toggle(2);
      expect(play.full, {0, 1, 2});
      expect(play.canCall, isFalse);
      server.holds!.complete();
      await pumpEventQueue();
      hear(gameJson(marked: {0, 1, 2}, hasLine: true));
      expect(play.canCall, isTrue);
      play.isConnected = false;
      expect(play.canCall, isFalse);
    });

    test('is sent once', () async {
      hear(gameJson(marked: {0, 1, 2}, hasLine: true));
      server.holds = Completer();
      unawaited(play.call());
      expect(play.canCall, isFalse);
      unawaited(play.call());
      server.holds!.complete();
      await pumpEventQueue();
      expect(server.asked, ['call']);
    });

    test('that fails says why, until something else works', () async {
      hear(gameJson(marked: {0, 1, 2}, hasLine: true));
      server.failure = const ApiException(ApiProblem.refused, 'Too late.');
      await play.call();
      expect(play.problem, 'Too late.');
      server.failure = null;
      await play.call();
      expect(play.problem, isNull);
    });
  });

  group('the news', () {
    final called = gameJson(
      called: {
        'tess': [8, 9, 10],
      },
    );

    test('are that someone won', () {
      hear(called);
      expect(play.news, isNull);
      hear(gameJson(winners: ['tess']));
      expect(play.news, const Won('tess'));
      play.dismissNews();
      expect(play.news, isNull);
      hear(gameJson(winners: ['tess'], marked: {1}));
      expect(play.news, isNull);
      hear(gameJson(winners: ['tess', 'ann']));
      expect(play.news, const Won('ann'));
    });

    test('are that a line does not count', () {
      hear(called);
      hear(gameJson());
      expect(play.news, const NotYet('tess'));
      hear(called);
      expect(play.news, isNull);
    });

    test('go away with new cards, and with the next mark', () {
      hear(called);
      hear(gameJson(deal: 2));
      expect(play.news, isNull);
      hear({...called, 'deal': 2});
      hear(gameJson(deal: 2));
      expect(play.news, isNotNull);
      play.toggle(1);
      expect(play.news, isNull);
    });

    test('are not what happened before this person came', () {
      final late_ = BingoPlay(
        server,
        me: 'ann',
        game: read(gameJson(winners: ['tess'])),
      );
      expect(late_.news, isNull);
      late_.dispose();
    });

    test('tell whoever streams that the viewers are gone', () {
      play.update(
        read(gameJson(streamId: 's1', inCall: true, startedBy: 'ann')),
      );
      hear(gameJson(startedBy: 'ann'));
      expect(play.news, const StreamEnded());
    });
  });

  test('the time until someone else can judge goes on', () {
    fakeAsync((async) {
      hear(gameJson(kept: 3));
      expect(play.keptSeconds, 3);
      async.elapse(const Duration(seconds: 2));
      expect(play.keptSeconds, 1);
      async.elapse(const Duration(seconds: 5));
      expect(play.keptSeconds, 0);
      hear(gameJson());
      expect(play.keptSeconds, isNull);
    });
  });

  test('another round starts from nothing', () {
    play
      ..isConnected = false
      ..toggle(1);
    hear(gameJson(id: 'r2', winners: ['tess']));
    expect(play.marked, isEmpty);
    expect(play.news, isNull);
  });

  test('a press that comes after the round is gone does nothing', () async {
    final gone = BingoPlay(server, me: 'ann', game: read(gameJson()))
      ..dispose();
    await gone.close();
    expect(server.asked, isEmpty);
  });
}
