import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/badges/badge_api.dart';
import 'package:null9/badges/http_badge_api.dart';

void main() {
  final asked = <(String, String, Json?)>[];
  late Object? answer;
  late BadgeApi api;

  setUp(() {
    asked.clear();
    answer = null;
    api = HttpBadgeApi((method, path, {body, query}) async {
      asked.add((method, path, body));
      if (answer case final ApiException problem) throw problem;
      return answer;
    });
  });

  const lost = {
    'id': 'b1',
    'emoji': '🧭',
    'custom_id': null,
    'name': 'Lost again',
    'is_given': true,
  };
  const given = {
    'id': 'b1',
    'emoji': '🧭',
    'custom_id': null,
    'name': 'Lost again',
    'state': 'waiting',
    'reason': 'For the exit',
    'given_by': null,
    'given_by_name': null,
    'given_at': '2026-12-24T20:00:00Z',
  };

  test('lists the badges of a server', () async {
    answer = [lost];
    final [badge] = await api.badges('s1');
    expect(asked.single.$2, '/servers/s1/badges');
    expect(
      (badge.id, badge.symbol, badge.name, badge.isGiven),
      ('b1', (emoji: '🧭', customId: null), 'Lost again', true),
    );
  });

  test(
    'makes one with an emoji that everyone has, or one of the server',
    () async {
      answer = lost;
      await api.make('s1', (emoji: '🧭', customId: null), 'Lost again');
      await api.make('s1', (emoji: ':raid:', customId: 'e1'), 'Raider');
      expect(asked.map((one) => [one.$1, one.$2, one.$3]), [
        [
          'POST',
          '/servers/s1/badges',
          {'emoji': '🧭', 'name': 'Lost again'},
        ],
        [
          'POST',
          '/servers/s1/badges',
          {'custom_id': 'e1', 'name': 'Raider'},
        ],
      ]);
    },
  );

  test('changes and deletes one', () async {
    await api.change('s1', 'b1', (emoji: '🧭', customId: null), 'Lost');
    await api.delete('s1', 'b1');
    expect(asked.map((one) => [one.$1, one.$2, one.$3]), [
      [
        'PATCH',
        '/servers/s1/badges/b1',
        {'emoji': '🧭', 'name': 'Lost'},
      ],
      ['DELETE', '/servers/s1/badges/b1', null],
    ]);
  });

  test('says who has one, and since when only if it is shown', () async {
    answer = [
      {'user_id': 'tess', 'shown': true, 'given_at': '2026-12-24T20:00:00Z'},
      {'user_id': 'vee', 'shown': false, 'given_at': null},
    ];
    final [tess, vee] = await api.people('s1', 'b1');
    expect(asked.single.$2, '/servers/s1/badges/b1/people');
    expect((tess.userId, tess.givenAt?.isUtc), ('tess', false));
    expect((vee.userId, vee.givenAt), ('vee', null));
  });

  test('reads what someone was given', () async {
    answer = {
      'badges': [given],
      'given_before': ['b1', 'b2'],
    };
    final found = (await api.of('s1', 'tess'))!;
    expect(asked.single.$2, '/servers/s1/members/tess/badges');
    final badge = found.all.single;
    expect(
      (badge.state, badge.reason, badge.givenBy, badge.givenByName),
      (BadgeState.waiting, 'For the exit', null, null),
    );
    expect(found.givenBefore, {'b1', 'b2'});
  });

  test('an older server has none', () async {
    answer = const ApiException(ApiProblem.notFound, 'Not found.');
    expect(await api.of('s1', 'tess'), isNull);
  });

  test('gives one, takes it away and answers', () async {
    await api.give('s1', 'tess', 'b1', 'For the exit');
    await api.takeAway('s1', 'tess', 'b1');
    await api.show('b1', isShown: false);
    await api.refuse('b1');
    expect(asked.map((one) => [one.$1, one.$2, one.$3]), [
      [
        'PUT',
        '/servers/s1/members/tess/badges/b1',
        {'reason': 'For the exit'},
      ],
      ['DELETE', '/servers/s1/members/tess/badges/b1', null],
      [
        'PUT',
        '/me/badges/b1',
        {'shown': false},
      ],
      ['DELETE', '/me/badges/b1', null],
    ]);
  });

  test('the server tells when this person was given one', () {
    final update = LiveUpdate.read({
      'type': 'badges_changed',
      'server_id': 's1',
    });
    expect((update! as LiveBadgesChanged).serverId, 's1');
  });
}
