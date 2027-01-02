import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide Timeout;
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/person_menu.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import 'open_app.dart';

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  /// Ann as a moderator, below Mako and above Tess and Vee.
  void asModerator(Set<String> held) {
    it.api.serverList = [
      serverWith(ownerId: 'zed', held: {'view_channel', ...held}),
    ];
    it.api.memberList = [
      for (final member in people)
        if (member.id != 'ann') member,
      const Member(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        roleIds: {'mod'},
      ),
    ];
  }

  Finder menuOf(String name) => find.byTooltip('Options for $name');

  group('People', () {
    testDesktop('offers only what may be done to each person', (tester) async {
      asModerator({'kick_members', 'time_out_members'});
      await it.openSettings(tester, 'People');
      expect(menuOf('Mako'), findsNothing);
      expect(menuOf('Ann'), findsNothing);
      await tapOn(tester, menuOf('Tess'));
      expect(find.text('Time out'), findsOneWidget);
      expect(find.text('Remove from nullHybrid'), findsOneWidget);
      expect(find.text('Ban from nullHybrid'), findsNothing);
      expect(find.text('Roles'), findsNothing);
      expect(find.text('Banned'), findsNothing);
    });

    testDesktop('finds people by name', (tester) async {
      await it.openSettings(tester, 'People');
      await tester.enterText(field('Find by name'), 'TES');
      await tester.pumpAndSettle();
      expect(menuOf('Tess'), findsOneWidget);
      expect(menuOf('Vee'), findsNothing);
      await tester.enterText(field('Find by name'), 'nobody');
      await tester.pumpAndSettle();
      expect(find.text('Nobody has that name.'), findsOneWidget);
    });

    testDesktop('shows the first 100 of many people', (tester) async {
      it.api.memberList = [
        ...people,
        for (var i = 0; i < 120; i++)
          Member(id: 'm$i', username: 'm$i', displayName: 'Person $i'),
      ];
      await it.openSettings(tester, 'People');
      expect(
        find.text('And 24 more. Type a name to find them.'),
        findsOneWidget,
      );
    });

    testDesktop('times someone out, with a reason', (tester) async {
      await it.openSettings(tester, 'People');
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.text('Time out'));
      await tapOn(tester, find.text('10 minutes'));
      await tapOn(tester, find.text('1 day').last);
      await tester.enterText(
        field('Reason, if you want to give one'),
        ' Shouting ',
      );
      await tapOn(tester, button('Time out').last);
      expect(it.api.log, contains('time out tess for 1440: Shouting'));
      expect(find.byType(Dialog), findsNothing);
    });

    testDesktop('shows a timeout and ends it early', (tester) async {
      it.permissions.timedOut = [
        Timeout(
          userId: 'tess',
          until: DateTime.now().add(const Duration(days: 3)),
        ),
        Timeout(
          userId: 'gone',
          until: DateTime.now().add(const Duration(days: 3)),
        ),
      ];
      await it.openSettings(tester, 'People');
      expect(find.textContaining('Timed out until'), findsNWidgets(2));
      expect(find.text('Someone who left'), findsOneWidget);
      await tapOn(tester, find.text('End timeout'));
      expect(it.api.log, contains('end timeout gone'));
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.text('Time out'));
      await tapOn(tester, find.text('End it now'));
      expect(it.api.log, contains('end timeout tess'));
      expect(find.byType(Dialog), findsNothing);
    });

    testDesktop('removes someone only after asking', (tester) async {
      await it.openSettings(tester, 'People');
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.text('Remove from nullHybrid'));
      expect(it.api.log, isNot(contains('remove tess')));
      await tapOn(tester, find.text('Cancel'));
      expect(it.api.log, isNot(contains('remove tess')));
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.text('Remove from nullHybrid'));
      await tapOn(tester, find.text('Remove'));
      expect(it.api.log, contains('remove tess'));
    });

    final open = [
      for (final role in ['builder', 'lead'])
        Invite(
          id: 'to $role',
          code: 'c',
          roleId: role,
          expiresAt: DateTime.now().add(const Duration(days: 1)),
          maxUses: 1,
        ),
    ];

    testDesktop('offers to delete invites that would undo it', (tester) async {
      it.permissions.open = open;
      await it.openSettings(tester, 'People');
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.text('Remove from nullHybrid'));
      expect(
        find.text('Also delete the invite that gives Builder'),
        findsOneWidget,
      );
      it.api.log.clear();
      await tapOn(tester, find.text('Remove'));
      expect(it.api.log.take(2), ['delete invite to builder', 'remove tess']);
    });

    testDesktop('keeps those invites if told to', (tester) async {
      it.permissions.open = open;
      await it.openSettings(tester, 'People');
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Roles'));
      const offer = 'Also delete the invite that gives Builder';
      expect(find.text(offer), findsNothing);
      await tapOn(tester, find.widgetWithText(CheckboxListTile, 'Builder'));
      await tapOn(tester, find.text(offer));
      await tapOn(tester, find.text('Save'));
      expect(it.api.log, contains('take builder tess'));
      expect(it.api.log, isNot(contains('delete invite to builder')));
    });

    testDesktop('keeps a refused ban open and says why', (tester) async {
      await it.openSettings(tester, 'People');
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.text('Ban from nullHybrid'));
      it.permissions.refusal = const ApiException(
        ApiProblem.forbidden,
        'You cannot do that.',
      );
      await tapOn(tester, find.text('Ban'));
      expect(find.text('You cannot do that.'), findsOneWidget);
      await tapOn(tester, find.text('Ban'));
      expect(find.byType(Dialog), findsNothing);
      expect(it.api.log, contains('ban tess: '));
    });

    testDesktop('undoes a ban', (tester) async {
      it.permissions.banned = [
        Ban(
          userId: 'rude',
          username: 'rude',
          createdAt: DateTime(2026, 1, 2),
          reason: 'Spam',
          bannedBy: 'mako',
        ),
      ];
      await it.openSettings(tester, 'People');
      expect(find.textContaining('By Mako. Spam'), findsOneWidget);
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log, contains('undo ban rude'));
      expect(find.text('Nobody'), findsOneWidget);
    });

    testDesktop('changes only the roles that were ticked', (tester) async {
      asModerator({'manage_roles'});
      await it.openSettings(tester, 'People');
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Roles'));
      Finder tick(String role) => find.widgetWithText(CheckboxListTile, role);
      expect(tester.widget<CheckboxListTile>(tick('Lead')).onChanged, isNull);
      expect(
        tester.widget<CheckboxListTile>(tick('Moderator')).onChanged,
        isNull,
      );
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, tick('Builder'));
      await tapOn(tester, find.text('Save'));
      expect(it.api.log, contains('take builder tess'));
      expect(it.api.log.where((line) => line.startsWith('give')), isEmpty);
    });
  });

  for (final (what, sound, isOff) in [
    ('Turn off join sound', 'horn', false),
    ('Allow join sound', null, true),
  ]) {
    testDesktop('someone with a join sound has "$what"', (tester) async {
      asModerator({'mute_members', 'kick_members'});
      it.api.memberList = [
        for (final member in it.api.memberList)
          if (member.id != 'tess') member,
        Member(
          id: 'tess',
          username: 'tess',
          displayName: 'Tess',
          joinSound: sound,
          isJoinSoundOff: isOff,
        ),
      ];
      await it.openSettings(tester, 'People');
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.text(what));
      expect(it.permissions.joinSoundsOff, [('tess', !isOff)]);
    });
  }

  for (final (what, banner, isOff) in [
    ('Turn off their banner', 'b1', false),
    ('Turn their banner on again', null, true),
  ]) {
    testDesktop('someone with a banner has "$what"', (tester) async {
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      asModerator({'turn_off_banners', 'kick_members'});
      it.api.memberList = [
        for (final member in it.api.memberList)
          if (member.id != 'tess') member,
        Member(
          id: 'tess',
          username: 'tess',
          displayName: 'Tess',
          banner: banner,
          isBannerOff: isOff,
        ),
      ];
      await it.openSettings(tester, 'People');
      await tapOn(tester, menuOf('Tess'));
      await tapOn(tester, find.text(what));
      expect(it.permissions.bannersOff, [('tess', !isOff)]);
      expect(
        find.text(
          "Tess's banner is ${isOff ? 'on again' : 'off'} on nullHybrid.",
        ),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Undo'));
      expect(it.permissions.bannersOff.last, ('tess', isOff));
    });
  }

  testDesktop('nobody has an entry for a banner that is not there', (
    tester,
  ) async {
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    asModerator({'turn_off_banners', 'kick_members'});
    await it.openSettings(tester, 'People');
    await tapOn(tester, menuOf('Tess'));
    expect(find.textContaining('banner'), findsNothing);
  });

  testDesktop('the person menu can hold more entries', (tester) async {
    asModerator({});
    await it.open(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: PersonMenu(
            session: it.session,
            userId: 'tess',
            before: const [Text('Volume')],
          ),
        ),
      ),
    );
    await tapOn(tester, menuOf('Tess'));
    expect(find.text('Volume'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testDesktop('a message leads to what can be done about its writer', (
    tester,
  ) async {
    it.api.post('netcode', 'Hello', by: 'tess');
    await it.open(tester);
    await tapOn(tester, find.text('netcode').first);
    final tile = find.byType(MessageTile);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(tile));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    await tapOn(tester, find.byTooltip('Message options'));
    await tapOn(tester, find.byType(SubmenuButton));
    await tapOn(tester, find.text('Why can they do this?'));
    expect(find.text('Tess'), findsWidgets);
    expect(find.byType(MessageTile), findsNothing);
  });

  group('Someone timed out', () {
    testDesktop('is told so instead of being offered to write or join', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'mako',
          held: {'view_channel'},
          timedOutUntil: DateTime.now().add(const Duration(days: 2)),
        ),
      ];
      await it.open(tester);
      await tapOn(tester, find.text('netcode').first);
      expect(find.textContaining('You are timed out until'), findsOneWidget);
      await tapOn(tester, find.text('Staff room').first);
      expect(find.textContaining('You are timed out until'), findsOneWidget);
      expect(find.text('Join'), findsNothing);
    });

    testDesktop('can write again once it ends', (tester) async {
      it.api.serverList = [
        serverWith(
          ownerId: 'mako',
          held: {'view_channel'},
          timedOutUntil: DateTime.now().add(const Duration(minutes: 5)),
        ),
      ];
      await it.open(tester);
      await tapOn(tester, find.text('netcode').first);
      it.api.serverList = [serverWith(ownerId: 'mako')];
      await tester.pump(const Duration(minutes: 4));
      expect(find.textContaining('You are timed out until'), findsOneWidget);
      await tester.pump(const Duration(minutes: 1, seconds: 2));
      await tester.pumpAndSettle();
      expect(find.textContaining('You are timed out until'), findsNothing);
    });
  });

  group('Invites', () {
    final ends = DateTime.now().add(const Duration(days: 5));

    testDesktop('makes one that gives a role below the maker', (tester) async {
      asModerator({'create_invites', 'manage_roles'});
      await it.openSettings(tester, 'Invites');
      await tapOn(tester, find.text('None'));
      expect(find.text('Moderator'), findsNothing);
      await tapOn(tester, find.text('Builder').last);
      await tapOn(tester, find.text('Make invite'));
      expect(
        it.api.log,
        contains(allOf(startsWith('invite to s1'), endsWith('as builder'))),
      );
    });

    testDesktop('offers no role to someone who gives none', (tester) async {
      asModerator({'create_invites'});
      await it.openSettings(tester, 'Invites');
      expect(find.text('They get the role'), findsNothing);
      expect(find.text('You only see invites that you made.'), findsOneWidget);
    });

    testDesktop('lists, copies and deletes those that work', (tester) async {
      it.permissions.open = [
        Invite(
          id: 'i1',
          code: 'c0de',
          expiresAt: ends,
          maxUses: 5,
          uses: 2,
          roleId: 'builder',
          createdBy: 'mako',
        ),
        Invite(id: 'i2', code: null, expiresAt: ends, maxUses: 1),
        Invite(id: 'used', code: 'x', expiresAt: ends, maxUses: 1, uses: 1),
        Invite(id: 'old', code: 'y', expiresAt: DateTime(2020), maxUses: 1),
      ];
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      await it.openSettings(tester, 'Invites');
      expect(
        find.text('For 3 more people, gives the role Builder'),
        findsOneWidget,
      );
      expect(find.textContaining('Made by Mako'), findsOneWidget);
      expect(find.text('Delete'), findsNWidgets(2));
      await tapOn(tester, find.text('Copy'));
      expect(copied.single, endsWith('#c0de'));
      await tapOn(tester, find.text('Delete').first);
      expect(it.api.log, contains('delete invite i1'));
      expect(find.text('Delete'), findsOneWidget);
    });
  });
}
