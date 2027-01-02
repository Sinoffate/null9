import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/debug_log/log_entry.dart';
import 'package:null9/waiting_list/models.dart';
import 'package:null9/waiting_list/waiting_list_api.dart';

import 'fake_waiting_list_api.dart';

WaitingList read(Json json) => WaitingList.fromJson(json);

void main() {
  final asked = <String>[];
  Object? answer;
  final api = HttpWaitingListApi((method, path, {body, query}) async {
    asked.add('$method $path${body == null ? '' : ' $body'}');
    return answer;
  });
  setUp(() {
    asked.clear();
    answer = null;
  });

  test('reads a list as the server sends it', () {
    final list = read(
      waitingJson(
        playing: ['tess 3', 'ben?'],
        waiting: ['vee-', 'ann'],
        next: ['ann'],
        seats: 2,
        last: ('round_over', 'tess'),
      ),
    );
    expect(list.step, 'step-1');
    expect((list.seats, list.change), (2, 1));
    expect(list.player('tess')!.rounds, 3);
    expect(list.player('tess')!.hasAnswered, isTrue);
    expect(list.player('ben')!.hasAnswered, isFalse);
    expect(list.waiter('vee')!.sitsOut, isTrue);
    expect(list.waiter('ann')!.sitsOut, isFalse);
    expect(list.lastStep, (kind: StepKind.roundOver, userId: 'tess'));
    expect(list.canTakeBack, isTrue);
    expect(list.has('ann'), isTrue);
    expect(list.has('dax'), isFalse);
  });

  test('a step that only a newer server knows is no error', () {
    final list = read(waitingJson(playing: ['ann'], last: ('mixed', 'tess')));
    expect(list.lastStep!.kind, StepKind.other);
  });

  group('Whoever makes way', () {
    List<String> out(int seats, List<String> playing, List<String> next) =>
        read(waitingJson(seats: seats, playing: playing, next: next)).goingOut;

    test('is who came in first', () {
      expect(out(3, ['tess', 'mako', 'ann'], ['ben']), ['tess']);
      expect(out(3, ['tess', 'mako', 'ann'], ['ben', 'vee']), ['tess', 'mako']);
    });

    test('is nobody while a seat is free or nobody can come in', () {
      expect(out(3, ['tess', 'mako'], ['ben']), isEmpty);
      expect(out(2, ['tess', 'mako'], []), isEmpty);
      expect(out(3, ['tess', 'mako'], ['ben', 'vee']), ['tess']);
    });
  });

  test('a channel without a list answers with nothing', () async {
    expect(await api.show('c'), isNull);
    answer = waitingJson(playing: ['ann']);
    expect((await api.show('c'))!.playing.single.userId, 'ann');
    answer = 'not a list';
    await expectLater(api.show('c'), throwsA(isA<ApiException>()));
  });

  test('asks as the server wants it', () async {
    answer = waitingJson(playing: ['ann']);
    await api.start('c', seats: 5, change: 2);
    await api.resize('c', step: 's', seats: 4, change: 1);
    await api.join('c');
    await api.sayIn('c');
    await api.sitOut('c', on: true);
    await api.sitOut('c', on: false);
    await api.endRound('c', step: 's');
    await api.takeBack('c', step: 's');
    await api.replace('c', 'ben', step: 's');
    await api.leave('c');
    await api.end('c');
    expect(asked, [
      'POST /channels/c/waiting-list {seats: 5, change: 2}',
      'PATCH /channels/c/waiting-list {step: s, seats: 4, change: 1}',
      'PUT /channels/c/waiting-list/me',
      'PUT /channels/c/waiting-list/me/in',
      'PUT /channels/c/waiting-list/me/sit-out',
      'DELETE /channels/c/waiting-list/me/sit-out',
      'POST /channels/c/waiting-list/round-over {step: s}',
      'POST /channels/c/waiting-list/take-back {step: s}',
      'POST /channels/c/waiting-list/people/ben/replace {step: s}',
      'DELETE /channels/c/waiting-list/me',
      'DELETE /channels/c/waiting-list',
    ]);
  });

  test('a live update has the whole list, or nothing once it is over', () {
    final news =
        LiveUpdate.read(waitingNews(waitingJson(playing: ['ann'])))!
            as LiveWaitingList;
    expect(news.channelId, 'workshop');
    expect(news.list!.playing.single.userId, 'ann');
    final over = LiveUpdate.read(waitingNews(null))! as LiveWaitingList;
    expect(over.list, isNull);
  });

  test('an older server has none', () {
    Json server(Json more) => {
      'id': 's1',
      'name': 'nullHybrid',
      'seq': 1,
      'owner_id': 'tess',
      'permissions': <Object>[],
      'roles': <Object>[],
      'groups': <Object>[],
      'channels': <Object>[],
      'threads': {'unread': 0, 'mentioned': 0},
      'screen_limits': <String, Object>{},
      ...more,
    };
    expect(ServerDetails.fromJson(server({})).hasWaitingList, isFalse);
    final there = ServerDetails.fromJson(server({'has_waiting_list': true}));
    expect(there.hasWaitingList, isTrue);
    expect(there.withChannels(const []).hasWaitingList, isTrue);
  });

  test('the log keeps the words of its addresses, and no ids', () {
    expect(
      '${SafeText.path('/channels/c0ffee/waiting-list/people/ben/replace')}',
      '/channels/*/waiting-list/people/*/replace',
    );
  });
}
