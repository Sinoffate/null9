import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/log_details.dart';
import 'package:null9/permissions/log_text.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/permissions/parts.dart';
import 'package:null9/permissions/person_menu.dart';
import 'package:null9/permissions/protection.dart';
import 'package:null9/permissions/ranks.dart';
import 'package:null9/permissions/role_says.dart';

import 'open_app.dart';

const _room = Place.channel('room');
const _mayPass = 'May give this to others';

/// Everything but what makes someone an administrator.
final _most = {...knownPermissions}.difference({'administrator'});

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  /// Ann owns the server, unless she [has] roles. Then these decide what she may do. Tess is a
  /// builder.
  void serve({
    Set<String>? has,
    Set<String> held = const {},
    Set<String> leadAllows = const {},
    Set<String> leadKeeps = const {},
    Set<String> builderAllows = const {},
    Set<String> builderKeeps = const {},
    Set<String> givers = const {},
    Map<Act, Set<String>>? protection = const {},
    Set<String> hostNever = const {},
  }) {
    it.api
      ..serverList = [
        serverWith(
          ownerId: has == null ? 'ann' : 'mako',
          held: has == null ? knownPermissions : held,
          hasParts: true,
          knowsPlaceRoles: true,
          roles: [
            Role(
              id: 'lead',
              name: 'Lead',
              position: 4,
              permissions: leadAllows,
              ownOnly: leadKeeps,
              never: const {},
              protection: const {},
            ),
            const Role(
              id: 'mod',
              name: 'Moderator',
              position: 3,
              never: {},
              protection: {},
            ),
            Role(
              id: 'host',
              name: 'Host',
              position: 2,
              never: hostNever,
              protection: const {},
            ),
            Role(
              id: 'builder',
              name: 'Builder',
              position: 1,
              permissions: builderAllows,
              ownOnly: builderKeeps,
              never: const {},
              givers: givers,
              protection: protection,
            ),
            const Role(
              id: 'all',
              name: 'everyone',
              position: 0,
              never: {},
              protection: {},
            ),
          ],
        ),
      ]
      ..memberList = [
        Member(
          id: 'ann',
          username: 'ann',
          displayName: 'Ann',
          roleIds: has ?? const {},
        ),
        ...people.where((person) => person.id != 'ann'),
      ];
  }

  Future<void> openRole(WidgetTester tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
  }

  Finder row(String title) => find.widgetWithText(PermissionRow, title);
  Finder inRow(String title, Finder what) =>
      find.descendant(of: row(title), matching: what);
  Finder inDialog(Finder what) =>
      find.descendant(of: find.byType(AlertDialog), matching: what);
  Finder entry(String name) => find.widgetWithText(CheckboxMenuButton, name);
  CheckboxListTile passes(WidgetTester tester) =>
      tester.widget(find.widgetWithText(CheckboxListTile, _mayPass));

  test('reads what a role says, also from a newer server', () {
    final role = Role.fromJson(const {
      'id': 'r',
      'name': 'R',
      'position': 1,
      'permissions': ['speak'],
      'own_only': ['speak'],
      'givers': ['g'],
      'protection': {
        'mute': ['g'],
        'move': <String>[],
        'something_new': ['g'],
      },
    });
    expect(role.ownOnly, {'speak'});
    expect(role.givers, {'g'});
    expect(role.protection, {
      Act.mute: {'g'},
      Act.move: <String>{},
    });
    final older = Role.fromJson(const {
      'id': 'r',
      'name': 'R',
      'position': 1,
      'permissions': ['speak'],
    });
    expect(older.protection, isNull);
    expect(older.givers, isEmpty);
  });

  testDesktop('chooses who can act on the people of a role', (tester) async {
    serve(
      protection: {
        Act.mute: {'mod'},
      },
    );
    await openRole(tester);
    expect(find.text('Limited for muting'), findsOneWidget);
    expect(row('Time out'), findsNothing);
    await tapOn(tester, find.text('Who can act on them'));
    expect(inRow('Remove or ban', find.text('Anyone above')), findsOneWidget);
    expect(inRow('Whisper to them', find.text('Anyone')), findsOneWidget);
    expect(inRow('Mute in a call', find.text('Moderator')), findsOneWidget);

    await tapOn(tester, inRow('Time out', find.byType(OutlinedButton)));
    // Only roles above it could do that anyway.
    expect(entry('Builder'), findsNothing);
    await tapOn(tester, entry('Lead'));
    await tapOn(tester, entry('Host'));
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(inRow('Time out', find.text('Lead, Host')), findsOneWidget);
    expect(find.text('Limited for timeouts and muting'), findsOneWidget);

    await tapOn(tester, inRow('Mute in a call', find.byType(OutlinedButton)));
    await tapOn(tester, entry('Anyone above'));

    it.permissions.roleEffect = const RoleEffect(
      stopped: {
        Act.timeOut: ['mako'],
      },
    );
    await tapOn(tester, button('Save'));
    expect(
      inDialog(
        find.text(
          'Time out: 1 person can no longer do this to people with Builder',
        ),
      ),
      findsOneWidget,
    );
    await tapOn(tester, button('Save anyway'));
    expect(
      it.api.log,
      contains(
        'change role builder, protection time_out by [host lead] mute by all, '
        'was time_out by all mute by [mod]',
      ),
    );
  });

  testDesktop('can keep everyone from whispering to a role', (tester) async {
    serve();
    await openRole(tester);
    await tapOn(tester, find.text('Who can act on them'));
    await tapOn(tester, inRow('Whisper to them', find.byType(OutlinedButton)));
    // Whispers don't go by rank.
    expect(entry('Builder'), findsOneWidget);
    await tapOn(tester, entry('Anyone'));
    expect(inRow('Whisper to them', find.text('Nobody')), findsOneWidget);
    // Nobody is stopped, so it saves without asking.
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains(
        'change role builder, protection whisper by [], was whisper by all',
      ),
    );
  });

  testDesktop('asks before others can hand out more', (tester) async {
    serve(givers: {'host'});
    await openRole(tester);
    expect(find.text('Also the role Host'), findsOneWidget);
    it.permissions.roleEffect = const RoleEffect(
      handedOut: {'delete_channels'},
      handedOutBy: ['host'],
    );
    await tapOn(tester, inRow('Read the log', find.byType(Checkbox)));
    await tapOn(tester, button('Save'));
    expect(
      inDialog(find.textContaining('The role Host can hand out Builder.')),
      findsOneWidget,
    );
    expect(it.api.log.where((line) => line.startsWith('change')), isEmpty);
    await tapOn(tester, button('Go back'));
    expect(it.api.log.where((line) => line.startsWith('change')), isEmpty);
    await tapOn(tester, button('Save'));
    await tapOn(tester, button('Save anyway'));
    expect(it.api.log, contains('change role builder, may view_log, was '));
  });

  testDesktop('names who can give a role, but not for a strong one', (
    tester,
  ) async {
    serve();
    await openRole(tester);
    await tapOn(tester, find.text('Who can give this role'));
    await tapOn(tester, button('Add a role'));
    await tapOn(tester, find.widgetWithText(MenuItemButton, 'Host'));
    expect(find.widgetWithText(InputChip, 'Host'), findsOneWidget);
    // What would let its people give roles can't be allowed any more.
    final all = inRow('Change roles and permissions', find.byType(Checkbox));
    await tapOn(tester, all);
    await tapOn(tester, find.text('Change roles and permissions'));
    for (final title in [
      'Make and change roles',
      'Give and take roles',
      'Change the permissions of a channel',
    ]) {
      final box = inRow(title, find.byType(Checkbox));
      expect(tester.widget<Checkbox>(box).value, isFalse, reason: title);
      expect(tester.widget<Checkbox>(box).onChanged, isNull, reason: title);
      expect(
        inRow(title, find.text('Not while other roles may give this one')),
        findsOneWidget,
      );
    }
    // The rest of the row was ticked, and is put back.
    await tapOn(tester, all);
    await tapOn(tester, button('Save'));
    expect(it.api.log, contains('change role builder, givers host, were '));
  });

  testDesktop('a role that changes roles can have nobody else give it', (
    tester,
  ) async {
    serve(builderAllows: {'give_roles'});
    await openRole(tester);
    await tapOn(tester, find.text('Who can give this role'));
    expect(
      find.textContaining('You can name no role here while this one allows'),
      findsOneWidget,
    );
    expect(button('Add a role'), findsNothing);
  });

  testDesktop('having a permission is not giving it', (tester) async {
    serve(builderAllows: {'send_messages', 'attach_files'});
    await openRole(tester);
    await tapOn(tester, find.text('Write messages'));
    expect(passes(tester).value, isTrue);
    await tapOn(tester, find.text(_mayPass));
    expect(passes(tester).value, isFalse);
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains('change role builder, own only send_messages, was '),
    );
  });

  testDesktop('what is no longer allowed is no longer kept back', (
    tester,
  ) async {
    serve(builderAllows: {'send_messages'}, builderKeeps: {'send_messages'});
    await openRole(tester);
    expect(isEnabled(tester, 'Save'), isFalse);
    await tapOn(tester, inRow('Write messages', find.byType(Checkbox)));
    await tapOn(tester, button('Save'));
    // The server takes it off the list by itself.
    expect(
      it.api.log,
      contains('change role builder, may , was send_messages'),
    );
  });

  testDesktop('offers no permission that the viewer may not give', (
    tester,
  ) async {
    serve(
      has: {'lead'},
      held: _most,
      leadAllows: _most,
      leadKeeps: {'send_messages', 'time_out_members'},
    );
    await openRole(tester);
    expect(
      inRow('Write messages', find.text('You may not give this to others')),
      findsOneWidget,
    );
    final box = inRow('Write messages', find.byType(Checkbox));
    expect(tester.widget<Checkbox>(box).onChanged, isNull);
    await tapOn(tester, find.text('Who can act on them'));
    final button = inRow('Time out', find.byType(OutlinedButton));
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    final other = inRow('Mute in a call', find.byType(OutlinedButton));
    expect(tester.widget<OutlinedButton>(other).onPressed, isNotNull);
  });

  testDesktop('one role that lets someone give it is enough', (tester) async {
    serve(
      has: {'lead', 'builder'},
      held: {'speak', 'connect'},
      leadAllows: {'speak', 'connect'},
      leadKeeps: {'speak', 'connect'},
      builderAllows: {'speak'},
    );
    await it.open(tester);
    expect(it.session.giveable, {'speak'});
    expect(it.session.giveableIn(_room), {'speak'});
  });

  testDesktop('an older server has none of it', (tester) async {
    serve(protection: null);
    await openRole(tester);
    expect(find.text('Who can act on them'), findsNothing);
    expect(find.text('Who can give this role'), findsNothing);
    await tapOn(tester, find.text('Write messages'));
    expect(find.byType(RoleChoices), findsOneWidget);
    expect(find.text(_mayPass), findsNothing);
  });

  group('the menu for a person', () {
    Future<List<String>> menu(WidgetTester tester, String userId) async {
      await it.openSettings(tester, 'People');
      await tapOn(
        tester,
        find.byWidgetPredicate(
          (widget) => widget is PersonMenu && widget.userId == userId,
        ),
      );
      return [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byWidgetPredicate((w) => w is MenuItemButton),
            matching: find.byType(Text),
          ),
        ))
          text.data ?? '',
      ];
    }

    testDesktop('leaves out what a role prevents', (tester) async {
      serve(
        has: {'lead'},
        held: _most,
        leadAllows: _most,
        protection: {
          Act.timeOut: {'mod'},
          Act.remove: {'lead'},
          Act.mute: {},
        },
      );
      final entries = await menu(tester, 'tess');
      expect(entries, isNot(contains('Time out')));
      expect(entries, contains('Ban from nullHybrid'));
      final session = it.session;
      expect(session.mayAct(Act.timeOut, 'tess'), isFalse);
      expect(session.mayAct(Act.remove, 'tess'), isTrue);
      expect(session.mayAct(Act.mute, 'tess', place: _room), isFalse);
      // Vee has no such role.
      expect(session.mayAct(Act.timeOut, 'vee'), isTrue);
    });

    testDesktop('the owner is never kept out', (tester) async {
      serve(protection: {Act.timeOut: {}, Act.remove: {}});
      expect(await menu(tester, 'tess'), contains('Time out'));
    });

    testDesktop('a role held in one channel protects there only', (
      tester,
    ) async {
      serve(
        has: {'lead'},
        held: _most,
        leadAllows: _most,
        protection: {Act.mute: {}},
      );
      it.permissions.held = [
        const PlaceRole(_room, userId: 'vee', roleId: 'builder'),
      ];
      await it.open(tester);
      expect(it.session.mayAct(Act.mute, 'vee', place: _room), isFalse);
      expect(it.session.mayAct(Act.mute, 'vee'), isTrue);
    });

    testDesktop('hands out a role without being able to give others', (
      tester,
    ) async {
      serve(has: {'host'}, held: const {'view_channel'}, givers: {'host'});
      expect(await menu(tester, 'vee'), contains('Roles'));
      await tapOn(tester, find.text('Roles').last);
      CheckboxListTile tile(String name) =>
          tester.widget(inDialog(find.widgetWithText(CheckboxListTile, name)));
      expect(tile('Builder').onChanged, isNotNull);
      expect(tile('Host').onChanged, isNull);
      await tapOn(tester, inDialog(find.text('Builder')));
      await tapOn(tester, inDialog(button('Save')));
      expect(it.api.log, contains('give builder vee'));
    });

    testDesktop('never to themselves, nor from people above', (tester) async {
      serve(has: {'host'}, givers: {'host'});
      await it.open(tester);
      final session = it.session;
      final builder = session.roleOf('builder')!;
      expect(session.mayGive(builder), isTrue);
      expect(session.mayGive(builder, 'ann'), isFalse);
      expect(session.mayChangeRolesOf('ann'), isFalse);
      // Mako is the owner here.
      expect(session.mayGive(builder, 'mako'), isTrue);
      expect(session.mayTake(builder, 'mako'), isFalse);
      expect(session.mayTake(builder, 'tess'), isTrue);
    });

    testDesktop('not with a role that says never', (tester) async {
      serve(has: {'host'}, givers: {'host'}, hostNever: {'give_roles'});
      await it.open(tester);
      expect(it.session.mayGive(it.session.roleOf('builder')!), isFalse);
    });

    testDesktop('in one channel, they also need what the role allows', (
      tester,
    ) async {
      serve(
        has: {'host'},
        held: const {'view_channel', 'speak'},
        builderAllows: {'speak'},
        givers: {'host'},
      );
      await it.open(tester);
      final session = it.session;
      Role builder() => session.roleOf('builder')!;
      expect(session.mayGiveIn(_room, builder(), 'vee'), isTrue);
      expect(session.mayGiveIn(_room, builder(), 'ann'), isFalse);
      expect(
        session.mayTakeIn(
          const PlaceRole(_room, userId: 'mako', roleId: 'builder'),
        ),
        isFalse,
      );
    });
  });

  testDesktop('the log says it in words', (tester) async {
    await it.open(tester);
    final entry = LogEntry(
      id: '1',
      createdAt: DateTime(2027),
      action: 'role_updated',
      actorId: 'mako',
      roleId: 'builder',
      details: const {
        'own_only': {
          'from': <String>[],
          'to': ['send_messages'],
        },
        'givers': {
          'from': ['Old'],
          'to': ['Host'],
        },
        'protection': {
          'from': {
            'mute': ['Lead'],
          },
          'to': {
            'time_out': ['Lead', 'Host'],
            'remove': <String>[],
          },
        },
      },
    );
    expect(
      logText(it.session, entry),
      'changed the role Builder: no longer lets them give to others: write '
      'messages; now lets these roles give it: Host; no longer lets these '
      'roles give it: Old; set who can act: Time out: only Lead and Host; set '
      'who can act: Remove or ban: nobody; lets anyone act again: Mute in a '
      'call',
    );
    final details = logDetails(
      tester.element(find.byType(Scaffold).first),
      it.session,
      entry,
    );
    expect(
      details,
      contains((
        'Who can act on them, now',
        'Time out: only Lead and Host; Remove or ban: nobody',
      )),
    );
    expect(details, contains(('Roles that may give it, now', 'Host')));
  });
}
