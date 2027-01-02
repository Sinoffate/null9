import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/names.dart';
import 'package:null9/permissions/parts.dart';
import 'package:null9/screens/channel_list.dart';

import 'open_app.dart';

const _deleting = "Delete other people's messages";
const _channels = 'Make, change and delete channels';
const _shares = 'Share a screen';

/// Everything that a server with the parts knows, as in its permissions.rs.
const _onServer = {
  'view_channel',
  'send_messages',
  'manage_messages',
  'manage_channels',
  'manage_roles',
  'manage_server',
  'create_invites',
  'kick_members',
  'ban_members',
  'connect',
  'speak',
  'share_screen',
  'administrator',
  'attach_files',
  'mute_members',
  'move_members',
  'time_out_members',
  'view_log',
  'handle_reports',
  'add_reactions',
  'whisper',
  'priority_speaker',
  'make_temporary_channels',
  'share_themes',
  'remove_themes',
  'remove_reactions',
  'start_streams',
  'share_sound',
  'turn_off_join_sounds',
  'take_out_members',
  'join_full_channels',
  'record_calls',
  'use_join_sound',
  'view_bans',
  'undo_bans',
  'make_channels',
  'delete_channels',
  'arrange_channels',
  'change_channel_sound',
  'give_roles',
  'change_channel_permissions',
  'explain_access',
  'limit_shares',
  'switch_recording',
  'set_away_channel',
  'manage_invites',
  'poke',
  'give_badges',
  'edit_shelf',
  'invite_guests',
  'make_events',
  'open_incidents',
  'restart_game_servers',
  'pin_messages',
  'save_copies',
  'manage_emoji',
  'use_camera',
  'lock_down',
  'turn_off_banners',
  'edit_welcome',
};

