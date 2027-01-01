import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart' show SpacerAlign, SpacerStyle;
import 'package:null9/move_in/plan.dart';
import 'package:null9/move_in/teamspeak_plan.dart';

import 'files.dart';

TeamSpeakAnswers _answers(Json file) => TeamSpeakAnswers(
  server: (file['serverinfo'] as List).first as Json,
  channels: (file['channellist'] as List).cast(),
  groups: (file['servergrouplist'] as List).cast(),
  channelGroups: (file['channelgrouplist'] as List).cast(),
  groupPermissions: {
    for (final MapEntry(:key, :value)
        in (file['servergrouppermlist'] as Json).entries)
      key: permissionList(value as Json),
  },
  channelPermissions: {
    for (final MapEntry(:key, :value)
        in (file['channelpermlist'] as Json).entries)
      key: permissionList(value as Json),
  },
);

Json _channel(
  String id,
  String name, {
  String parent = '0',
  String after = '0',
  Json more = const {},
}) => {
  'cid': id,
  'pid': parent,
  'channel_order': after,
  'channel_name': name,
  'channel_flag_permanent': '1',
  ...more,
};

/// A small server with a group for everyone and one for guards.
MovePlan _small(
  List<Json> channels, {
  Map<String, Json> places = const {},
  Json everyone = const {'b_channel_join_permanent': 1},
  Json guards = const {},
}) => planFromTeamSpeak(
  TeamSpeakAnswers(
    server: const {
      'virtualserver_name': 'Old home',
      'virtualserver_default_server_group': '8',
    },
    channels: channels,
    groups: const [
      {'sgid': '8', 'name': 'Guest', 'type': '1', 'sortid': '0'},
      {'sgid': '9', 'name': 'Guards', 'type': '1', 'sortid': '0'},
    ],
    channelGroups: const [],
    groupPermissions: {
      '8': permissionList(everyone),
      '9': permissionList(guards),
    },
    channelPermissions: {
      for (final MapEntry(:key, :value) in places.entries)
        key: permissionList(value),
    },
  ),
);

List<String> _names(Iterable<MovedRow> rows) => [
  for (final row in rows)
    switch (row) {
      MovedChannel(:final name) => name,
      MovedSpacer(:final style, :final text) => '${style.name}:$text',
    },
];

