import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/notifications/quiet_connection.dart';
import 'package:null9/players/game_notices.dart';
import 'package:null9/players/player_ask.dart';
import 'package:null9/players/players_draft.dart';
import 'package:null9/players/spot_rows.dart';

const ann = {'user_id': 'ann', 'name': 'Ann'};
const tess = {'user_id': 'tess', 'name': 'Tess'};

Json ask([Json more = const {}]) => {
  'game': 'Deep Rock',
  'places': 4,
  'starts_at': null,
  'ends_at': '2027-01-02T20:00:00Z',
  'state': 'open',
  'started_at': null,
  'new_channel': true,
  'needs_channel': false,
  'people': [ann, tess],
  'spots': null,
  'standing_by_any': <Json>[],
  'mine': true,
  'may_join': true,
  'channel_id': null,
  ...more,
};

Json notice([Json more = const {}]) => {
  'id': 'n1',
  'server_id': 's1',
  'server_name': 'nullHybrid',
  'message_id': 'm1',
  'channel_id': 'netcode',
  'channel_name': 'netcode',
  'kind': 'started',
  'game': 'Deep Rock',
  'places': 4,
  'people': [ann, tess],
  'voice_channel_id': 'room',
  'voice_channel_name': 'Staff room',
  ...more,
};

Json spotNotice([Json more = const {}]) => {
  'id': 'n2',
  'server_id': 's1',
  'server_name': 'nullHybrid',
  'message_id': 'm1',
  'event_id': null,
  'channel_id': 'netcode',
  'channel_name': 'netcode',
  'title': 'Deep Rock',
  'starts_at': null,
  'spot_id': 'p1',
  'spot_name': 'Driller',
  'freed_by': tess,
  ...more,
};

