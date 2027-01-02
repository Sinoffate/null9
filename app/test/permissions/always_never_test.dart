import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/log_details.dart';
import 'package:null9/permissions/log_text.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/permissions/parts.dart';
import 'package:null9/permissions/role_says.dart';

import 'open_app.dart';

/// Those that no channel can deny, as docs/server-api.md lists them, and `manage_roles`, which
/// means nothing in a channel.
const _serverOnly = {
  'handle_reports',
  'manage_emoji',
  'edit_welcome',
  'administrator',
  'manage_roles',
  'manage_server',
  'limit_shares',
  'switch_recording',
  'set_away_channel',
  'manage_invites',
  'create_invites',
  'kick_members',
  'ban_members',
  'view_bans',
  'undo_bans',
  'time_out_members',
  'turn_off_join_sounds',
  'view_log',
  'share_themes',
  'remove_themes',
  'turn_off_banners',
  'use_join_sound',
  'poke',
  'give_badges',
  'edit_shelf',
  'make_events',
  'lock_down',
  'open_incidents',
  'restart_game_servers',
};
const _seeing = 'See channels and read them';
const _writing = 'Write messages';

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  /// Ann owns the server, unless [isAdministrator] is false. Then she is a lead.
  void serve({
    Set<String> allowed = const {},
    Set<String> always = const {},
    Set<String>? never = const {},
    bool isAdministrator = true,
  }) {
    it.api
      ..serverList = [
        serverWith(
          ownerId: isAdministrator ? 'ann' : 'mako',
          held: isAdministrator
              ? knownPermissions
              : {...knownPermissions}.difference({'administrator'}),
          hasParts: true,
          roles: [
            for (final role in roles)
              role.id == 'builder'
                  ? Role(
                      id: role.id,
                      name: role.name,
                      position: role.position,
                      permissions: {...allowed, ...always},
                      always: always,
                      never: never,
                    )
                  : role,
          ],
        ),
      ]
      ..memberList = [
        for (final person in people)
          person.id == 'ann'
              ? const Member(
                  id: 'ann',
                  username: 'ann',
                  displayName: 'Ann',
                  roleIds: {'lead'},
                )
              : person,
      ];
  }

  Future<void> openRole(WidgetTester tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
  }

  Finder row(String title) => find.widgetWithText(PermissionRow, title);
  Finder choice(RoleSays says) => find.byWidgetPredicate(
    (widget) => widget is RadioListTile<RoleSays> && widget.value == says,
  );
  Finder inRow(String title, Finder what) =>
      find.descendant(of: row(title), matching: what);

  test('always is for what a channel can deny', () {
    for (final group in permissionGroups(hasParts: true)) {
      for (final part in group.parts) {
        expect(
          RoleSays.always.fits(part),
          !_serverOnly.contains(part.name),
          reason: part.name,
        );
        expect(RoleSays.never.fits(part), part.name != 'administrator');
      }
    }
  });

  test('a role says one thing about each permission', () {
    final role = Role.fromJson(const {
      'id': 'r',
      'name': 'R',
      'position': 1,
      'permissions': ['speak', 'connect'],
      'always': ['speak'],
      'never': ['poke'],
    });
    expect(role.says('speak'), RoleSays.always);
    expect(role.says('connect'), RoleSays.allow);
    expect(role.says('poke'), RoleSays.never);
    expect(role.says('whisper'), RoleSays.notSet);
    final older = Role.fromJson(const {
      'id': 'r',
      'name': 'R',
      'position': 1,
      'permissions': ['speak'],
    });
    expect(older.never, isNull);
    expect(older.says('speak'), RoleSays.allow);
  });

  testDesktop('never is chosen in the row, and asks before people lose it', (
    tester,
  ) async {
    serve(allowed: {'send_messages', 'from_a_newer_server'});
    await openRole(tester);
    expect(find.byType(RoleChoices), findsNothing);
    await tapOn(tester, find.text(_writing));
    await tapOn(tester, choice(RoleSays.never));
    expect(inRow(_writing, find.byType(Checkbox)), findsNothing);
    expect(inRow(_writing, find.text('Never')), findsOneWidget);

    it.permissions.roleEffect = const RoleEffect(
      people: [
        AffectedPerson('tess', lost: {'send_messages'}),
        AffectedPerson('ann', lost: {'send_messages'}),
      ],
    );
    await tapOn(tester, button('Save'));
    expect(find.text('Take this from 2 people?'), findsOneWidget);
    expect(find.textContaining('You will lose this too'), findsOneWidget);
    expect(find.textContaining('administrators are not'), findsOneWidget);
    await tapOn(tester, button('Go back'));
    expect(it.api.log.last, startsWith('try role builder'));

    await tapOn(tester, button('Save'));
    await tapOn(tester, button('Save anyway'));
    expect(
      it.api.log,
      contains(
        'change role builder, may from_a_newer_server, '
        'was from_a_newer_server send_messages, always , was , '
        'never send_messages, was ',
      ),
    );
  });

  testDesktop('never is saved at once when nobody loses anything', (
    tester,
  ) async {
    serve();
    await openRole(tester);
    await tapOn(tester, find.text(_writing));
    await tapOn(tester, choice(RoleSays.never));
    await tapOn(tester, button('Save'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(it.api.log, contains(startsWith('change role builder')));
  });

  testDesktop('always seeing channels says which ones it opens', (
    tester,
  ) async {
    serve();
    await openRole(tester);
    await tapOn(tester, find.text(_seeing));
    await tapOn(tester, choice(RoleSays.always));
    it.permissions.roleEffect = const RoleEffect(
      openedChannels: ['room', 'roadmap'],
      people: [
        AffectedPerson('tess', gained: {'view_channel'}),
      ],
    );
    await tapOn(tester, button('Save'));
    expect(find.text('Open 2 private channels?'), findsOneWidget);
    expect(find.textContaining('Staff room and roadmap'), findsOneWidget);
    expect(find.text('1 person gains access'), findsOneWidget);
    await tapOn(tester, button('Open them and save'));
    expect(
      it.api.log,
      contains(
        'change role builder, may view_channel, was , always view_channel, was , '
        'never , was ',
      ),
    );
  });

  testDesktop('only administrators choose always, or take it away', (
    tester,
  ) async {
    serve(always: {'send_messages'}, isAdministrator: false);
    await openRole(tester);
    expect(
      inRow(_writing, find.textContaining('Only administrators')),
      findsOneWidget,
    );
    await tapOn(tester, find.text(_seeing));
    RadioListTile<RoleSays> tile(RoleSays says) => tester.widget(choice(says));
    expect(tile(RoleSays.always).enabled, isFalse);
    expect(tile(RoleSays.never).enabled, isTrue);
    await tapOn(tester, find.text(_seeing));
    await tapOn(tester, find.text(_writing));
    expect(tile(RoleSays.never).enabled, isFalse);
  });

  testDesktop('a box with parts leaves never alone, and all can be set', (
    tester,
  ) async {
    const title = 'Make, change and delete channels';
    serve(never: {'delete_channels'});
    await openRole(tester);
    expect(
      inRow(title, find.textContaining('0 of 5 allowed, 1 never')),
      findsOneWidget,
    );
    await tapOn(tester, inRow(title, find.byType(Checkbox)));
    expect(
      inRow(title, find.textContaining('4 of 5 allowed, 1 never')),
      findsOneWidget,
    );
    await tapOn(tester, find.text(title));
    await tapOn(tester, find.text('Set all to…'));
    await tapOn(tester, find.text('Allow').last);
    expect(
      inRow(title, find.textContaining('of 5 allowed')),
      findsNothing,
      reason: 'all five are allowed',
    );
    // Changing only some of them leaves the rest as it was.
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains(endsWith('always , was , never , was delete_channels')),
    );
  });

  testDesktop('an older server gets no choices that it would ignore', (
    tester,
  ) async {
    serve(never: null);
    await openRole(tester);
    await tapOn(tester, inRow(_writing, find.byType(Checkbox)));
    await tapOn(tester, find.text(_writing));
    expect(find.byType(RoleChoices), findsNothing);
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains('change role builder, may send_messages, was '),
    );
  });

  testDesktop('the log names both', (tester) async {
    serve();
    await it.open(tester);
    final entry = LogEntry(
      id: '1',
      createdAt: DateTime(2026),
      action: 'role_updated',
      roleId: 'builder',
      details: const {
        'always': {
          'from': <String>[],
          'to': ['view_channel'],
        },
        'never': {
          'from': ['poke'],
          'to': ['send_messages'],
        },
      },
    );
    final text = logText(it.session, entry);
    expect(text, contains('now always allows: '));
    expect(text, contains('now never lets them: '));
    expect(text, contains('no longer says never about: '));
    final details = logDetails(
      tester.element(find.byType(Scaffold).first),
      it.session,
      entry,
    );
    expect(details.map((line) => line.$1), contains('Always allows, added'));
  });
}