void main() {
  late OpenApp it;
  setUp(() => it = OpenApp());

  void serve({
    Set<String> held = _onServer,
    String ownerId = 'ann',
    bool hasParts = true,
    Set<String> builder = const {},
  }) => it.api.serverList = [
    serverWith(
      hasParts: hasParts,
      held: held,
      ownerId: ownerId,
      roles: [
        for (final role in roles)
          role.id == 'builder'
              ? Role(
                  id: role.id,
                  name: role.name,
                  position: role.position,
                  permissions: builder,
                )
              : role,
      ],
    ),
  ];

  Finder row(String title) => find.widgetWithText(PermissionRow, title);
  Finder box(String title) =>
      find.descendant(of: row(title), matching: find.byType(Checkbox));
  bool? isTicked(WidgetTester tester, String title) =>
      tester.widget<Checkbox>(box(title)).value;
  Finder choice(String title, String setting) =>
      find.descendant(of: row(title), matching: find.text(setting));

  Future<void> openRole(WidgetTester tester, String name) async {
    await it.openSettings(tester, 'Roles');
    await tapOn(tester, find.widgetWithText(PickRow, name));
  }

  Future<void> openPlace(WidgetTester tester, String name) async {
    await it.openSettings(tester, 'Channel permissions');
    await tapOn(tester, find.byType(DropdownButtonFormField<Place>));
    await tapOn(tester, find.text(name).last);
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Find a permission'),
      text,
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
  }

  group('the rows', () {
    test('have every permission once', () {
      final names = [
        for (final part in permissionGroups(hasParts: true).each) part.name,
      ];
      expect(names.toSet(), _onServer);
      expect(names, hasLength(_onServer.length));
      expect(knownPermissions, _onServer);
    });

    test('for one channel leave out what counts only on the server', () {
      Set<String> of(ChannelKind? kind) => {
        for (final part in permissionGroups(hasParts: true).forPlace(kind).each)
          part.name,
      };
      expect(of(ChannelKind.text), {
        'view_channel',
        'send_messages',
        'attach_files',
        'add_reactions',
        'manage_messages',
        'remove_reactions',
        'pin_messages',
        'save_copies',
        'manage_channels',
        'delete_channels',
        'arrange_channels',
        'give_roles',
        'change_channel_permissions',
        'explain_access',
      });
      expect(of(ChannelKind.voice), isNot(contains('make_channels')));
      expect(of(null), contains('make_channels'));
      for (final kind in [null, ...ChannelKind.values]) {
        expect(of(kind), isNot(contains('manage_roles')));
        expect(of(kind), isNot(contains('administrator')));
      }
    });

    test('are the old ones for an older server', () {
      final rows = [...permissionGroups(hasParts: false)];
      expect(rows.where((row) => row.hasParts), isEmpty);
      final names = {for (final part in rows.each) part.name};
      expect(
        names,
        _onServer.difference({
          'share_themes',
          'remove_themes',
          'remove_reactions',
          'start_streams',
          'share_sound',
          'turn_off_join_sounds',
          'turn_off_banners',
          'take_out_members',
          'join_full_channels',
          'record_calls',
          'use_join_sound',
          'view_bans',
          'undo_bans',
          'make_channels',
          'delete_channels',
          'arrange_channels',
          'change_channel_sound',
          'give_roles',
          'change_channel_permissions',
          'explain_access',
          'limit_shares',
          'switch_recording',
          'set_away_channel',
          'manage_invites',
          'poke',
          'give_badges',
          'edit_shelf',
          'invite_guests',
          'make_events',
          'open_incidents',
          'restart_game_servers',
          'pin_messages',
          'save_copies',
          'handle_reports',
          'manage_emoji',
          'use_camera',
          'lock_down',
          'edit_welcome',
        }),
      );
      expect(
        rows.where((row) => row.title == _channels).single.parts.single.name,
        'manage_channels',
      );
    });

    test('of an older server still set roles in one channel', () {
      expect({
        for (final part in permissionGroups(
          hasParts: false,
        ).forPlace(ChannelKind.text).each)
          part.name,
      }, containsAll(['manage_channels', 'manage_roles', 'manage_messages']));
    });
  });

  test('on an older server a permission still includes its parts', () {
    final held = withParts({'manage_channels', 'priority_speaker', 'newer'});
    expect(held, {
      'manage_channels',
      'make_channels',
      'delete_channels',
      'arrange_channels',
      'change_channel_sound',
      'priority_speaker',
      'newer',
      // Everyone could do these.
      'record_calls',
      'use_join_sound',
    });
  });

  group('a role', () {
    testDesktop('has its parts below a row, which sets all of them', (
      tester,
    ) async {
      serve();
      await openRole(tester, 'Builder');
      expect(isTicked(tester, _deleting), isFalse);
      expect(row('Remove reactions'), findsNothing);
      await tapOn(tester, find.text(_deleting));
      await tapOn(tester, box('Remove reactions'));
      expect(isTicked(tester, _deleting), isNull);
      expect(find.textContaining('1 of 5 allowed'), findsOneWidget);
      // From some of them to all, and then to none.
      await tapOn(tester, box(_deleting));
      expect(isTicked(tester, _deleting), isTrue);
      expect(isTicked(tester, 'Remove themes'), isTrue);
      await tapOn(tester, box(_deleting));
      expect(isTicked(tester, 'Remove themes'), isFalse);
      await tapOn(tester, box('Remove reactions'));
      await tapOn(tester, button('Save'));
      expect(
        it.api.log,
        contains('change role builder, may remove_reactions, was '),
      );
    });

    testDesktop('is given only the parts that the person has', (tester) async {
      serve(
        ownerId: 'mako',
        held: {'view_channel', 'manage_roles', 'manage_messages'},
      );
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
      await openRole(tester, 'Builder');
      expect(find.textContaining('You can give 1 of them'), findsNWidgets(2));
      await tapOn(tester, box(_deleting));
      expect(isTicked(tester, _deleting), isNull);
      await tapOn(tester, find.text(_deleting));
      expect(tester.widget<Checkbox>(box('Remove themes')).onChanged, isNull);
      expect(tester.widget<Checkbox>(box(_channels)).onChanged, isNull);
      await tapOn(tester, button('Save'));
      expect(
        it.api.log,
        contains('change role builder, may manage_messages, was '),
      );
    });

    testDesktop('can give badges only with the switch for later', (
      tester,
    ) async {
      serve(builder: {'give_badges'});
      await openRole(tester, 'Builder');
      expect(row('Make and give badges'), findsNothing);
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      await tester.pumpAndSettle();
      expect(isTicked(tester, 'Make and give badges'), isTrue);
    });

    testDesktop('has no box for the extras', (tester) async {
      serve(builder: {'record_calls'});
      await openRole(tester, 'Builder');
      expect(box('Extras in calls'), findsNothing);
      expect(find.textContaining('1 of 4 allowed'), findsOneWidget);
      await tapOn(tester, find.text('Extras in calls'));
      expect(isTicked(tester, 'Record calls'), isTrue);
    });

    testDesktop('says to a screen reader when only some are allowed', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      serve(builder: {'manage_messages'});
      await openRole(tester, 'Builder');
      expect(
        tester.getSemantics(box(_deleting)),
        isSemantics(value: 'partly', isCheckStateMixed: true),
      );
      semantics.dispose();
    });

    testDesktop('finds a part by its words and by other ones', (tester) async {
      serve();
      await openRole(tester, 'Builder');
      await search(tester, 'afk');
      expect(find.text('1 permission matches "afk"'), findsOneWidget);
      await tapOn(tester, box('Away channel'));
      await search(tester, 'nothing like it');
      expect(
        find.text('No permission matches "nothing like it"'),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(row(_channels), findsOneWidget);
      // What was ticked in between stays.
      await tapOn(tester, button('Save'));
      expect(
        it.api.log,
        contains('change role builder, may set_away_channel, was '),
      );
    });

    testDesktop('takes over another role once it is saved', (tester) async {
      serve(builder: {'manage_messages', 'send_messages'});
      await openRole(tester, 'Builder');
      await tapOn(tester, button('Copy from…'));
      expect(isEnabled(tester, 'Copy into Builder'), isFalse);
      await tapOn(tester, find.byType(DropdownButtonFormField<Role>));
      await tapOn(tester, find.text('Everyone').last);
      expect(find.text('This will change in Builder'), findsOneWidget);
      expect(
        find.text(
          'Also allows: See channels and read them, Join calls, Talk in calls',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(
        find.text('No longer allows: Delete messages', findRichText: true),
        findsOneWidget,
      );
      await tapOn(tester, button('Copy into Builder'));
      expect(it.api.log.where((entry) => entry.contains('role')), isEmpty);
      await tapOn(tester, button('Save'));
      expect(
        it.api.log,
        contains(
          'change role builder, may connect send_messages speak view_channel, '
          'was manage_messages send_messages',
        ),
      );
    });

    testDesktop('shows no parts on an older server', (tester) async {
      serve(hasParts: false, held: all);
      await openRole(tester, 'Builder');
      await tapOn(tester, box(_channels));
      expect(row('Make channels'), findsNothing);
      expect(row('Record calls'), findsNothing);
      await tapOn(tester, button('Save'));
      expect(
        it.api.log,
        contains('change role builder, may manage_channels, was '),
      );
    });
  });

  group('a channel', () {
    testDesktop('sets one part, or all of them', (tester) async {
      serve();
      await openPlace(tester, 'Staff (group)');
      await tapOn(tester, find.widgetWithText(PickRow, 'Builder'));
      await tapOn(tester, find.text(_shares));
      await tapOn(tester, choice('Send the sound of a share', 'Deny'));
      expect(find.textContaining('Different for its parts'), findsOneWidget);
      await tapOn(tester, choice(_shares, 'Allow'));
      expect(find.textContaining('Different for its parts'), findsNothing);
      await tapOn(tester, choice('Send the sound of a share', 'Deny'));
      await tapOn(tester, button('Save'));
      expect(
        it.api.log,
        contains(
          'try group staff {"role_id":"builder",'
          '"allow":["share_screen","start_streams"],"deny":["share_sound"]}',
        ),
      );
    });

    testDesktop('takes over another one after showing who it affects', (
      tester,
    ) async {
      it.permissions.effect = const Effect(
        check: 'c7',
        people: [
          AffectedPerson('vee', lost: {'view_channel'}),
        ],
      );
      serve();
      await openPlace(tester, 'netcode');
      await tapOn(tester, button('Copy from…'));
      expect(isEnabled(tester, 'Go on'), isFalse);
      await tapOn(tester, find.byType(DropdownButtonFormField<Place>).last);
      await tapOn(tester, find.text('Staff (group)').last);
      await tapOn(tester, find.text('Also copy the exceptions for people'));
      await tapOn(tester, button('Go on'));
      expect(find.text('Copy Staff to netcode?'), findsOneWidget);
      expect(find.text('1 person loses access'), findsOneWidget);
      expect(it.api.log.where((entry) => entry.startsWith('save')), isEmpty);
      await tapOn(tester, button('Save changes'));
      expect(
        it.api.log,
        containsAllInOrder([
          'try copy group staff with people to channel netcode',
          'save c7 copy group staff with people to channel netcode',
        ]),
      );
    });

    testDesktop('is not copied while it follows its group', (tester) async {
      serve();
      await openPlace(tester, 'Staff room');
      expect(button('Copy from…'), findsNothing);
    });

    testDesktop('is not copied on an older server', (tester) async {
      serve(hasParts: false, held: all);
      await openPlace(tester, 'netcode');
      expect(button('Copy from…'), findsNothing);
    });
  });

  group('someone with only one part', () {
    Future<void> open(WidgetTester tester, Set<String> held) async {
      serve(ownerId: 'mako', held: {'view_channel', 'connect', ...held});
      await it.open(tester);
    }

    Future<void> rightClick(WidgetTester tester, String name) async {
      await tester.tap(
        find.descendant(
          of: find.byType(ChannelList),
          matching: find.text(name),
        ),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
    }

    testDesktop('makes channels, and changes none', (tester) async {
      await open(tester, {'make_channels'});
      expect(find.byTooltip('Make a channel in Staff'), findsOneWidget);
      await rightClick(tester, 'roadmap');
      // The button for the app's own settings.
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
    });

    testDesktop('deletes channels, and makes none', (tester) async {
      await open(tester, {'delete_channels'});
      expect(find.byTooltip('Make a channel in Staff'), findsNothing);
      await rightClick(tester, 'roadmap');
      expect(find.textContaining('Delete'), findsOneWidget);
      expect(find.textContaining('Move'), findsNothing);
      expect(find.textContaining('Rename'), findsNothing);
    });

    testDesktop('arranges channels, and renames none', (tester) async {
      await open(tester, {'arrange_channels'});
      await rightClick(tester, 'roadmap');
      expect(find.textContaining('Move'), findsWidgets);
      expect(find.textContaining('Rename'), findsNothing);
      expect(find.textContaining('Delete'), findsNothing);
    });

    testDesktop('sees the server settings that they may change', (
      tester,
    ) async {
      serve(
        ownerId: 'mako',
        held: {'view_channel', 'switch_recording', 'view_bans'},
      );
      it.permissions.banned = [
        Ban(userId: 'zed', username: 'zed', createdAt: DateTime(2026)),
      ];
      await it.openSettings(tester, 'Server');
      expect(find.text('Ask people not to record calls'), findsOneWidget);
      expect(find.text('Limits for shared screens'), findsNothing);
      expect(field('Server name'), findsNothing);
      await tapOn(tester, settingsPage('People'));
      expect(find.textContaining('zed'), findsWidgets);
      expect(find.text('Undo'), findsNothing);
    });
  });
}