void main() {
  test('reads an ask with spots, and one without', () {
    final plain = PlayerAsk.fromJson(ask());
    expect(plain.spots, isNull);
    expect(plain.people.map((one) => one.name), ['Ann', 'Tess']);
    expect(plain.isTime(DateTime.utc(2027)), isTrue);
    final read = PlayerAsk.fromJson(
      ask({
        'starts_at': '2027-01-02T18:00:00Z',
        'spots': [
          {
            'id': 'p1',
            'name': 'Driller',
            'places': 1,
            'people': [ann],
            'standing_by': [tess],
          },
        ],
        'standing_by_any': [tess],
      }),
    );
    expect(read.spotOf('ann')?.name, 'Driller');
    expect(read.spotOf('tess'), isNull);
    expect(read.spots!.single.isFull, isTrue);
    expect(read.spots!.single.isAwaitedBy('tess'), isTrue);
    expect(read.standingByAny.single.id, 'tess');
    expect(read.isTime(DateTime.utc(2027, 1, 2, 17, 59)), isFalse);
  });

  test('is over when its time is up, or in a state from a newer server', () {
    final read = PlayerAsk.fromJson(ask());
    expect(read.stateAt(DateTime.utc(2027, 1, 2, 19, 59)), AskState.open);
    expect(read.stateAt(DateTime.utc(2027, 1, 2, 20)), AskState.ended);
    expect(PlayerAsk.fromJson(ask({'state': 'new'})).state, AskState.ended);
  });

  test('sends either places or spots', () {
    expect(const NewAsk(places: 5).toJson(), {'places': 5});
    expect(
      NewAsk(
        places: 5,
        startsAt: DateTime.utc(2027, 1, 2, 18),
        channelId: 'room',
        spots: const [(id: null, name: 'Healer', places: 2)],
      ).toJson(),
      {
        'starts_at': '2027-01-02T18:00:00.000Z',
        'channel_id': 'room',
        'spots': [
          {'name': 'Healer', 'places': 2},
        ],
        'spot': 0,
      },
    );
  });

  test('a draft trims names, and says what is wrong with them', () {
    List<NewSpot> spots(Map<String, int> all) => [
      for (final MapEntry(key: name, value: places) in all.entries)
        (id: null, name: name, places: places),
    ];
    String? wrong(Map<String, int> all) =>
        spotsProblem(spots(all), most: 25, least: 2);
    expect(wrong({'Tank': 1, 'Healer': 2}), isNull);
    expect(wrong({'Tank': 1, 'tank ': 2}), 'Two spots have the same name.');
    expect(wrong({'Tank': 1}), 'At least 2 people play, with you.');
    expect(wrong({'Tank': 26}), 'That is more than 25 people.');
    expect(areNamed(spots({'Tank': 1, ' ': 1})), isFalse);
    expect(trimmedSpots(spots({' Tank ': 1})).single.name, 'Tank');
  });

  test('an event has spots too, and only sends changed ones', () {
    final event = PlannedEvent.fromJson({
      'id': 'e1',
      'channel_id': 'room',
      'made_by': 'ann',
      'title': 'Raid',
      'words': '',
      'starts_at': '2027-01-02T18:00:00Z',
      'ends_at': null,
      'old_starts_at': null,
      'called_off': false,
      'called_off_by': null,
      'people': ['ann'],
      'reminder': null,
      'may_change': true,
      'post': null,
      'spots': [
        {
          'id': 'p1',
          'name': 'Tank',
          'places': 1,
          'people': [ann],
          'standing_by': <Json>[],
        },
      ],
    });
    expect(event.spots!.single.has('ann'), isTrue);
    expect(event.standingByAny, isEmpty);
    EventPlan plan(List<NewSpot>? spots) => EventPlan(
      title: 'Raid',
      startsAt: DateTime.utc(2027),
      channelId: 'room',
      spots: spots,
    );
    expect(plan(null).toJson(), isNot(contains('spots')));
    expect(plan(const []).toJson()['spots'], isEmpty);
    expect(
      plan(const [(id: 'p1', name: 'Tank', places: 2)]).toJson()['spots'],
      [
        {'id': 'p1', 'name': 'Tank', 'places': 2},
      ],
    );
  });

  test('the quiet connection has both kinds of notices', () {
    expect(readGameNotices({}), isEmpty);
    final read = readGameNotices({
      'players': [
        notice(),
        notice({'kind': 'from_a_newer_server'}),
      ],
      'spots': [spotNotice()],
    });
    expect(read.map((one) => one.about), ['players m1', 'spot p1']);
  });

  group('words of a notice', () {
    (String, String) words(
      Json json, {
      bool hidesText = false,
      String? ownId,
    }) => gameNoticeText(
      json.containsKey('spot_id')
          ? SpotNotice.fromJson(json)
          : PlayersNotice.read(json)!,
      hidesText: hidesText,
      ownId: ownId,
    );

    test('say what happened and who is in', () {
      expect(words(notice()), ('Deep Rock starts', 'Ann, Tess.'));
      expect(words(notice(), ownId: 'ann'), (
        'Deep Rock starts',
        'Tess and you.',
      ));
      expect(words(notice({'kind': 'time'})), (
        'It is time for Deep Rock',
        '2 of 4 are in. Start it, or wait for more.',
      ));
      expect(words(spotNotice()), (
        'Driller is open',
        "Tess can't make it. Deep Rock, in netcode",
      ));
      expect(words(spotNotice({'freed_by': null})).$2, 'Deep Rock, in netcode');
    });

    test('name nothing that the person hides', () {
      for (final json in [
        for (final kind in ['started', 'taken_back', 'time', 'needs_channel'])
          notice({'kind': kind}),
        spotNotice(),
      ]) {
        final (title, text) = words(json, hidesText: true);
        for (final name in ['Deep Rock', 'Driller', 'Tess', 'netcode']) {
          expect('$title $text', isNot(contains(name)));
        }
      }
    });

    test('have a button for what can be done', () {
      String action(Json json) => actionOf(PlayersNotice.read(json)!);
      expect(action(notice()), 'Join');
      // This person can't see where they play.
      expect(action(notice({'voice_channel_id': null})), showIt);
      expect(action(notice({'kind': 'taken_back'})), showIt);
      expect(actionOf(SpotNotice.fromJson(spotNotice())), 'Take it');
    });
  });

  test('says who was faster, and what is still open', () {
    Spot spot(String id, int places, List<String> people) => Spot(
      id: id,
      name: id,
      places: places,
      people: [for (final one in people) (id: one, name: one)],
    );
    String said(List<Spot> spots) =>
        tooLateText(spots, 'Tank', orElse: 'Gone.');
    final tank = spot('Tank', 1, ['Mako']);
    expect(said([tank]), 'Mako took Tank a moment before you.');
    expect(
      said([
        tank,
        spot('Healer', 2, ['Vee']),
      ]),
      'Mako took Tank a moment before you. Healer is still open.',
    );
    expect(
      said([tank, spot('Healer', 2, []), spot('Damage', 1, [])]),
      endsWith('Healer, Damage are still open.'),
    );
    expect(said(const []), 'Gone.');
  });
}
