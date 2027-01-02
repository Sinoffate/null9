import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/ranks.dart';
import 'package:null9/screens/arrange_channels.dart';
import 'package:null9/screens/channel_drag.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';

Group _group(
  String name, {
  String? parent,
  bool follows = false,
  Set<String> held = all,
}) => Group(
  id: name.toLowerCase(),
  name: name,
  parentId: parent,
  followsParent: follows,
  permissions: held,
);

/// Discord holds Games and Music, TeamSpeak holds Raids, and Staff holds no group.
final _groups = [
  _group('Discord'),
  _group('Games', parent: 'discord', follows: true),
  _group('Music', parent: 'discord'),
  _group('TeamSpeak'),
  _group('Raids', parent: 'teamspeak', follows: true),
  _group('Staff'),
];

ServerDetails _server({List<Group>? groups, bool isNew = true}) {
  Channel channel(String name, {String? group, bool isVoice = false}) =>
      Channel(
        id: name,
        name: name,
        kind: isVoice ? ChannelKind.voice : ChannelKind.text,
        groupId: group,
        followsGroup: group != null,
        permissions: all,
      );
  return ServerDetails(
    id: 's1',
    name: 'nullHybrid',
    seq: 100,
    ownerId: 'ann',
    permissions: all,
    roles: roles,
    hasInnerGroups: isNew,
    knowsPlaceRoles: isNew,
    groups: groups ?? _groups,
    channels: [
      channel('hello'),
      channel('news', group: 'discord'),
      channel('party', group: 'games', isVoice: true),
      channel('minecraft', group: 'games'),
      channel('tracks', group: 'music'),
      channel('lobby', group: 'teamspeak', isVoice: true),
      channel('boss', group: 'raids', isVoice: true),
      channel('desk', group: 'staff'),
    ],
  );
}

Finder _inList(Finder what) =>
    find.descendant(of: find.byType(ChannelList), matching: what);
Finder _row(String name) => _inList(find.text(name));

