import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/parts.dart';

import 'open_app.dart';

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  /// Ann as a lead, with fewer permissions, on a server of Mako's.
  void asLead() {
    it.api.serverList = [
      serverWith(
        ownerId: 'mako',
        held: {'view_channel', 'manage_roles', 'kick_members'},
      ),
    ];
    it.api.memberList = [
      for (final member in people)
        if (member.id != 'ann') member,
      const Member(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        roleIds: {'lead'},
      ),
    ];
  }

  Finder tick(String permission) => find.descendant(
    of: find.widgetWithText(PermissionRow, permission),
    matching: find.byType(Checkbox),
  );

  testDesktop('only shows server settings to people who can use them', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'view_channel', 'send_messages'}),
    ];
    // Those who run the installation may always see its version.
    it.api.account = const Account(
      id: 'ann',
      username: 'ann',
      displayName: 'Ann',
      isAdmin: false,
    );
    await it.open(tester);
    expect(find.text('Server settings'), findsNothing);
  });

  testDesktop('counts who has each role, the highest first', (tester) async {
    await it.openSettings(tester, 'Roles');
    double top(String text) =>
        tester.getTopLeft(find.widgetWithText(PickRow, text)).dy;
    expect(top('Lead'), lessThan(top('Moderator')));
    expect(top('Builder'), lessThan(top('Everyone')));
    expect(
      find.descendant(
        of: find.widgetWithText(PickRow, 'Everyone'),
        matching: find.text('4 people'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(PickRow, 'Builder'),
        matching: find.text('1 person'),
      ),
      findsOneWidget,
    );
  });

  testDesktop('saves only what changed, and keeps what it does not know', (
    tester,
  ) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Moderator'));
    expect(isEnabled(tester, 'Save'), isFalse);
    await tapOn(tester, tick('Read the log'));
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains(
        'change role mod, may from_a_newer_server kick_members view_log, '
        'was from_a_newer_server kick_members',
      ),
    );
  });

  testDesktop('gives a role a color, and takes it away', (tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Moderator'));
    expect(isEnabled(tester, 'Save'), isFalse);
    await tapOn(tester, find.byTooltip('Teal'));
    // How it looks on a dark and on a light theme.
    expect(find.text('Ann'), findsNWidgets(2));
    await tapOn(tester, button('Save'));
    expect(it.api.log, contains('change role mod, color #4fd1c5'));
    // The notice that it worked covers the button.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tapOn(tester, button('Other color'));
    await tester.enterText(field('Code'), '#123456');
    await tester.pumpAndSettle();
    await tapOn(tester, button('Use it'));
    expect(find.byTooltip('Your own'), findsOneWidget);
    expect(find.textContaining('lighter or darker'), findsOneWidget);
    await tapOn(tester, button('Save'));
    expect(it.api.log, contains('change role mod, color #123456'));

    await tapOn(tester, find.byTooltip('Teal'));
    await tapOn(tester, find.byTooltip('No color'));
    // It had none, so there is nothing to save.
    expect(isEnabled(tester, 'Save'), isFalse);

    await tapOn(tester, find.widgetWithText(PickRow, 'Everyone'));
    expect(find.byTooltip('Teal'), findsNothing);
  });

  testDesktop('hides a role in the people list', (tester) async {
    it.api.serverList = [
      serverWith(
        roles: [
          for (final role in roles)
            Role(
              id: role.id,
              name: role.name,
              position: role.position,
              isHiddenInList: false,
            ),
        ],
      ),
    ];
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Moderator'));
    final hide = find.text('Hide in the people list');
    await tapOn(tester, hide);
    await tapOn(tester, button('Save'));
    expect(it.api.log, contains('change role mod, hidden true'));

    await tapOn(tester, find.widgetWithText(PickRow, 'Everyone'));
    expect(hide, findsNothing);
  });

  testDesktop('offers no hiding on a server that is too old for it', (
    tester,
  ) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Moderator'));
    expect(find.text('Hide in the people list'), findsNothing);
  });

  testDesktop('says when a role could not be saved', (tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    await tester.enterText(field('Role name'), 'Maker');
    await tester.pumpAndSettle();
    it.permissions.refusal = const ApiException(ApiProblem.refused, 'Too long');
    await tapOn(tester, button('Save'));
    expect(find.text('Too long'), findsOneWidget);
    expect(isEnabled(tester, 'Save'), isTrue);
  });

  testDesktop('shows a role as it is now when someone else changed it', (
    tester,
  ) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Moderator'));
    await tester.enterText(field('Role name'), 'Mine');
    await tapOn(tester, tick('Read the log'));
    it.api.serverList = [
      serverWith(
        roles: [
          for (final role in roles)
            role.id == 'mod'
                ? const Role(id: 'mod', name: 'Helper', position: 2)
                : role,
        ],
      ),
    ];
    it.permissions.refusal = const ApiException(ApiProblem.conflict, 'Changed');
    await tapOn(tester, button('Save'));
    expect(
      find.textContaining('Someone else changed this role'),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextField, 'Helper'), findsOneWidget);
    for (final permission in ['Read the log', 'Remove people']) {
      expect(tester.widget<Checkbox>(tick(permission)).value, isFalse);
    }
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('offers only what this person may give', (tester) async {
    asLead();
    await it.openSettings(tester, 'Roles');
    expect(find.textContaining('Your highest role is Lead'), findsOneWidget);
    expect(find.byTooltip('Move Lead down'), findsNothing);
    await tapOn(tester, find.widgetWithText(PickRow, 'Moderator'));
    expect(tester.widget<Checkbox>(tick('Remove people')).onChanged, isNotNull);
    expect(tester.widget<Checkbox>(tick('Read the log')).onChanged, isNull);
    expect(
      find.text('You cannot give this, because you do not have it'),
      findsWidgets,
    );
    // Up would put it level with their own role.
    IconButton move(String tooltip) => tester.widget(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(IconButton),
      ),
    );
    expect(move('Move Moderator up').onPressed, isNull);
    expect(move('Move Moderator down').onPressed, isNotNull);
    await tapOn(tester, find.widgetWithText(PickRow, 'Lead'));
    expect(button('Save'), findsNothing);
  });

  testDesktop('moves a role with buttons', (tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.byTooltip('Move Builder up'));
    expect(it.api.log, contains('change role builder, to 2'));
  });

  testDesktop('asks before deleting a role', (tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    await tapOn(tester, button('Delete role'));
    expect(it.api.log, isNot(contains('delete role builder')));
    await tapOn(
      tester,
      find.descendant(
        of: find.byType(ActionDialog),
        matching: button('Delete role'),
      ),
    );
    expect(it.api.log, contains('delete role builder'));
  });

  testDesktop('makes a role from a starting point, within limits', (
    tester,
  ) async {
    asLead();
    it.permissions.offers = const [
      ReadyMadeRole('Moderator', {'kick_members', 'ban_members'}),
    ];
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, button('Make a role'));
    await tapOn(tester, find.text('Start as Moderator'));
    expect(find.textContaining('is left out'), findsOneWidget);
    await tapOn(tester, button('Make role'));
    expect(it.api.log, contains('make role Moderator: kick_members'));
  });

  testWidgets('shows the list and one role in turn on a phone', (tester) async {
    await it.openSettings(tester, 'Roles', size: phone);
    expect(find.text('Role name'), findsNothing);
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    expect(find.text('Role name'), findsOneWidget);
    await tapOn(tester, find.text('All roles'));
    expect(find.text('Role name'), findsNothing);
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.text('Channel permissions'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.text('netcode'), findsOneWidget);
  });
}
