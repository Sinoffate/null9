import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart' show ChannelKind, SpacerStyle;
import 'package:null9/move_in/plan.dart';
import 'package:null9/move_in/teamspeak_plan.dart';

import 'files.dart';

const _mods = MovedRole(name: 'Mods', permissions: {'speak', 'kick_members'});
const _friends = MovedRole(name: 'Friends', color: '#112233');
const _staff = MovedChannel(
  name: 'staff',
  kind: ChannelKind.text,
  access: MovedAccess(
    everyone: MovedRules(deny: {'view_channel'}),
    roles: {
      _mods: MovedRules(allow: {'view_channel'}),
      _friends: MovedRules(allow: {'view_channel'}),
    },
  ),
);
const _follows = MovedChannel(name: 'follows', kind: ChannelKind.voice);
const _group = MovedGroup(name: 'Talk', rows: [_staff, _follows]);
const _loose = MovedChannel(name: 'loose', kind: ChannelKind.voice);
const _line = MovedSpacer(SpacerStyle.line);
const _plan = MovePlan(
  source: MoveSource.discord,
  name: 'Old home',
  everyone: {'view_channel', 'connect'},
  known: {'view_channel', 'connect', 'speak', 'kick_members'},
  roles: [_mods, _friends],
  rows: [_loose, _line],
  groups: [_group],
);

List<Json> _list(Object? json) => (json as List).cast<Json>();

void main() {
  test('leaves out what was unticked, and counts roles without it', () {
    final json = _plan.toJson(leftOut: {_mods, _line});
    expect(
      [for (final role in _list(json['roles'])) role['name']],
      ['Friends'],
    );
    expect(_list(json['rows']), hasLength(1));
    final staff =
        _list(_list(json['groups']).single['rows']).first['channel'] as Json;
    expect(staff['overrides'], [
      {
        'to': 'everyone',
        'deny': ['view_channel'],
      },
      {
        'to': {'role': 0},
        'allow': ['view_channel'],
      },
    ]);
  });

  test('takes the rows of a group with it', () {
    expect(_plan.toJson(leftOut: {_group})['groups'], isEmpty);
  });

  test('a channel that follows its group says nothing', () {
    final rows = _list(_list(_plan.toJson()['groups']).single['rows']);
    expect(rows.last['channel'], {'name': 'follows', 'kind': 'voice'});
  });

  test('replaces what everyone may do, but not on a server that keeps it', () {
    expect(_plan.toJson()['everyone'], ['connect', 'view_channel']);
    final kept = _plan.toJson(everyoneNow: {'view_channel', 'connect'});
    expect(kept, isNot(contains('everyone')));
    expect(
      (_list(kept['rows']).first['channel'] as Json),
      isNot(contains('overrides')),
    );
  });

  test('stays as closed as it was where everyone may do more', () {
    final json = _plan.toJson(
      everyoneNow: {'view_channel', 'connect', 'speak', 'poke'},
    );
    const closed = [
      {
        'to': 'everyone',
        'deny': ['speak'],
      },
      {
        'to': {'role': 0},
        'allow': ['speak'],
      },
    ];
    expect((_list(json['rows']).first['channel'] as Json)['overrides'], closed);
    final group = _list(json['groups']).single;
    expect(group['overrides'], closed);
    // One with rules of its own gets nothing from its group.
    expect((_list(group['rows']).first['channel'] as Json)['overrides'], [
      {
        'to': 'everyone',
        'deny': ['speak', 'view_channel'],
      },
      {
        'to': {'role': 0},
        'allow': ['speak', 'view_channel'],
      },
      {
        'to': {'role': 1},
        'allow': ['view_channel'],
      },
    ]);
  });

  group('In one group', () {
    test('has the old groups inside, and the loose channels first', () {
      final json = _plan.toJson(together: 'Discord');
      expect(json['rows'], isEmpty);
      final outer = _list(json['groups']).single;
      expect(outer['name'], 'Discord');
      expect(outer['overrides'], isEmpty);
      expect(outer['rows'], _plan.toJson()['rows']);
      final inner = _list(outer['groups']).single;
      final alone = _list(_plan.toJson()['groups']).single;
      expect(inner['name'], alone['name']);
      expect(inner['rows'], alone['rows']);
    });

    test('an old group is as open or closed as it was', () {
      const open = MovedGroup(name: 'Open');
      const closed = MovedGroup(
        name: 'Closed',
        access: MovedAccess(everyone: MovedRules(deny: {'view_channel'})),
      );
      const plan = MovePlan(
        source: MoveSource.teamspeak,
        name: 'Old home',
        everyone: {'view_channel'},
        known: {'view_channel', 'speak'},
        groups: [open, closed],
      );
      for (final now in [
        null,
        {'view_channel', 'speak'},
      ]) {
        final json = plan.toJson(together: 'TeamSpeak', everyoneNow: now);
        final outer = _list(json['groups']).single;
        final [first, second] = _list(outer['groups']);
        // It has the same as the group around it, so it follows that.
        expect(first, isNot(contains('overrides')));
        expect(outer['overrides'], now == null ? isEmpty : isNotEmpty);
        expect(
          _list(second['overrides']).single['deny'],
          contains('view_channel'),
        );
      }
    });
  });

  // The tests of the server send the same file to it.
  test('says it as the server expects', () {
    final file = teamSpeakFile(6);
    Map<String, List<Json>> permissions(String name) => {
      for (final MapEntry(:key, :value) in (file[name] as Json).entries)
        key: permissionList(value as Json),
    };
    final plan = planFromTeamSpeak(
      TeamSpeakAnswers(
        server: _list(file['serverinfo']).first,
        channels: _list(file['channellist']),
        groups: _list(file['servergrouplist']),
        channelGroups: _list(file['channelgrouplist']),
        groupPermissions: permissions('servergrouppermlist'),
        channelPermissions: permissions('channelpermlist'),
      ),
    );
    final expected = File('../server/tests/api/files/move_in_from_app.json');
    expect(plan.toJson(), jsonDecode(expected.readAsStringSync()));
  });
}