void main() {
  group('a dropped group', () {
    final server = _server().inParts;
    String? spot(
      String dragged,
      Object item, {
      bool isLower = false,
      bool isMiddle = false,
      ServerDetails? on,
    }) {
      final spot = dropSpot(
        on ?? server,
        Place.group(dragged),
        item,
        isLower: isLower,
        isMiddle: isMiddle,
      );
      if (spot == null) return null;
      if (spot.item is ListEnd) {
        return '${spot.groupId} after ${spot.after}, at the end';
      }
      final line = (spot.item as Movable).id;
      return '${spot.groupId} after ${spot.after}, '
          '${spot.isBelow ? 'below' : 'above'} $line';
    }

    test('goes into the group whose heading is above it', () {
      expect(
        spot('staff', const Place.group('discord'), isLower: true),
        'discord after null, above games',
      );
      expect(
        spot('games', const Place.group('staff'), isLower: true),
        'staff after null, below desk',
      );
    });

    test('goes between the groups in a group', () {
      const games = Place.group('games'), music = Place.group('music');
      expect(spot('music', games), 'discord after null, above games');
      expect(
        spot('games', music, isLower: true),
        anyOf(isNull, 'discord after music, below tracks'),
      );
      expect(
        spot('games', const Place.channel('tracks'), isLower: true),
        'discord after music, below tracks',
      );
      expect(
        spot('raids', const Place.channel('minecraft'), isLower: true),
        'discord after games, below minecraft',
      );
      expect(spot('music', const Place.channel('minecraft')), isNull);
    });

    test('goes out again', () {
      expect(
        spot('games', const Place.group('teamspeak')),
        'null after discord, below tracks',
      );
      expect(
        spot('raids', const Place.group('discord')),
        'null after null, above discord',
      );
      expect(spot('raids', ChannelKind.text), 'null after null, above discord');
    });

    test('goes past the last one, whatever that holds', () {
      // Staff is the last one, and empty.
      final empty = server.withChannels([
        for (final channel in server.channels)
          if (channel.groupId != 'staff') channel,
      ]);
      const staff = Place.group('staff');
      expect(
        spot('teamspeak', staff, isLower: true, on: empty),
        'null after staff, below staff',
      );
      // Only its middle leads into it.
      expect(
        spot('games', staff, isLower: true, isMiddle: true, on: empty),
        'staff after null, below staff',
      );
      expect(
        spot('games', staff, on: empty),
        'null after teamspeak, below boss',
      );

      // TeamSpeak is the last one, and holds Raids.
      final holding = _server(groups: [_groups.last, ..._groups.take(5)])
          .inParts;
      for (final dragged in ['staff', 'discord', 'raids', 'games']) {
        expect(
          spot(dragged, const ListEnd(), on: holding),
          'null after teamspeak, at the end',
        );
      }
      expect(spot('teamspeak', const ListEnd(), on: holding), isNull);
      expect(
        dropSpot(
          holding,
          const Place.channel('hello'),
          const ListEnd(),
          isLower: false,
        ),
        isNull,
      );
    });

    test('stays outside if it holds groups itself', () {
      expect(
        spot('discord', const Place.channel('boss'), isLower: true),
        'null after teamspeak, below boss',
      );
      for (final item in ['teamspeak', 'raids', 'staff', 'games']) {
        for (final isLower in [false, true]) {
          final place = dropSpot(
            server,
            const Place.group('discord'),
            Place.group(item),
            isLower: isLower,
          );
          expect(place?.groupId, isNull, reason: item);
        }
      }
    });
  });

  test('a step stays among the groups in the same group', () {
    final server = _server().inParts;
    expect(stepAfter(server, const Place.group('games'), isUp: true), isNull);
    expect(stepAfter(server, const Place.group('games'), isUp: false), (
      id: 'music',
      kind: null,
    ));
    expect(stepAfter(server, const Place.group('music'), isUp: false), isNull);
    expect(stepAfter(server, const Place.group('teamspeak'), isUp: false), (
      id: 'staff',
      kind: null,
    ));
  });

  test('a copy of the server keeps the groups as they are', () {
    final server = _server().inParts.withChannels(const []);
    expect(server.hasInnerGroups, isTrue);
    expect(server.groupsIn('discord').map((it) => it.id), ['games', 'music']);
    expect(server.groupsIn('discord').first.followsParent, isTrue);
  });

  late OpenApp it;
  setUp(() => it = OpenApp()..api.serverList = [_server()]);

  Iterable<String> sent() => it.api.log.where(
    (line) => RegExp('^(save|make|try|delete)').hasMatch(line),
  );
  void expectRows({
    List<String> shown = const [],
    List<String> gone = const [],
  }) {
    for (final name in shown) {
      expect(_row(name), findsOneWidget, reason: name);
    }
    for (final name in gone) {
      expect(_row(name), findsNothing, reason: name);
    }
  }

  Future<void> openMenu(WidgetTester tester, String name) async {
    await tester.ensureVisible(_row(name));
    await tester.tap(_row(name), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  /// Drags with a mouse, which stays down.
  Future<TestGesture> drag(WidgetTester tester, String from, Offset to) async {
    final start = tester.getCenter(_row(from));
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 1; i <= 5; i++) {
      await mouse.moveTo(Offset.lerp(start, to, i / 5)!);
      await tester.pump();
    }
    return mouse;
  }

  for (final (size, platform) in [
    (desktop, TargetPlatform.linux),
    (phone, TargetPlatform.android),
  ]) {
    testWidgets('groups stand in their group, and close with it', (
      tester,
    ) async {
      await it.open(tester, size: size);
      double left(String name) => tester.getTopLeft(_row(name)).dx;
      expect(left('Games'), greaterThan(left('Discord')));
      expect(left('minecraft'), greaterThan(left('news')));
      expect(left('Music'), left('Games'));
      expect(left('TeamSpeak'), left('Discord'));

      await tapOn(tester, _row('Games'));
      expectRows(
        shown: ['news', 'Games', 'Music', 'tracks'],
        gone: ['party', 'minecraft'],
      );
      await tapOn(tester, _row('Discord'));
      expectRows(
        shown: ['Discord', 'TeamSpeak', 'Raids'],
        gone: ['news', 'Games', 'Music', 'tracks'],
      );
      // The inner one is still closed.
      await tapOn(tester, _row('Discord'));
      expectRows(shown: ['news', 'Games', 'tracks'], gone: ['minecraft']);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testDesktop('a closed group counts what is new in the groups in it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await it.open(tester);
    final news = it.api.post('minecraft', 'Look, <@ann>', by: 'vee');
    it.live.event('message_created', 1001, message: news);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess'],
      'calls': {
        'party': {'tess': <String, Object>{}},
      },
    });
    await tester.pumpAndSettle();
    await tapOn(tester, _row('Discord'));
    expect(
      find.bySemanticsLabel('Discord, 1 in calls, 1 mentions, 1 unread'),
      findsOneWidget,
    );
    handle.dispose();
  });

  testDesktop('the open channel stays when the outer group closes', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, _row('minecraft'));
    await tapOn(tester, _row('Discord'));
    expectRows(shown: ['minecraft'], gone: ['news', 'party', 'tracks']);
  });

  testDesktop('a group that only holds groups can close', (tester) async {
    final server = _server();
    it.api.serverList = [
      server.withChannels([
        for (final channel in server.channels)
          if (channel.groupId != 'discord') channel,
      ]),
    ];
    await it.open(tester);
    await tapOn(tester, _row('Discord'));
    expectRows(shown: ['Discord'], gone: ['Games', 'minecraft']);
  });

  testDesktop('a group is made in another one from its menu', (tester) async {
    await it.open(tester);
    await tapOn(tester, _row('Staff'));
    it.api.log.clear();
    await openMenu(tester, 'Staff');
    await tapOn(tester, find.text('Make a group in Staff'));
    await tester.enterText(field('Group name'), 'Night shift');
    await tapOn(tester, button('Make group'));
    expect(sent(), ['make group Night shift in staff']);
    // It would not be seen in a closed group.
    expectRows(shown: ['desk']);
  });

  testDesktop('groups go one level deep', (tester) async {
    await it.open(tester);
    await openMenu(tester, 'Games');
    expect(find.text('Make a group in Games'), findsNothing);
    expect(find.text('Make a group'), findsNothing);
    expect(find.text('Move to a group'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await openMenu(tester, 'Discord');
    expect(find.text('Make a group in Discord'), findsOneWidget);
    expect(find.text('Move to a group'), findsNothing);
  });

  testDesktop('an older server gets no groups in groups', (tester) async {
    it.api.serverList = [
      _server(
        isNew: false,
        groups: [
          for (final name in [
            'Discord',
            'Games',
            'Music',
            'TeamSpeak',
            'Raids',
            'Staff',
          ])
            _group(name),
        ],
      ),
    ];
    await it.open(tester);
    await openMenu(tester, 'Staff');
    expect(find.text('Make a text channel in Staff'), findsOneWidget);
    expect(find.text('Make a group in Staff'), findsNothing);
    expect(find.text('Move to a group'), findsNothing);
  });

  testDesktop('a group moves with the menu, and back', (tester) async {
    await it.open(tester);
    it.api.log.clear();
    await openMenu(tester, 'Staff');
    await tapOn(tester, find.text('Move to a group'));
    final dialog = find.byType(AlertDialog);
    Finder choice(String name) =>
        find.descendant(of: dialog, matching: find.text(name));
    expect(choice('No group'), findsOneWidget);
    expect(choice('TeamSpeak'), findsOneWidget);
    expect(choice('Discord / Games'), findsNothing);
    await tapOn(tester, choice('Discord'));
    expect(
      choice('The group keeps the permissions it has now.'),
      findsOneWidget,
    );
    it.api.serverList = [
      _server(
        groups: [
          ..._groups.take(3),
          _group('Staff', parent: 'discord'),
          ..._groups.skip(3).take(2),
        ],
      ),
    ];
    await tapOn(tester, button('Move'));
    // Nobody is affected, so it does not ask.
    expect(sent(), [
      'try group staff {"parent_id":"discord"}',
      'save group c1 staff {"parent_id":"discord"}',
    ]);
    expect(find.text('Moved Staff to Discord, place 3 of 3'), findsOneWidget);
    await tapOn(tester, find.text('Undo'));
    expect(
      sent().last,
      'save group null staff {"parent_id":null,"after":"teamspeak"}',
    );
  });

  testDesktop('a group that is dragged into another one asks first', (
    tester,
  ) async {
    it.permissions
      ..stored = {
        const Place.group('discord'): const [
          PermissionOverride(Subject.role('all'), deny: {'view_channel'}),
        ],
      }
      ..effect = const Effect(
        check: 'c7',
        channels: ['desk'],
        people: [
          AffectedPerson('tess', lost: {'view_channel'}),
        ],
      );
    await it.open(tester);
    it.api.log.clear();
    final to = tester.getCenter(_row('Discord')) + const Offset(0, 8);
    final mouse = await drag(tester, 'Staff', to);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(sent(), [
      'try group staff '
          '{"parent_id":"discord","after":null,"follows_parent":true}',
    ]);
    expect(find.textContaining('Tess loses access.'), findsOneWidget);
    // Keeping its own permissions is chosen at first.
    await tapOn(tester, button('Move'));
    expect(
      sent().last,
      'save group null staff {"parent_id":"discord","after":null}',
    );
  });

  testDesktop('a group dragged below all others becomes the last one', (
    tester,
  ) async {
    it.api.serverList = [
      _server(groups: [_groups.last, ..._groups.take(5)]),
    ];
    await it.open(tester);
    it.api.log.clear();
    final to = tester.getBottomLeft(_row('boss')) + const Offset(20, 24);
    final mouse = await drag(tester, 'Staff', to);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(sent(), ['save group null staff {"after":"teamspeak"}']);
  });

  testDesktop('the line starts where the dragged group would', (tester) async {
    await it.open(tester);
    final line = find.byKey(const ValueKey('drop line'));
    double indent() =>
        tester.getTopLeft(line).dx -
        tester.getTopLeft(find.byType(ArrangeItem).first).dx;
    final rows = tester.getCenter(_row('tracks'));
    // Last in Discord.
    var mouse = await drag(tester, 'Games', rows + const Offset(0, 8));
    expect(indent(), ArrangeItem.innerIndent);
    await mouse.cancel();
    await tester.pumpAndSettle();
    // After Discord, below the same row.
    mouse = await drag(
      tester,
      'Games',
      tester.getTopLeft(_row('TeamSpeak')) - const Offset(-20, 2),
    );
    expect(indent(), 0);
    await mouse.cancel();
    await tester.pumpAndSettle();
  });

  testDesktop('the groups in a dragged group fade with it', (tester) async {
    await it.open(tester);
    double opacity(String row) => tester
        .widget<Opacity>(
          find.ancestor(of: _row(row), matching: find.byType(Opacity)).first,
        )
        .opacity;
    final to = tester.getCenter(_row('desk'));
    final mouse = await drag(tester, 'Discord', to);
    expect([opacity('news'), opacity('minecraft')], everyElement(0.4));
    expect(opacity('lobby'), 1);
    await mouse.cancel();
    await tester.pumpAndSettle();
  });

  testDesktop('Undo is there only for who may put the group back', (
    tester,
  ) async {
    const held = {'view_channel', 'manage_channels', 'arrange_channels'};
    ServerDetails server(String? parent) => _server(
      groups: [
        _group('Discord', held: {'view_channel'}),
        _group('Music', parent: parent, held: held),
      ],
    );
    it.api.serverList = [server('discord')];
    await it.open(tester);
    it.api.serverList = [server(null)];
    final to = tester.getTopLeft(_row('Discord')) + const Offset(20, 0);
    final mouse = await drag(tester, 'Music', to);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(sent().last, contains('"parent_id":null'));
    expect(find.text('Took Music out of its group'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
  });

  testDesktop('screen readers hear which group an inner one is in', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await it.open(tester);
    expect(find.bySemanticsLabel('Discord / Games'), findsOneWidget);
    expect(find.bySemanticsLabel('Discord'), findsOneWidget);
    handle.dispose();
  });

  testDesktop('deleting says where the channels and groups go', (tester) async {
    await it.open(tester);
    await openMenu(tester, 'Games');
    await tapOn(tester, find.text('Delete'));
    expect(
      find.text(
        'Its channels go to Discord, with the permissions they have now.',
      ),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await openMenu(tester, 'Discord');
    await tapOn(tester, find.text('Delete'));
    expect(
      find.text(
        'Its channels and groups stay, with the permissions they have now.',
      ),
      findsOneWidget,
    );
  });

  testDesktop('the settings say which group an inner one follows', (
    tester,
  ) async {
    await it.openSettings(tester, 'Channel permissions');
    Future<void> choose(String place) async {
      await tapOn(tester, find.byType(DropdownButtonFormField<Place>));
      await tapOn(tester, find.text(place).last);
    }

    await choose('Games (group)');
    expect(find.textContaining('This group follows Discord.'), findsOneWidget);
    expect(
      find.textContaining('To change them for this group alone'),
      findsWidgets,
    );
    await tapOn(tester, button('Give it its own settings'));
    expect(sent(), [
      'try group games {"follows_parent":false}',
      'save group c1 games {"follows_parent":false}',
    ]);
    await choose('Discord (group)');
    expect(find.textContaining('Followed by the group Games'), findsOneWidget);
    expect(
      find.textContaining('With their own settings: the group Music'),
      findsOneWidget,
    );
    await choose('Music (group)');
    expect(
      find.textContaining('This group has its own settings.'),
      findsOneWidget,
    );
  });

  testDesktop('a role held in a group counts in what follows it', (
    tester,
  ) async {
    const outer = Place.group('discord');
    const inner = Place.group('games');
    const party = Place.channel('party');
    it.permissions.held = const [
      PlaceRole(outer, userId: 'vee', roleId: 'mod'),
      PlaceRole(inner, userId: 'tess', roleId: 'lead'),
    ];
    await it.open(tester);
    final session = it.session;
    List<String> roleIds(Place place, String userId) => [
      for (final role in session.rolesOnlyIn(place, userId)) role.id,
    ];
    // Party follows Games, which follows Discord.
    for (final place in [outer, inner, party]) {
      expect(roleIds(place, 'vee'), ['mod'], reason: place.id);
    }
    expect(roleIds(outer, 'tess'), isEmpty);
    expect(roleIds(party, 'tess'), ['lead']);
    // Music and its channel have their own permissions.
    expect(roleIds(const Place.group('music'), 'vee'), isEmpty);
    expect(roleIds(const Place.channel('tracks'), 'vee'), isEmpty);

    Place? where(String userId, String roleId) => session.whereHeld(
      Reason(
        permission: 'speak',
        isAllowed: true,
        decidedBy: 'role_held_here',
        roleIds: [roleId],
      ),
      userId,
      'party',
    );
    expect(where('vee', 'mod'), outer);
    expect(where('tess', 'lead'), inner);
  });
}
