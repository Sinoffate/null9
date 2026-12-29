import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/log_text.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/theme/palette.dart';

import 'open_app.dart';

LogEntry entry(
  String action, {
  String id = 'e',
  String? by = 'mako',
  bool? byServer = false,
  String? user,
  String? role,
  String? channel,
  String? group,
  Json details = const {},
}) => LogEntry(
  id: id,
  createdAt: DateTime(2026, 1, 2, 9, 30),
  action: action,
  actorId: by,
  isByServer: byServer,
  userId: user,
  roleId: role,
  channelId: channel,
  groupId: group,
  details: details,
);

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  testDesktop('says what each entry means', (tester) async {
    await it.open(tester);
    Json change(String name, Object? from, Object? to) => {
      name: {'from': from, 'to': to},
    };
    final expected = {
      entry(
        'timeout_given',
        user: 'tess',
        details: {'minutes': 90, 'reason': ''},
      ): 'timed out Tess for 90 minutes',
      entry('away_channel_set', channel: 'room', details: {'minutes': 20}):
          'made Staff room the away channel, after 20 minutes',
      entry('away_channel_unset', channel: 'room'):
          'stopped using Staff room as the away channel',
      entry('channel_created', details: {'name': 'Match 2', 'temporary': true}):
          'made the temporary channel Match 2',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('max_people', 5, 8),
      ): 'changed how many people fit in Staff room from 5 to 8',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('max_people', 5, null),
      ): 'took away the limit on how many people fit in Staff room',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('max_people', null, 5),
      ): 'limited Staff room to 5 people',
      entry(
        'channel_deleted',
        by: null,
        byServer: true,
        details: {'name': 'Match 2'},
      ): 'deleted the temporary channel Match 2, because nobody was in it',
      entry('member_kicked', user: 'ann'): 'removed you from the server',
      entry('member_muted', user: 'tess', channel: 'room'):
          'muted Tess in Staff room',
      entry('member_moved_in', user: 'tess', channel: 'room'):
          'moved Tess into the call in Staff room',
      entry('message_deleted', user: 'tess', channel: 'gone'):
          'deleted a message by Tess in a deleted channel',
      entry(
        'role_given',
        user: 'tess',
        role: 'builder',
        details: {'name': 'Builder', 'invite_id': 'i'},
      ): 'gave Tess the role Builder, through an invite',
      entry(
        'role_withheld',
        by: null,
        user: 'tess',
        details: {'name': 'Lead', 'invite_id': 'i'},
      ): 'Tess joined without the role Lead, because whoever made the invite '
          'may no longer give it',
      entry(
        'role_updated',
        role: 'mod',
        details: change(
          'permissions',
          ['kick_members'],
          ['kick_members', 'brand_new'],
        ),
      ): 'changed the role Moderator: now allows: brand_new',
      entry(
        'server_updated',
        details: change('recording_allowed', true, false),
      ): 'changed whether people may record calls',
      entry(
        'role_updated',
        role: 'mod',
        details: change('color', null, '#00ff7f'),
      ): 'changed the role Moderator: gave it the color #00ff7f',
      entry(
        'role_updated',
        role: 'mod',
        details: change('color', '#00ff7f', null),
      ): 'changed the role Moderator: took its color away',
      entry(
        'channel_updated',
        channel: 'room',
        details: change('follows_group', false, true),
      ): 'made Staff room follow its group',
      entry(
        'channel_updated',
        channel: 'room',
        details: {
          ...change('sound_mode', 'voice', 'music'),
          ...change('sound_kbps', 96, 192),
        },
      ): 'set the sound of Staff room to music and set the bitrate of Staff '
          'room to 192 kbps',
      entry(
        'channel_updated',
        channel: 'room',
        details: {
          ...change('emoji', null, '🎮'),
          ...change('color', '#7fd4ff', null),
        },
      ): 'gave Staff room the emoji 🎮 and took the color of Staff room away',
      entry(
        'group_updated',
        group: 'staff',
        details: change('name', 'Crew', 'Staff'),
      ): 'renamed the group Crew to Staff',
      entry('spacer_deleted', details: {'style': 'line', 'text': ''}):
          'deleted a line from the channel list',
      entry('spacer_updated', details: change('text', 'Games', 'Play')):
          'changed the heading Games to Play',
      entry(
        'spacer_updated',
        details: {
          'style': 'heading',
          'text': 'Games',
          ...change('moved', false, true),
        },
      ): 'moved the heading Games to another place in the channel list',
      entry('invite_created', role: 'builder', details: {'max_uses': 1}):
          'made an invite for 1 person that gives the role Builder',
      entry('invite_deleted', user: 'tess'): 'deleted an invite that Tess made',
      entry('theme_removed', user: 'tess'): 'took out a theme that Tess shared',
      entry('from_a_newer_server'):
          'did something that this version of the app does not know',
    };
    for (final MapEntry(key: entry, value: text) in expected.entries) {
      expect(logText(it.session, entry), text);
    }
    final override = logText(
      it.session,
      entry(
        'override_changed',
        user: 'tess',
        channel: 'netcode',
        details: {
          'allow': {
            'from': ['speak', 'connect'],
            'to': ['connect'],
          },
          'deny': {
            'from': <String>[],
            'to': ['speak'],
          },
        },
      ),
    );
    expect(override, startsWith('changed what Tess can do in netcode. Denied'));
    expect(override, isNot(contains('no longer set')));
  });

  testDesktop('has words for every action that can be looked for', (
    tester,
  ) async {
    await it.open(tester);
    for (final action in logActions.keys) {
      // Entries of older or newer servers may hold no details.
      final text = logText(it.session, entry(action));
      expect(text, isNot(contains('does not know')), reason: action);
      expect(text, isNot(contains('null')), reason: action);
    }
  });

  testDesktop('tells the server from an account that was deleted', (
    tester,
  ) async {
    await it.open(tester);
    String line(LogEntry entry) =>
        [?logActor(it.session, entry), logText(it.session, entry)].join(' ');
    final expected = {
      entry('member_banned', by: null, user: 'tess'):
          'Deleted account banned Tess',
      entry('member_banned', by: null, byServer: null, user: 'tess'):
          'Someone banned Tess',
      entry('timeout_ended', by: 'ann'):
          'You ended the timeout of a deleted account',
      entry('timeout_ended', byServer: null):
          'Mako ended the timeout of someone',
      // Whoever runs the server handed it over, before deleting an account.
      entry('owner_changed', by: null, byServer: true, user: 'tess'):
          'The server made Tess the owner',
      // Neither is known, so it may not have been their own.
      entry('invite_deleted', by: null): 'Deleted account deleted an invite',
    };
    for (final MapEntry(key: entry, value: text) in expected.entries) {
      expect(line(entry), text);
    }
    expect(
      line(
        entry(
          'role_withheld',
          by: null,
          byServer: true,
          details: {'name': 'Lead'},
        ),
      ),
      startsWith('A deleted account joined without the role Lead'),
    );
  });

  testDesktop('shows a deleted account in a muted colour', (tester) async {
    it.permissions.entries = [entry('member_banned', by: null, user: 'tess')];
    await it.openSettings(tester, 'Log');
    final line = find.textContaining('Deleted account banned Tess');
    final name = (tester.widget<Text>(line).textSpan! as TextSpan).children![0];
    expect(name.style!.color, tester.element(line).palette.muted);
  });

  testDesktop('shows older entries, and says what is left out', (tester) async {
    it.permissions.entries = [
      for (var i = 3; i > 0; i--)
        entry(
          'member_banned',
          id: '$i',
          user: 'tess',
          details: {'reason': 'Reason $i'},
        ),
    ];
    await it.openSettings(tester, 'Log');
    expect(find.textContaining('Reason: Reason 3'), findsOneWidget);
    expect(find.textContaining('Reason: Reason 1'), findsNothing);
    expect(
      find.textContaining("channels you can't see are not listed"),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Show older'));
    expect(it.api.log.last, 'log 2 null null null');
    expect(find.textContaining('Reason: Reason 1'), findsOneWidget);
    expect(find.text('Show older'), findsNothing);
  });

  testDesktop('filters by what, by whom and about whom', (tester) async {
    await it.openSettings(tester, 'Log');
    expect(find.text('Nothing in the last 90 days.'), findsOneWidget);
    await tapOn(tester, find.byType(DropdownButtonFormField<String?>));
    await tapOn(tester, find.text('Bans').last);
    await tapOn(tester, find.text('Anyone').first);
    await tapOn(tester, find.text('Mako').last);
    await tapOn(tester, find.text('Anyone'));
    await tapOn(tester, find.text('Tess').last);
    expect(it.api.log.last, 'log null member_banned mako tess');
    await tapOn(tester, find.byTooltip('Who did it: Anyone'));
    expect(it.api.log.last, 'log null member_banned null tess');
  });
}
