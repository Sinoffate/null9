import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/log_text.dart';
import 'package:null9/permissions/models.dart';

import 'open_app.dart';

LogEntry entry(
  String action, {
  String id = 'e',
  String? by = 'mako',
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
        'channel_updated',
        channel: 'room',
        details: change('follows_group', false, true),
      ): 'made Staff room follow its group',
      entry(
        'group_updated',
        group: 'staff',
        details: change('name', 'Crew', 'Staff'),
      ): 'renamed the group Crew to Staff',
      entry('invite_created', role: 'builder', details: {'max_uses': 1}):
          'made an invite for 1 person that gives the role Builder',
      entry('invite_deleted', user: 'tess'): 'deleted an invite that Tess made',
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

  testDesktop('says someone for an account that was deleted', (tester) async {
    it.permissions.entries = [
      entry('member_banned', id: '2', by: null, user: 'tess'),
      entry('invite_deleted', id: '1', by: null),
    ];
    await it.openSettings(tester, 'Log');
    expect(find.textContaining('Someone banned Tess'), findsOneWidget);
    expect(find.textContaining('Someone deleted an invite'), findsOneWidget);
    expect(find.textContaining('their own'), findsNothing);

    it.permissions.entries = [
      entry('role_withheld', by: null, details: {'name': 'Lead'}),
      entry('timeout_ended'),
    ];
    await tapOn(tester, find.byType(DropdownButtonFormField<String?>));
    await tapOn(tester, find.text('Bans').last);
    expect(find.textContaining('Someone joined without'), findsOneWidget);
    expect(find.textContaining('Someone Someone'), findsNothing);
    expect(
      find.textContaining('Mako ended the timeout of someone'),
      findsOneWidget,
    );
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
