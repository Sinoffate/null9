import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/log_details.dart';
import 'package:null9/permissions/log_text.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/permissions/parts.dart';
import 'package:null9/permissions/person_menu.dart';
import 'package:null9/permissions/ranks.dart';

import 'open_app.dart';

const _netcode = Place.channel('netcode');
const _room = Place.channel('room');
const _staff = Place.group('staff');
const _tessInRoom = PlaceRole(_room, userId: 'tess', roleId: 'host');
const _veeInStaff = PlaceRole(_staff, userId: 'vee', roleId: 'host');

void main() {
  late OpenApp it;

  /// Ann owns the server unless [ownerId] says otherwise. Hosts rank between moderators and
  /// builders.
  void serve({
    String ownerId = 'ann',
    Set<String>? held,
    bool knowsPlaceRoles = true,
    String? temporaryRoleId,
    Set<String> hostNever = const {},
  }) {
    it.api.serverList = [
      serverWith(
        ownerId: ownerId,
        held: held ?? knownPermissions,
        hasParts: true,
        knowsPlaceRoles: knowsPlaceRoles,
        temporaryRoleId: temporaryRoleId,
        roles: [
          const Role(id: 'lead', name: 'Lead', position: 4),
          const Role(
            id: 'mod',
            name: 'Moderator',
            position: 3,
            permissions: {'kick_members'},
            never: {},
          ),
          Role(
            id: 'host',
            name: 'Host',
            position: 2,
            permissions: const {'mute_members', 'speak', 'view_log'},
            never: hostNever,
          ),
          const Role(id: 'builder', name: 'Builder', position: 1, never: {}),
          const Role(
            id: 'all',
            name: 'everyone',
            position: 0,
            permissions: {'view_channel', 'send_messages'},
            never: {},
          ),
        ],
      ),
    ];
  }

  setUp(() {
    it = OpenApp();
    serve();
  });

  Future<void> openPlace(WidgetTester tester, String name) async {
    await it.openSettings(tester, 'Channel permissions');
    await tapOn(tester, find.byType(DropdownButtonFormField<Place>));
    await tapOn(tester, find.text(name).last);
  }

  Finder inDialog(Finder what) =>
      find.descendant(of: find.byType(AlertDialog), matching: what);

  Future<void> choose<T>(WidgetTester tester, String name) async {
    await tapOn(tester, inDialog(find.byType(DropdownButtonFormField<T>)));
    await tapOn(tester, find.text(name).last);
  }

  testDesktop('gives a role in one channel, after saying what it does', (
    tester,
  ) async {
    await openPlace(tester, 'netcode');
    expect(find.text('People with a role only here'), findsOneWidget);
    expect(find.text('Nobody'), findsOneWidget);
    it.permissions.roleEffect = const RoleEffect(
      people: [
        AffectedPerson('tess', gained: {'mute_members', 'speak'}),
      ],
    );
    await tapOn(tester, button('Give a role here'));
    expect(find.text('Give a role in netcode'), findsOneWidget);
    expect(isEnabled(tester, 'Give the role'), isFalse);
    await tapOn(tester, button('Choose a person'));
    await tapOn(tester, find.widgetWithText(PickRow, 'Tess').last);
    await choose<String>(tester, 'Host');
    expect(it.api.log.last, 'try give host tess only in channel netcode');
    expect(
      inDialog(find.textContaining('Tess will also be able to: ')),
      findsOneWidget,
    );
    expect(
      inDialog(
        find.textContaining(
          'Ranks there above: Builder and Everyone. Tess cannot act on anyone '
          'else.',
        ),
      ),
      findsOneWidget,
    );
    // Reading the log counts only for the whole server.
    expect(inDialog(find.textContaining('The rest of this role')), findsOne);
    await tapOn(tester, button('Give the role'));
    expect(it.api.log, contains('give host tess only in channel netcode'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(PickRow, 'Host'), findsNWidgets(2));
  });

  testDesktop('says why the server refuses, and gives nothing', (tester) async {
    await openPlace(tester, 'netcode');
    await tapOn(tester, button('Give a role here'));
    await tapOn(tester, button('Choose a person'));
    await tapOn(tester, find.widgetWithText(PickRow, 'Tess').last);
    it.permissions.trialRefusal = const ApiException(
      ApiProblem.forbidden,
      'You cannot give that.',
    );
    await choose<String>(tester, 'Host');
    expect(find.textContaining('You cannot give that.'), findsOneWidget);
    expect(isEnabled(tester, 'Give the role'), isFalse);
  });

  testDesktop('a channel that follows its group shows those of the group', (
    tester,
  ) async {
    it.permissions.held = [_tessInRoom, _veeInStaff];
    await openPlace(tester, 'Staff room');
    expect(find.text('Host. From the group Staff'), findsOneWidget);
    await tapOn(tester, find.widgetWithText(PickRow, 'Vee'));
    expect(find.text('Vee, Host'), findsOneWidget);
    expect(
      find.text('Only in Staff and the channels that follow it'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Ranks here above Builder and Everyone, and below Lead and Moderator',
      ),
      findsOneWidget,
    );
    it.permissions.roleEffect = const RoleEffect(
      people: [
        AffectedPerson('vee', lost: {'speak'}),
      ],
    );
    await tapOn(tester, button('Take this role away'));
    expect(find.textContaining('Vee can no longer: talk in calls.'), findsOne);
    await tapOn(tester, button('Take away'));
    expect(it.api.log, contains('take host vee only in group staff'));
    expect(find.text('Host. From the group Staff'), findsNothing);
    expect(find.text('Everyone in Staff room'), findsOneWidget);
    // It can be given in the group from here too.
    await tapOn(tester, button('Give a role here'));
    await choose<Place>(tester, 'Staff (group)');
    expect(find.text('For all channels that follow the group'), findsOneWidget);
  });

  testDesktop('an older server has nothing of it', (tester) async {
    serve(knowsPlaceRoles: false);
    await openPlace(tester, 'netcode');
    expect(find.text('People with a role only here'), findsNothing);
    expect(find.text('Give and take roles that count only here'), findsNothing);
    expect(it.api.log, isNot(contains('place roles')));
    expect({
      for (final part in it.session.permissionRows.forPlace(null).each)
        part.name,
    }, isNot(contains('give_roles')));
  });

  testDesktop('ranks people in a place by what they hold there', (
    tester,
  ) async {
    // Mako owns the server, and Ann has no role in all of it.
    serve(ownerId: 'mako', held: {'view_channel', 'mute_members', 'speak'});
    it.permissions.held = [
      const PlaceRole(_room, userId: 'ann', roleId: 'host'),
    ];
    await it.open(tester);
    const tess = Subject.person('tess');
    expect(it.session.outranks(tess), isFalse);
    expect(it.session.outranksIn(_netcode, tess), isFalse);
    expect(it.session.outranksIn(_room, tess), isTrue);
    expect(it.session.outranksIn(_room, const Subject.role('host')), isFalse);
    expect(it.session.outranksIn(_room, const Subject.person('mako')), isFalse);
    // The color of a name comes only from the whole server.
    expect(it.session.rolesOf('ann'), isEmpty);
  });

  testDesktop('in a group, everyone counts as in the channels that follow it', (
    tester,
  ) async {
    serve(ownerId: 'mako');
    it.permissions.held = [
      const PlaceRole(_staff, userId: 'ann', roleId: 'host'),
      const PlaceRole(_room, userId: 'tess', roleId: 'mod'),
    ];
    await it.open(tester);
    expect(it.session.rankIn(_room, 'ann'), 2);
    expect(it.session.outranksIn(_staff, const Subject.person('vee')), isTrue);
    expect(
      it.session.outranksIn(_staff, const Subject.person('tess')),
      isFalse,
    );
  });

  testDesktop('offers only roles that the person could give there', (
    tester,
  ) async {
    serve(
      ownerId: 'mako',
      held: {'view_channel', 'give_roles', 'mute_members'},
      hostNever: {'poke'},
    );
    it.permissions.held = [
      const PlaceRole(_netcode, userId: 'ann', roleId: 'mod'),
    ];
    await it.open(tester);
    List<String> offered() => [
      for (final role in it.session.server!.roles)
        if (it.session.mayGiveIn(_netcode, role)) role.id,
    ];
    // A host may also speak, which Ann may not.
    expect(offered(), ['builder']);
    expect(it.session.mayGiveSomeIn(_room), isFalse);
  });

  testDesktop("a person's roles are in two lists", (tester) async {
    it.permissions.held = [_tessInRoom];
    await it.openSettings(tester, 'People');
    expect(find.text('tess. Builder. Host in Staff room'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Options for Tess').last);
    await tapOn(tester, find.text('Roles').last);
    expect(find.text('Roles in the whole server'), findsOneWidget);
    expect(find.text('Roles in one place'), findsOneWidget);
    expect(find.text('Only in Staff room'), findsOneWidget);
    await tapOn(tester, inDialog(button('Take away')));
    await tapOn(tester, button('Take away').last);
    expect(it.api.log, contains('take host tess only in channel room'));
    expect(find.text('Only in Staff room'), findsNothing);
    expect(inDialog(find.textContaining('None.')), findsOneWidget);
    await tapOn(tester, button('Give a role in one place'));
    expect(find.text('To Tess'), findsOneWidget);
  });

  testDesktop('the menu in a call names the role held there', (tester) async {
    it.permissions.held = [_tessInRoom];
    await it.open(tester);
    Future<void> menuFor(Channel? call) async {
      final menu = MenuController();
      await tester.pumpWidget(
        MaterialApp(
          theme: Theme.of(tester.element(find.byType(Scaffold).first)),
          home: Scaffold(
            body: PersonMenu(
              session: it.session,
              userId: 'tess',
              call: call,
              controller: menu,
            ),
          ),
        ),
      );
      menu.open();
      await tester.pumpAndSettle();
    }

    await menuFor(it.session.channelOf('room'));
    expect(find.text('Host in Staff room'), findsOneWidget);
    expect(find.text('Give a role in Staff room'), findsOneWidget);
  });

  testDesktop('chooses the role for whoever makes a temporary channel', (
    tester,
  ) async {
    await it.openSettings(tester, 'Server');
    await tapOn(tester, find.byType(DropdownButtonFormField<String?>));
    await tapOn(tester, find.text('Host').last);
    await tapOn(tester, button('Save'));
    expect(it.api.log, contains('change server {"temporary_role":"host"}'));
  });

  testDesktop('previews a role as if held in one place', (tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Host'));
    await tapOn(tester, button('Preview as Host'));
    expect(it.api.log.last, 'preview host');
    await tapOn(tester, find.byType(DropdownButtonFormField<Place?>));
    await tapOn(tester, find.text('netcode').last);
    expect(it.api.log.last, 'preview host only in channel netcode');
    expect(find.textContaining('Host, only in netcode, can see'), findsOne);
  });

  testDesktop('says why someone can, also from the group', (tester) async {
    it.permissions
      ..held = [_veeInStaff, _tessInRoom]
      ..whyAnswer = const Reasons([
        Reason(
          permission: 'speak',
          isAllowed: true,
          decidedBy: 'role_held_here',
          roleIds: ['host'],
        ),
      ], groupId: 'staff');
    await openPlace(tester, 'Staff room');
    await tapOn(tester, button('Why can they do this?'));
    await tapOn(tester, find.text('Choose a person'));
    await tapOn(tester, find.widgetWithText(PickRow, 'Vee'));
    expect(
      find.text(
        'Allowed by the role Host, which Vee holds only in the group Staff',
      ),
      findsOneWidget,
    );
    expect(find.text('Only here: Host.'), findsOneWidget);
    await tapOn(tester, button('Vee'));
    await tapOn(tester, find.widgetWithText(PickRow, 'Tess'));
    expect(
      find.text('Allowed by the role Host, which Tess holds only here'),
      findsOneWidget,
    );
  });

  testDesktop('the log says where a role was given', (tester) async {
    await it.open(tester);
    LogEntry entry(String action, {String? channelId, Json? details}) =>
        LogEntry(
          id: '1',
          createdAt: DateTime(2026),
          action: action,
          roleId: channelId == null ? null : 'host',
          userId: channelId == null ? null : 'tess',
          channelId: channelId,
          details: details ?? const {},
        );
    expect(
      logText(it.session, entry('role_given', channelId: 'room')),
      'gave Tess the role Host only in Staff room',
    );
    final change = entry(
      'server_updated',
      details: {
        'temporary_role_id': {'from': null, 'to': 'host'},
      },
    );
    expect(
      logText(it.session, change),
      'changed the role for whoever makes a temporary channel',
    );
    final lines = logDetails(
      tester.element(find.byType(Scaffold).first),
      it.session,
      change,
    );
    expect(lines.map((line) => line.$2), containsAll(['None', 'Host']));
  });
}
