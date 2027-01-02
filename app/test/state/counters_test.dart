import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/state/counters.dart';

import '../fake_null9_api.dart';

void main() {
  const deaths = Counter(id: 'd', name: 'Deaths', number: 4);
  const more = Counter(id: 'd', name: 'Deaths', number: 5);
  const wins = Counter(id: 'w', name: 'Wins', number: 1);

  late FakeNull9Api api;
  late Counters counters;

  setUp(() {
    api = FakeNull9Api()..counterLists['c'] = [deaths];
    counters = Counters(api);
  });

  int loads() => api.log.where((what) => what == 'counters c').length;

  test('loads the counters of a channel once it is shown', () async {
    expect(counters.of('c'), isNull);
    counters.show('c');
    await pumpEventQueue();
    expect(counters.of('c'), [deaths]);
    counters.show('c');
    await pumpEventQueue();
    expect(loads(), 1);
  });

  test('takes what comes live as the whole list', () async {
    counters.show('c');
    await pumpEventQueue();
    var changes = 0;
    counters
      ..addListener(() => changes++)
      ..apply('c', [more, wins]);
    expect(counters.of('c'), [more, wins]);
    expect(counters.find('w'), wins);
    expect(changes, 1);
    counters.apply('c', []);
    expect(counters.of('c'), isEmpty);
    expect(counters.find('w'), isNull);
  });

  test('what came live during a load is the newer one', () async {
    api.countersWait = Completer();
    counters.show('c');
    await pumpEventQueue();
    counters.apply('c', [more]);
    api.countersWait!.complete();
    await pumpEventQueue();
    expect(counters.of('c'), [more]);
  });

  test('asks again for what it missed, and only if it is shown', () async {
    counters.show('c');
    await pumpEventQueue();
    api.counterLists['c'] = [more];
    counters.miss(['c', 'elsewhere']);
    expect(counters.of('c'), [deaths], reason: 'it stays until the answer');
    await pumpEventQueue();
    expect(counters.of('c'), [more]);
    expect(api.log.where((what) => what.startsWith('counters')), hasLength(2));

    counters
      ..hide('c')
      ..miss(['c']);
    await pumpEventQueue();
    expect(loads(), 2);
    counters.show('c');
    await pumpEventQueue();
    expect(loads(), 3);
  });

  test('starts over when something was missed during a load', () async {
    final wait = api.countersWait = Completer();
    counters.show('c');
    await pumpEventQueue();
    counters.miss(['c']);
    api.countersWait = null;
    wait.complete();
    await pumpEventQueue();
    expect(loads(), 2);
  });

  test('tries again after a failure while it is shown', () {
    fakeAsync((time) {
      api.failure = ApiException.offline;
      counters.show('c');
      time.flushMicrotasks();
      expect(counters.of('c'), isNull);
      expect(counters.hasFailed('c'), isTrue);
      api.failure = null;
      time.elapse(const Duration(seconds: 5));
      expect(counters.of('c'), [deaths]);
      expect(counters.hasFailed('c'), isFalse);
    });
  });

  test('does not keep asking for a channel that is not there', () {
    fakeAsync((time) {
      api.failure = const ApiException(ApiProblem.notFound, 'Gone.');
      counters.show('c');
      time.elapse(const Duration(minutes: 1));
      expect(loads(), 1);
    });
  });

  test('forgets a channel that the person lost', () async {
    final wait = api.countersWait = Completer();
    counters.show('c');
    await pumpEventQueue();
    counters.forget({'c'});
    wait.complete();
    await pumpEventQueue();
    expect(counters.of('c'), isNull);
  });

  test(
    'counting waits for the live answer, which has the right order',
    () async {
      counters.show('c');
      await pumpEventQueue();
      await counters.count('d', CounterStep.more);
      expect(api.log.last, 'count d more');
      expect(counters.of('c'), [deaths]);
    },
  );

  test('hides the counter of a stream on this device', () {
    expect(counters.isHiddenOn('stream'), isFalse);
    counters.setHiddenOn('stream', isHidden: true);
    expect(counters.isHiddenOn('stream'), isTrue);
    expect(counters.isHiddenOn('another'), isFalse);
    counters.setHiddenOn('stream', isHidden: false);
    expect(counters.isHiddenOn('stream'), isFalse);
  });

  test('finds the counter that a stream shows', () async {
    counters.show('c');
    await pumpEventQueue();
    Message stream({String counterId = 'd', DateTime? endedAt}) => Message(
      id: 'm',
      channelId: 'c',
      seq: 1,
      authorId: 'u',
      authorName: 'U',
      body: '',
      nonce: 'n',
      createdAt: DateTime(2026),
      isStream: true,
      streamEndedAt: endedAt,
      streamCounter: StreamCounter(counterId, CounterCorner.topLeft),
    );
    expect(counters.onStream(stream()), deaths);
    expect(counters.onStream(stream(counterId: 'gone')), isNull);
    expect(counters.onStream(stream(endedAt: DateTime(2026))), isNull);
    counters.setHiddenOn('m', isHidden: true);
    expect(counters.onStream(stream()), isNull);
  });

  test('only the person who changed it last can undo', () {
    const mine = Counter(
      id: 'd',
      name: 'Deaths',
      number: 5,
      changedBy: 'me',
      canUndo: true,
    );
    expect(mine.canBeUndoneBy('me'), isTrue);
    expect(mine.canBeUndoneBy('you'), isFalse);
    expect(deaths.canBeUndoneBy('me'), isFalse);
  });
}