void main() {
  for (final version in [3, 6]) {
    group('A real TeamSpeak $version server', () {
      final plan = planFromTeamSpeak(_answers(teamSpeakFile(version)));
      MovedChannel channel(String name) => [
        ...plan.rows,
        for (final group in plan.groups) ...group.rows,
      ].whereType<MovedChannel>().firstWhere((one) => one.name == name);
      MovedRole role(String name) =>
          plan.roles.firstWhere((one) => one.name == name);

      test('keeps its order, with deeper channels in one level of groups', () {
        expect(_names(plan.rows), [
          'Default Channel',
          'heading:Welcome',
          'line:',
          'gap:',
          'Lobby',
          'Music',
          'Staff',
        ]);
        expect([for (final group in plan.groups) group.name], ['Games']);
        expect(_names(plan.groups.single.rows), [
          'Games',
          'Raid',
          'Raid: Raid 1',
          'Raid: Raid 2',
          'Chess',
        ]);
        final heading = plan.rows[1] as MovedSpacer;
        expect(heading.align, SpacerAlign.center);
      });

      test('keeps topics and music sound', () {
        expect(channel('Lobby').topic, 'Say hi');
        expect(channel('Lobby').isMusic, isFalse);
        expect(channel('Music').isMusic, isTrue);
      });

      test('makes roles of its groups, and everyone of the one for guests', () {
        expect(
          [for (final role in plan.roles) role.name],
          ['Server Admin', 'Officers', 'Normal'],
        );
        expect(
          plan.everyone,
          containsAll(['view_channel', 'connect', 'speak', 'send_messages']),
        );
        expect(plan.everyone, isNot(contains('attach_files')));
        expect(plan.everyone, isNot(contains('poke')));
        expect(
          role('Normal').permissions,
          containsAll(['attach_files', 'poke']),
        );
        expect(role('Normal').permissions, isNot(contains('kick_members')));
        expect(role('Officers').permissions, {'make_channels', 'kick_members'});
        // Without the power to ban, being allowed to is not enough.
        expect(role('Officers').permissions, isNot(contains('ban_members')));
      });

      test('never copies administrator rights, and says who had them', () {
        expect(role('Server Admin').wasAdministrator, isTrue);
        expect(role('Officers').wasAdministrator, isFalse);
        for (final role in plan.roles) {
          expect(role.permissions, isNot(contains('administrator')));
          expect(role.permissions, isNot(contains('manage_roles')));
        }
      });

      test('lists what has no match, without what others need', () {
        final unmatched = role('Server Admin').unmatched;
        expect(unmatched, contains('b_client_ignore_bans'));
        expect(unmatched.where((one) => one.contains('_needed_')), isEmpty);
        expect(unmatched, isNot(contains('b_client_ban_create')));
        expect(role('Officers').unmatched, ['b_client_ban_create']);
      });

      test('closes a channel that needs power to those without it', () {
        final staff = channel('Staff').access!;
        expect(staff.everyone.deny, {'connect', 'view_channel'});
        expect(staff.roles[role('Normal')]!.allow, {'connect', 'view_channel'});
        // They have 60 to join, but none to see it.
        expect(staff.roles[role('Officers')]!.allow, {'connect'});

        final chess = channel('Chess').access!;
        expect(chess.everyone.deny, {'speak'});
        expect(chess.roles.keys, [role('Server Admin')]);
      });

      test('closes a channel with a password to all who needed it', () {
        final raid = channel('Raid: Raid 1');
        expect(raid.access!.everyone.deny, {'connect'});
        expect(raid.access!.roles.keys, [role('Server Admin')]);
        expect(raid.notes.first, 'Was in Games, Raid.');
        expect(raid.notes.last, contains('password'));
      });

      test('leaves other channels as the roles say', () {
        expect(channel('Lobby').access, isNull);
        expect(channel('Raid: Raid 2').access, isNull);
      });
    });
  }

  test('a group that nobody can join is only a heading for others', () {
    final plan = _small([
      _channel('1', 'Games', more: {'channel_maxclients': '0'}),
      _channel('2', 'Chess', parent: '1'),
    ]);
    expect(_names(plan.groups.single.rows), ['Chess']);
  });

  test('a channel without room is closed, not opened', () {
    final plan = _small([
      _channel('1', 'Full', more: {'channel_maxclients': '0'}),
    ]);
    final full = plan.rows.single as MovedChannel;
    expect(full.access!.everyone.deny, {'connect'});
    expect(full.notes, hasLength(1));
  });

  test('a channel deeper than one level says where it was', () {
    final plan = _small([
      _channel('1', 'Games'),
      _channel('2', 'Red', parent: '1'),
      _channel('3', 'Blue', parent: '1', after: '2'),
      _channel('4', 'Team', parent: '2'),
      _channel('5', 'Team', parent: '3'),
    ]);
    expect(_names(plan.groups.single.rows), [
      'Games',
      'Red',
      'Red: Team',
      'Blue',
      'Blue: Team',
    ]);
  });

  test('a spacer goes with the channels below it', () {
    final plan = _small([
      _channel('1', '[spacer0]Top'),
      _channel('2', 'Group', after: '1'),
      _channel('3', 'Inside', parent: '2'),
      _channel('4', '[rspacer1]More', after: '2'),
      _channel('5', 'Loose', after: '4'),
      _channel('6', '[*spacer2]. -', after: '5'),
      _channel('7', 'Second', after: '6'),
      _channel('8', 'In it', parent: '7'),
      _channel('9', '[spacer3]---', after: '7'),
    ]);
    expect(_names(plan.rows), ['heading:Top', 'heading:More', 'Loose']);
    expect((plan.rows[1] as MovedSpacer).align, SpacerAlign.right);
    expect(_names(plan.groups[0].rows), ['Group', 'Inside', 'line:']);
    expect(_names(plan.groups[1].rows), ['Second', 'In it', 'line:']);
    expect((plan.groups[1].rows.last as MovedSpacer).style, SpacerStyle.line);
  });

  test('channels with a broken order or parent are still there, once', () {
    final plan = _small([
      _channel('1', 'A', after: '2'),
      _channel('2', 'B', after: '1'),
      _channel('3', 'C', parent: '77'),
      _channel('4', 'D', parent: '5'),
      _channel('5', 'E', parent: '4'),
    ]);
    final names = _names([
      ...plan.rows,
      for (final group in plan.groups) ...group.rows,
    ]);
    expect(names..sort(), ['A', 'B', 'C', 'D', 'E']);
  });

  test('channels that go away by themselves are left out', () {
    final plan = _small([
      _channel('1', 'Stays'),
      _channel(
        '2',
        'Goes',
        after: '1',
        more: {
          'channel_flag_permanent': '0',
          'channel_flag_semi_permanent': '0',
        },
      ),
    ]);
    expect(_names(plan.rows), ['Stays']);
  });

  test('-1 is power without a limit', () {
    final plan = _small(
      [_channel('1', 'Staff')],
      places: {
        '1': {'i_channel_needed_join_power': 90},
      },
      guards: {'i_channel_join_power': -1},
    );
    final staff = plan.rows.single as MovedChannel;
    expect(staff.access!.roles[plan.roles.single]!.allow, {'connect'});
  });

  test('a power that guests have more of than a role is not given to it', () {
    final plan = _small(
      const [],
      everyone: {'i_client_needed_kick_from_server_power': 60},
      guards: {'i_client_kick_from_server_power': 50},
    );
    expect(plan.roles.single.permissions, isEmpty);
    expect(
      plan.roles.single.unmatched,
      contains('i_client_kick_from_server_power'),
    );
  });

  test('a channel that needs power to upload takes no files', () {
    final plan = _small(
      [_channel('1', 'Notes')],
      places: {
        '1': {'i_ft_needed_file_upload_power': 40},
      },
      everyone: {'b_channel_join_permanent': 1, 'i_ft_file_upload_power': 10},
      guards: {'i_ft_file_upload_power': 40},
    );
    final notes = plan.rows.single as MovedChannel;
    expect(notes.access!.everyone.deny, {'attach_files'});
    expect(notes.access!.roles[plan.roles.single]!.allow, {'attach_files'});
  });

  test('a permission that takes something away gives nothing', () {
    final answers = _answers(teamSpeakFile(6));
    for (final one in answers.groupPermissions['7']!) {
      if (one['permsid'] == 'i_client_poke_power') one['permnegated'] = '1';
    }
    final plan = planFromTeamSpeak(answers);
    final normal = plan.roles.firstWhere((one) => one.name == 'Normal');
    expect(normal.permissions, isNot(contains('poke')));
    expect(normal.unmatched, contains('i_client_poke_power (taken away)'));
  });

  test('an answer that is no list of channels is refused', () {
    expect(
      () => _small([
        {'cid': 4},
      ]),
      throwsFormatException,
    );
  });
}
