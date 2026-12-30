import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/parts.dart';

import 'open_app.dart';

const _roadmap = Place.channel('roadmap');
const _staff = Place.group('staff');

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.permissions.stored = {
      _roadmap: const [
        PermissionOverride(
          Subject.person('tess'),
          allow: {'view_channel', 'from_a_newer_server'},
        ),
      ],
      _staff: const [
        PermissionOverride(Subject.role('all'), deny: {'view_channel'}),
      ],
    };
  });

  Finder row(String permission) =>
      find.widgetWithText(PermissionRow, permission);
  Finder choice(String permission, String setting) =>
      find.descendant(of: row(permission), matching: find.text(setting));

  Future<void> choosePlace(WidgetTester tester, String name) async {
    await tapOn(tester, find.byType(DropdownButtonFormField<Place>));
    await tapOn(tester, find.text(name).last);
  }

  Finder person(String name) => find.widgetWithText(PickRow, name);

  testDesktop('saves one person without losing what it does not know', (
    tester,
  ) async {
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'roadmap');
    expect(find.textContaining('has its own settings'), findsOneWidget);
    await tapOn(tester, person('Tess'));
    expect(isEnabled(tester, 'Save'), isFalse);
    await tapOn(tester, choice('Write messages', 'Deny'));
    expect(find.text('Not saved yet'), findsOneWidget);
    await tapOn(tester, button('Save'));
    // Nobody is affected, so it does not ask.
    expect(
      it.api.log,
      contains(
        'save c1 channel roadmap {"user_id":"tess",'
        '"allow":["view_channel","from_a_newer_server"],'
        '"deny":["send_messages"]}',
      ),
    );
    expect(find.text('Not saved yet'), findsNothing);
    expect(isEnabled(tester, 'Save'), isFalse);
  });

  testDesktop('shows who a group change affects before saving', (tester) async {
    it.permissions.effect = const Effect(
      check: 'c2',
      channels: ['room'],
      unchangedChannels: ['roadmap'],
      people: [
        AffectedPerson('vee', lost: {'view_channel', 'connect'}),
        AffectedPerson(
          'tess',
          gained: {'speak'},
          lost: {'from_a_newer_server'},
        ),
      ],
    );
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'Staff (group)');
    await tapOn(tester, person('Builder'));
    await tapOn(tester, choice('Talk in calls', 'Allow'));
    await tapOn(tester, button('Save'));
    expect(find.text('Save changes to Staff?'), findsOneWidget);
    expect(find.text('1 person loses access'), findsOneWidget);
    expect(find.text('Nobody gains access'), findsOneWidget);
    expect(
      find.text(
        'Can now: talk in calls. Can no longer: something that this version of '
        'the app cannot name',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Stays as it is: roadmap, with its own settings.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Anyone who may no longer join is taken out of a call in Staff room. '
        "Channels you can't see are not listed.",
      ),
      findsOneWidget,
    );
    expect(it.api.log.where((entry) => entry.startsWith('save')), isEmpty);
    await tapOn(tester, button('Go back'));
    expect(it.api.log.where((entry) => entry.startsWith('save')), isEmpty);
    expect(find.text('Not saved yet'), findsOneWidget);
  });

  testDesktop('shows the new result if something changed meanwhile', (
    tester,
  ) async {
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'Staff (group)');
    await tapOn(tester, choice('Talk in calls', 'Deny'));
    await tapOn(tester, button('Save'));
    expect(find.text('Nobody loses access'), findsOneWidget);
    it.permissions
      ..refusal = const ApiException(ApiProblem.conflict, 'Look again.')
      ..effect = const Effect(
        check: 'c3',
        people: [
          AffectedPerson('vee', lost: {'view_channel'}),
        ],
      );
    await tapOn(tester, button('Save changes'));
    expect(find.text('1 person loses access'), findsOneWidget);
    expect(find.textContaining('changed in the meantime'), findsOneWidget);
    await tapOn(tester, button('Save changes'));
    expect(it.api.log.last, isNot(startsWith('try')));
    expect(
      it.api.log.where((entry) => entry.startsWith('save c3 group staff')),
      hasLength(1),
    );
  });

  testDesktop('says who was in the way of a change', (tester) async {
    it.permissions.refusal = const ApiException(
      ApiProblem.forbidden,
      'That needs a higher role than yours.',
      userId: 'mako',
    );
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'roadmap');
    await tapOn(tester, button('Follow Staff again'));
    expect(
      find.text('That needs a higher role than yours. In the way: Mako.'),
      findsOneWidget,
    );
    expect(it.api.log, contains('try roadmap {"follows_group":true}'));
  });

  testDesktop('shows a channel that follows its group without controls', (
    tester,
  ) async {
    it.permissions.stored[const Place.channel('room')] =
        it.permissions.stored[_staff]!;
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'Staff room');
    expect(find.textContaining('follows Staff.'), findsOneWidget);
    expect(find.byType(SettingPicker), findsNothing);
    expect(
      find.descendant(
        of: row('See the channel and read it'),
        matching: find.text('Denied'),
      ),
      findsOneWidget,
    );
    expect(find.text('Add a person'), findsNothing);
    // Only what suits a voice channel.
    expect(row('Write messages'), findsNothing);
    await tapOn(tester, button('Give it its own settings'));
    expect(it.api.log, contains('try room {"follows_group":false}'));
  });

  testDesktop('makes and removes an exception for one person', (tester) async {
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'roadmap');
    await tapOn(tester, button('Add a person'));
    // Tess has one already, and Ann cannot make one for herself.
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(PickRow),
      ),
      findsNWidgets(2),
    );
    await tapOn(tester, person('Vee'));
    expect(find.text('Vee in roadmap'), findsOneWidget);
    expect(find.text('Remove this exception'), findsNothing);
    await tapOn(tester, person('Tess'));
    await tapOn(tester, button('Remove this exception'));
    expect(
      it.api.log,
      contains(
        'save c1 channel roadmap {"user_id":"tess","allow":[],"deny":[]}',
      ),
    );
  });

  testDesktop('says what comes out of a permission that is not set', (
    tester,
  ) async {
    it.permissions.whyAnswer = const Reasons([
      Reason(
        permission: 'send_messages',
        isAllowed: true,
        decidedBy: 'roles',
        roleIds: ['all'],
      ),
      Reason(
        permission: 'view_channel',
        isAllowed: false,
        decidedBy: 'timeout',
      ),
      Reason(
        permission: 'attach_files',
        isAllowed: false,
        decidedBy: 'lockdown',
      ),
    ]);
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'roadmap');
    await tapOn(tester, person('Tess'));
    expect(
      find.text('Not set, so Tess can: Allowed by the role Everyone'),
      findsOneWidget,
    );
    expect(
      find.text('Allowed here, but Tess cannot: Tess is timed out'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Only moderators can write during the lockdown'),
      findsOneWidget,
    );
  });

  testDesktop('explains what a lead may not change', (tester) async {
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'view_channel', 'manage_roles'}),
    ];
    it.api.memberList = [
      ...people.skip(1),
      const Member(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        roleIds: {'mod'},
      ),
    ];
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'roadmap');
    await tapOn(tester, person('Builder'));
    expect(find.byType(SettingPicker), findsNWidgets(2));
    expect(
      find.text('You cannot give this, because you do not have it'),
      findsWidgets,
    );
    await tapOn(tester, person('Moderator'));
    expect(find.byType(SettingPicker), findsNothing);
    expect(find.textContaining('roles below your highest'), findsOneWidget);
  });

  testDesktop('moves a channel to a group and follows it', (tester) async {
    await it.openSettings(tester, 'Channel permissions');
    await choosePlace(tester, 'netcode');
    await tapOn(tester, find.byTooltip('More for netcode'));
    await tapOn(tester, find.text('Move to a group'));
    await tapOn(tester, find.widgetWithText(RadioListTile<String?>, 'Staff'));
    await tapOn(tester, find.text('Follow the permissions of Staff'));
    await tapOn(tester, button('Move'));
    expect(
      it.api.log,
      contains('save c1 netcode {"group_id":"staff","follows_group":true}'),
    );
  });

  testDesktop('makes, renames and deletes groups', (tester) async {
    await it.openSettings(tester, 'Channel permissions');
    await tapOn(tester, find.text('Make a group'));
    await tapOn(tester, button('Make group'));
    expect(find.text('Type a name first.'), findsOneWidget);
    await tester.enterText(field('Group name'), 'Games');
    await tapOn(tester, button('Make group'));
    expect(it.api.log, contains('make group Games'));
    await choosePlace(tester, 'Staff (group)');
    await tapOn(tester, find.byTooltip('More for Staff'));
    await tapOn(tester, find.text('Delete'));
    await tapOn(tester, button('Delete group'));
    expect(it.api.log, contains('delete group staff'));
  });

  Future<void> choose(WidgetTester tester, Type of, String text) async {
    await tapOn(
      tester,
      of == SoundMode
          ? find.byType(DropdownButtonFormField<SoundMode>)
          : find.byType(DropdownButtonFormField<int>),
    );
    await tapOn(tester, find.text(text).last);
  }

  testDesktop('changes the sound of a voice channel', (tester) async {
    it.api.serverList = [
      serverWith(sound: const VoiceSound(mode: SoundMode.music, kbps: 80)),
    ];
    await it.openSettings(tester, 'Channel permissions');
    await tapOn(tester, find.byTooltip('More for netcode'));
    await tapOn(tester, find.text('Channel settings'));
    expect(find.byType(DropdownButtonFormField<SoundMode>), findsNothing);
    await tapOn(tester, button('Cancel'));
    await choosePlace(tester, 'Staff room');
    await tapOn(tester, find.byTooltip('More for Staff room'));
    await tapOn(tester, find.text('Channel settings'));
    expect(find.text('80 kbps'), findsOneWidget);
    expect(find.text('People in the call switch at once.'), findsOneWidget);
    await choose(tester, SoundMode, 'Opus for voice');
    expect(find.text('80 kbps'), findsOneWidget);
    await choose(tester, int, '256 kbps');
    expect(find.textContaining('slow connections'), findsOneWidget);
    await tapOn(tester, button('Save'));
    expect(
      it.api.log,
      contains('save null room {"sound":{"mode":"voice","kbps":256}}'),
    );
  });

  group('making a channel', () {
    Future<void> start(WidgetTester tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Make a channel'));
      await tester.enterText(field('Channel name'), 'plans');
    }

    testDesktop('is open to everyone unless asked otherwise', (tester) async {
      await start(tester);
      await tapOn(tester, button('Make channel'));
      final (groupId, overrides) = it.permissions.madeWith!;
      expect(groupId, isNull);
      expect(overrides, isEmpty);
    });

    /// The second one is for who can use the channel.
    Finder only(int which) =>
        find.text('Only roles and people you choose').at(which);
    Finder chip(String role, int which) =>
        find.widgetWithText(FilterChip, role).at(which);
    Future<void> openAdvanced(WidgetTester tester) =>
        tapOn(tester, find.text('Advanced settings'));
    Future<void> chooseText(WidgetTester tester) => tapOn(
      tester,
      find.widgetWithText(
        RadioListTile<({ChannelKind kind, bool isTemporary})>,
        'Text',
      ),
    );
    Map<String, List<Set<String>>> made() => {
      for (final entry in it.permissions.madeWith!.$2)
        entry.subject.id: [entry.allow, entry.deny],
    };

    testDesktop('is ready for a name at once', (tester) async {
      await start(tester);
      expect(
        tester.widget<EditableText>(find.byType(EditableText).last).focusNode,
        FocusManager.instance.primaryFocus,
      );
    });

    testDesktop('keeps the choices out of the way until asked', (tester) async {
      await start(tester);
      expect(
        find.textContaining('Everyone can see it and join it'),
        findsOneWidget,
      );
      expect(find.text('Who can see it'), findsNothing);
      await openAdvanced(tester);
      expect(find.text('Who can see it'), findsOneWidget);
      expect(find.text('Who can join it'), findsOneWidget);
      await chooseText(tester);
      expect(find.text('Who can send messages'), findsOneWidget);
    });

    testDesktop('chooses the codec and bitrate of a voice channel', (
      tester,
    ) async {
      await start(tester);
      expect(find.textContaining('Opus for voice, 96 kbps'), findsOneWidget);
      await openAdvanced(tester);
      await choose(tester, SoundMode, 'Opus for music');
      expect(find.textContaining('Noise removal is off'), findsOneWidget);
      await choose(tester, int, '64 kbps');
      expect(find.textContaining('Opus for music, 64 kbps'), findsOneWidget);
      await tapOn(tester, button('Make channel'));
      final made = it.api.serverList.single.channels.last;
      expect(made.sound, const VoiceSound(mode: SoundMode.music, kbps: 64));
    });

    testDesktop('a text channel has no sound', (tester) async {
      await start(tester);
      await chooseText(tester);
      expect(find.textContaining('kbps'), findsNothing);
      await openAdvanced(tester);
      expect(find.byType(DropdownButtonFormField<SoundMode>), findsNothing);
    });

    testDesktop('hides it from the start', (tester) async {
      await start(tester);
      await openAdvanced(tester);
      await tapOn(tester, only(0));
      expect(
        find.textContaining(
          'Only the owner and administrators can see it. Opus',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Nobody chosen yet'), findsOneWidget);
      await tapOn(tester, chip('Builder', 0));
      expect(find.textContaining('Only Builder can see it'), findsOneWidget);
      expect(find.textContaining('Nobody chosen yet'), findsNothing);
      await tapOn(tester, button('Make channel'));
      expect(made(), {
        'all': [
          <String>{},
          {'view_channel'},
        ],
        'builder': [
          {'view_channel'},
          <String>{},
        ],
      });
      expect(it.permissions.addedToGroup, isFalse);
    });

    testDesktop('lets only some send messages, and everyone read', (
      tester,
    ) async {
      await start(tester);
      await openAdvanced(tester);
      await chooseText(tester);
      await tapOn(tester, only(1));
      await tapOn(tester, chip('Builder', 0));
      expect(find.text('Only Builder can send messages'), findsOneWidget);
      await tapOn(tester, button('Make channel'));
      expect(made(), {
        'all': [
          <String>{},
          {'send_messages'},
        ],
        'builder': [
          {'send_messages'},
          <String>{},
        ],
      });
      expect(it.permissions.addedToGroup, isFalse);
    });

    testDesktop('lets whoever may use a hidden channel see it', (tester) async {
      await start(tester);
      await openAdvanced(tester);
      await tapOn(tester, only(0));
      await tapOn(tester, only(1));
      await tapOn(tester, chip('Moderator', 0));
      // Also lets them see it.
      await tapOn(tester, chip('Builder', 1));
      expect(tester.widget<FilterChip>(chip('Builder', 0)).selected, isTrue);
      // Takes away both.
      await tapOn(tester, chip('Builder', 0));
      expect(tester.widget<FilterChip>(chip('Builder', 1)).selected, isFalse);
      await tapOn(tester, chip('Builder', 1));
      await tapOn(tester, button('Make channel'));
      expect(made(), {
        'all': [
          <String>{},
          {'view_channel', 'connect'},
        ],
        'mod': [
          {'view_channel'},
          <String>{},
        ],
        'builder': [
          {'view_channel', 'connect'},
          <String>{},
        ],
      });
    });

    testDesktop('keeps what its group says about everything else', (
      tester,
    ) async {
      it.permissions.stored[const Place.group('staff')] = const [
        PermissionOverride(Subject.role('all'), deny: {'view_channel'}),
        PermissionOverride(
          Subject.role('mod'),
          allow: {'view_channel', 'send_messages'},
        ),
        PermissionOverride(Subject.role('builder'), allow: {'view_channel'}),
      ];
      await start(tester);
      await chooseText(tester);
      await tapOn(tester, find.text('No group'));
      await tapOn(tester, find.text('Staff').last);
      expect(find.text('Same as the group Staff'), findsOneWidget);
      await openAdvanced(tester);
      await tapOn(tester, only(1));
      await tapOn(tester, chip('Builder', 0));
      await tapOn(tester, button('Make channel'));
      expect(made(), {
        'all': [
          <String>{},
          {'view_channel', 'send_messages'},
        ],
        'mod': [
          {'view_channel'},
          <String>{},
        ],
        'builder': [
          {'view_channel', 'send_messages'},
          <String>{},
        ],
      });
      expect(it.permissions.addedToGroup, isTrue);
    });

    testDesktop('keeps what its group forbids when only some can see it', (
      tester,
    ) async {
      it.permissions.stored[const Place.group('staff')] = const [
        PermissionOverride(Subject.role('all'), deny: {'send_messages'}),
        PermissionOverride(
          Subject.role('mod'),
          allow: {'view_channel', 'send_messages'},
        ),
      ];
      await start(tester);
      await chooseText(tester);
      await tapOn(tester, find.text('No group'));
      await tapOn(tester, find.text('Staff').last);
      await openAdvanced(tester);
      await tapOn(tester, only(0));
      await tapOn(tester, chip('Builder', 0));
      await tapOn(tester, button('Make channel'));
      expect(made(), {
        'all': [
          <String>{},
          {'send_messages', 'view_channel'},
        ],
        'mod': [
          {'send_messages'},
          <String>{},
        ],
        'builder': [
          {'view_channel'},
          <String>{},
        ],
      });
      expect(it.permissions.addedToGroup, isTrue);
    });

    testDesktop('warns someone who would shut themselves out', (tester) async {
      const held = {
        'view_channel',
        'manage_channels',
        'manage_roles',
        'connect',
      };
      it.api.serverList = [serverWith(ownerId: 'mako', held: held)];
      it.api.memberList = [
        for (final member in people)
          if (member.id != 'ann') member,
        const Member(
          id: 'ann',
          username: 'ann',
          displayName: 'Ann',
          roleIds: {'lead', 'builder'},
        ),
      ];
      await start(tester);
      await openAdvanced(tester);
      await tapOn(tester, only(1));
      expect(
        find.textContaining('not be able to join it yourself'),
        findsOneWidget,
      );
      await tapOn(tester, only(0));
      expect(find.textContaining('will not see this channel'), findsOneWidget);
      // Lead is their highest role, so they can't choose it.
      expect(find.widgetWithText(FilterChip, 'Lead'), findsNothing);
      await tapOn(tester, chip('Builder', 1));
      expect(find.textContaining('yourself'), findsNothing);
      // They lack this one, so they can't give or take it.
      await chooseText(tester);
      expect(find.text('Everyone. You may not change this here.'), findsOne);
      await tapOn(tester, button('Make channel'));
      expect(
        made().values.expand((one) => {...one.first, ...one.last}).toSet(),
        {'view_channel'},
      );
    });

    testDesktop('says when the group does not allow a private one', (
      tester,
    ) async {
      final server = serverWith(ownerId: 'mako');
      it.api.serverList = [
        ServerDetails(
          id: server.id,
          name: server.name,
          seq: server.seq,
          ownerId: server.ownerId,
          permissions: server.permissions,
          roles: server.roles,
          channels: server.channels,
          groups: const [
            Group(
              id: 'staff',
              name: 'Staff',
              permissions: {'view_channel', 'manage_channels'},
            ),
          ],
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
      await start(tester);
      await openAdvanced(tester);
      await tapOn(tester, only(0));
      await tapOn(tester, find.text('No group'));
      await tapOn(tester, find.text('Staff').last);
      expect(
        find.text('The same as in Staff. You may not change this here.'),
        findsNWidgets(2),
      );
      await tapOn(tester, button('Make channel'));
      final (groupId, overrides) = it.permissions.madeWith!;
      expect(groupId, 'staff');
      expect(overrides, isEmpty);
    });
  });
}
