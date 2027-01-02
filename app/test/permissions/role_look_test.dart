import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/parts.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/theme/palette.dart';

import 'open_app.dart';

const _before = Preview(
  permissions: {'view_channel'},
  channels: {
    'netcode': {'view_channel', 'send_messages'},
    'room': {'view_channel', 'connect'},
  },
);

/// Opens the roadmap, closes the staff room, and takes writing in netcode away.
const _after = Preview(
  permissions: {'view_channel', 'kick_members'},
  channels: {
    'netcode': {'view_channel'},
    'roadmap': {'view_channel', 'send_messages'},
  },
);

const _held = {...all, 'explain_access'};

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp()
      ..settings.isTestVersion = true
      ..settings.triesLater = true
      ..api.serverList = [serverWith(held: _held, hasRolePreviews: true)];
    it.permissions.compared = const Compared(before: _before, after: _after);
  });

  Finder tick(String permission) => find.descendant(
    of: find.widgetWithText(PermissionRow, permission),
    matching: find.byType(Checkbox),
  );
  Finder listed(String name) => find.widgetWithText(ListButton, name);
  Finder marked(String name, String mark) =>
      find.descendant(of: listed(name), matching: find.text(mark));
  Finder bar(String text) => find.textContaining(text);

  Future<void> change(WidgetTester tester) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    await tapOn(tester, tick('Read the log'));
  }

  Future<void> look(WidgetTester tester) =>
      tapOn(tester, button('See it like this'));

  testDesktop('shows what a change that is not saved does for a role', (
    tester,
  ) async {
    await change(tester);
    expect(button('Preview as Builder'), findsNothing);
    await look(tester);
    expect(
      it.api.log.last,
      allOf(startsWith('try role builder'), endsWith('seen as builder')),
    );
    expect(bar('With your changes, which are not saved yet.'), findsOneWidget);
    expect(marked('roadmap', 'New'), findsOneWidget);
    expect(marked('Staff room', 'Gone'), findsOneWidget);
    expect(marked('netcode', 'Changed'), findsOneWidget);
    expect(marked('The whole server', 'Changed'), findsOneWidget);
    expect(bar("can't see yourself are left out"), findsOneWidget);

    await tapOn(tester, listed('roadmap'));
    expect(find.text('Builder could read this channel'), findsOneWidget);
    expect(bar('Builder could write here.'), findsOneWidget);
    await tapOn(tester, listed('netcode'));
    expect(bar('Builder could not write here.'), findsOneWidget);
    await tapOn(tester, listed('Staff room'));
    expect(find.text('Builder would no longer see Staff room'), findsOneWidget);
    await tapOn(tester, listed('The whole server'));
    expect(
      find.text('What Builder can do in the whole server'),
      findsOneWidget,
    );

    // What was changed is still there, and nothing was saved.
    await tapOn(tester, button('Back'));
    expect(bar('You are looking as'), findsNothing);
    expect(isEnabled(tester, 'Save'), isTrue);
    expect(tester.widget<Checkbox>(tick('Read the log')).value, isTrue);
    expect(it.api.log, hasLength(1));
  });

  testDesktop('looks without changes, and as several roles', (tester) async {
    it.permissions.compared = const Compared.unchanged(_before);
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    await look(tester);
    expect(it.api.log, ['preview, seen as builder']);
    expect(bar('As it is saved now.'), findsOneWidget);
    expect(bar('make no difference'), findsNothing);
    expect(bar('Builder can write here.'), findsOneWidget);

    await tapOn(tester, button('Builder'));
    await tapOn(tester, find.widgetWithText(CheckboxMenuButton, 'Moderator'));
    expect(it.api.log.last, 'preview, seen as builder mod');
    expect(find.text('someone with Moderator and Builder'), findsOneWidget);
    await tapOn(tester, find.widgetWithText(CheckboxMenuButton, 'Moderator'));
    await tapOn(tester, find.widgetWithText(CheckboxMenuButton, 'Builder'));
    expect(it.api.log.last, 'preview, seen as all');
    expect(find.text('someone without a role'), findsOneWidget);
  });

  testDesktop('offers only roles below the own one', (tester) async {
    it.api.serverList = [
      serverWith(
        ownerId: 'mako',
        hasRolePreviews: true,
        held: {'view_channel', 'manage_roles', 'explain_access'},
      ),
    ];
    it.api.memberList = const [
      Member(id: 'ann', username: 'ann', displayName: 'Ann', roleIds: {'mod'}),
    ];
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Moderator'));
    expect(button('See it like this'), findsNothing);
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    await look(tester);
    await tapOn(tester, button('Builder'));
    expect(find.byType(CheckboxMenuButton), findsOneWidget);
  });

  testDesktop('says when a change does nothing', (tester) async {
    it.permissions.compared = const Compared.unchanged(_before);
    await change(tester);
    await look(tester);
    expect(
      find.text('Your changes make no difference for Builder'),
      findsOneWidget,
    );
    it.permissions.compared = const Compared.unchanged(Preview());
    await tapOn(tester, button('Back'));
    await look(tester);
    expect(find.text('Builder sees no channel'), findsOneWidget);
  });

  testDesktop('can be tried again, and keeps the changes', (tester) async {
    await change(tester);
    it.permissions.lookProblem = const ApiException(
      ApiProblem.offline,
      'No answer.',
    );
    await look(tester);
    expect(find.text('This could not be loaded'), findsOneWidget);
    expect(find.text('No answer. Your changes are still there.'), findsOne);
    it.permissions.lookProblem = null;
    await tapOn(tester, button('Try again'));
    expect(marked('roadmap', 'New'), findsOneWidget);
    // Escape goes back too.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(isEnabled(tester, 'Save'), isTrue);
  });

  testDesktop('loads again only after a press when permissions changed', (
    tester,
  ) async {
    await change(tester);
    await look(tester);
    // Something else changed, which makes no difference here.
    it.api.serverList = [
      serverWith(held: _held, hasRolePreviews: true, seq: 101),
    ];
    await it.session.reload();
    await tester.pumpAndSettle();
    expect(bar('Someone just changed'), findsNothing);

    it.permissions.compared = const Compared(before: _after, after: _after);
    it.api.serverList = [
      serverWith(held: _held, hasRolePreviews: true, seq: 102),
    ];
    await it.session.reload();
    await tester.pumpAndSettle();
    expect(bar('Someone just changed'), findsOneWidget);
    expect(marked('roadmap', 'New'), findsOneWidget);
    await tapOn(tester, button('Load it again'));
    expect(marked('roadmap', 'New'), findsNothing);
    expect(bar('Someone just changed'), findsNothing);
  });

  testDesktop('ends when the role is deleted', (tester) async {
    await change(tester);
    await look(tester);
    it.api.serverList = [
      serverWith(
        held: _held,
        hasRolePreviews: true,
        seq: 101,
        roles: [
          for (final role in roles)
            if (role.id != 'builder') role,
        ],
      ),
    ];
    await it.session.reload();
    await tester.pumpAndSettle();
    expect(bar('You are looking as'), findsNothing);
  });

  testDesktop('the bar on top does nothing meanwhile', (tester) async {
    await change(tester);
    await look(tester);
    await tester.tap(find.text('nullHybrid'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(bar('You are looking as'), findsOneWidget);
  });

  testDesktop('shows a change in a channel', (tester) async {
    await it.openSettings(tester, 'Channel permissions');
    await tapOn(tester, find.byType(DropdownButtonFormField<Place>));
    await tapOn(tester, find.text('roadmap').last);
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    await tapOn(
      tester,
      find.descendant(
        of: find.widgetWithText(PermissionRow, 'Write messages'),
        matching: find.text('Deny'),
      ),
    );
    it.api.log.clear();
    await look(tester);
    expect(
      it.api.log,
      contains(
        'try channel roadmap {"role_id":"builder","allow":[],'
        '"deny":["send_messages"]}, seen as builder',
      ),
    );
    // The channel of the page is open.
    expect(find.text('Builder could read this channel'), findsOneWidget);
    await tapOn(tester, button('Back'));
    expect(find.text('Not saved yet'), findsOneWidget);
  });

  testWidgets('on a phone, back leads to the list and then out', (
    tester,
  ) async {
    await it.openSettings(tester, 'Roles', size: phone);
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    await tapOn(tester, tick('Read the log'));
    await look(tester);
    expect(listed('roadmap'), findsOneWidget);
    await tapOn(tester, listed('roadmap'));
    expect(find.text('Builder could read this channel'), findsOneWidget);
    expect(bar('You are looking as'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(listed('roadmap'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(bar('You are looking as'), findsNothing);
    expect(isEnabled(tester, 'Save'), isTrue);
  });

  testWidgets('fits on a phone with very large text', (tester) async {
    // The letters that tests have otherwise are far wider than the real ones.
    await tester.runAsync(() async {
      final letters = File('fonts/AtkinsonHyperlegibleNext.ttf')
          .readAsBytesSync();
      final font = FontLoader(Palette.textFont)
        ..addFont(Future.value(ByteData.sublistView(letters)));
      await font.load();
    });
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await it.openSettings(tester, 'Roles', size: phone);
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    await tapOn(tester, tick('Read the log'));
    await look(tester);
    await tapOn(tester, listed('roadmap'));
    expect(tester.takeException(), isNull);
    expect(button('Back'), findsOneWidget);
  });

  testDesktop('an older server keeps the preview', (tester) async {
    it.api.serverList = [serverWith(held: _held)];
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
    expect(button('See it like this'), findsNothing);
    expect(button('Preview as Builder'), findsOneWidget);
  });
}
