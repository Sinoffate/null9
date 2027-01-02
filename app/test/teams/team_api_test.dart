import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/teams/team_models.dart';

void main() {
  test('reads the splits and shown teams of a server', () {
    final update =
        LiveUpdate.read({
              'type': 'presence',
              'server_id': 's1',
              'online': <String>[],
              'calls': <String, Object>{},
              'splits': {
                'workshop': {
                  'teams': ['t1', 't2'],
                  'is_ending': false,
                  'waiting': ['tess'],
                  'question': {'to_channel_id': 't1', 'by': 'mako'},
                },
                'den': {'teams': <String>[], 'is_ending': true},
              },
              'shown_teams': {
                'workshop': {
                  'by': 'vee',
                  'teams': [
                    {
                      'name': 'Team 1',
                      'people': ['ann'],
                    },
                  ],
                },
              },
            })!
            as LivePresence;
    final split = update.splits['workshop']!;
    expect(split.teams, ['t1', 't2']);
    expect(split.waiting, {'tess'});
    expect(split.question, (toChannelId: 't1', by: 'mako'));
    expect(split.isEnding, isFalse);
    expect(update.splits['den']!.isEnding, isTrue);
    expect(update.splits['den']!.question, isNull);
    expect(
      update.shownTeams['workshop'],
      const ShownTeams('vee', [
        Team('Team 1', ['ann']),
      ]),
    );
  });

  test('an older server has none of it', () {
    final update =
        LiveUpdate.read({
              'type': 'presence',
              'server_id': 's1',
              'online': <String>[],
              'calls': <String, Object>{},
            })!
            as LivePresence;
    expect(update.splits, isEmpty);
    expect(update.shownTeams, isEmpty);
    expect(
      CallGrant.fromJson({
        'url': 'u',
        'token': 't',
        'screen_limits': <String, Object?>{},
      }).hasTeams,
      isFalse,
    );
    expect(Temporary.fromJson({'made_by': 'ann'}).splitFrom, isNull);
    expect(
      Temporary.fromJson({'split_from': 'workshop'}).splitFrom,
      'workshop',
    );
  });
}
