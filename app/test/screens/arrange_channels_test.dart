import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/screens/arrange_channels.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';

Channel _channel(
  String id, {
  String? group,
  bool isVoice = false,
  bool follows = false,
  Set<String> held = all,
  Temporary? temporary,
}) => Channel(
  temporary: temporary,
  id: id,
  name: id,
  kind: isVoice ? ChannelKind.voice : ChannelKind.text,
  groupId: group,
  followsGroup: follows,
  permissions: held,
);

ServerDetails _server({List<Channel>? channels, List<String>? groups}) =>
    ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      ownerId: 'ann',
      permissions: all,
      roles: roles,
      groups: [
        for (final id in groups ?? ['Staff', 'Ops', 'Arc'])
          Group(id: id, name: id, permissions: all),
      ],
      channels:
          channels ??
          [
            _channel('one'),
            _channel('two'),
            _channel('three'),
            _channel('lounge', isVoice: true),
            _channel('desk', group: 'Staff', isVoice: true, follows: true),
            _channel('notes', group: 'Staff', follows: true),
            _channel('plans', group: 'Staff'),
          ],
    ).inParts;

Finder _row(String name) =>
    find.descendant(of: find.byType(ChannelList), matching: find.text(name));

void main() {
  group('a drop', () {
    final server = _server();
    String? spot(
      String dragged,
      Object item, {
      bool isLower = false,
      ServerDetails? on,
    }) {
      final at = on ?? server;
      final spot = dropSpot(
        at,
        at.groups.any((group) => group.id == dragged)
            ? Place.group(dragged)
            : Place.channel(dragged),
        item,
        isLower: isLower,
      );
      if (spot == null) return null;
      final line = switch (spot.item) {
        Place(:final id) => id,
        final other => (other as ChannelKind).name,
      };
      return '${spot.groupId} after ${spot.after}, '
          '${spot.isBelow ? 'below' : 'above'} $line';
    }

    test('goes above or below the channel under it', () {
      const one = Place.channel('one'), two = Place.channel('two');
      expect(spot('three', one), 'null after null, above one');
      expect(spot('three', one, isLower: true), 'null after one, below one');
      expect(spot('one', two, isLower: true), 'null after two, below two');
    });

    test('changes nothing where the channel already is', () {
      const two = Place.channel('two');
      expect(spot('two', two), null);
      expect(spot('one', two), null);
      expect(spot('three', two, isLower: true), null);
      expect(spot('one', ChannelKind.text), null);
    });

    test('keeps voice channels before text channels', () {
      const notes = Place.channel('notes'), desk = Place.channel('desk');
      expect(spot('lounge', notes), 'Staff after desk, below desk');
      expect(spot('one', desk), 'Staff after null, above notes');
      const ops = Place.group('Ops');
      expect(spot('one', ops), 'Ops after null, below Ops');
      expect(spot('desk', ChannelKind.text), 'null after null, above lounge');
      final empty = _server(
        channels: [
          _channel('one'),
          _channel('desk', group: 'Staff', isVoice: true),
        ],
      );
      expect(spot('one', desk, on: empty), 'Staff after null, below desk');
      expect(
        spot('desk', ChannelKind.voice, on: empty),
        'null after null, below voice',
      );
    });

    test('keeps temporary channels last, and out of the order', () {
      const match = Place.channel('match'), staff = Place.group('Staff');
      final server = _server(
        channels: [
          _channel('lounge', isVoice: true),
          _channel('desk', group: 'Staff', isVoice: true),
          _channel(
            'match',
            group: 'Staff',
            isVoice: true,
            temporary: const Temporary(),
          ),
        ],
      );
      for (final isLower in [false, true]) {
        expect(
          spot('lounge', match, isLower: isLower, on: server),
          'Staff after desk, below desk',
        );
        expect(spot('desk', match, isLower: isLower, on: server), null);
        expect(stepAfter(server, match, isUp: isLower), null);
      }
      expect(stepAfter(server, const Place.channel('desk'), isUp: false), null);
      // Other things still go below it.
      expect(
        spot('Arc', match, isLower: true, on: server),
        'null after Staff, below match',
      );
      expect(spot('Arc', staff, on: server), 'null after null, above Staff');
    });

    test('needs the right to manage the group', () {
      final server = _server();
      final locked = ServerDetails(
        id: 's1',
        name: 'n',
        seq: 1,
        ownerId: 'x',
        permissions: const {},
        roles: roles,
        groups: const [Group(id: 'Staff', name: 'Staff', permissions: {})],
        channels: server.channels,
      );
      expect(spot('one', const Place.channel('notes'), on: locked), null);
      // Where it already is, the order can still change.
      expect(
        spot('plans', const Place.channel('notes'), on: locked),
        'Staff after null, above notes',
      );
    });

    test('moves a group past whole groups', () {
      expect(
        spot('Arc', const Place.group('Staff')),
        startsWith('null after n'),
      );
      expect(
        spot('Arc', const Place.channel('plans')),
        'null after Staff, below plans',
      );
      expect(spot('Ops', const Place.channel('plans')), null);
      expect(spot('Staff', const Place.channel('plans')), null);
      expect(
        spot('Staff', const Place.group('Ops'), isLower: true),
        'null after Ops, below Ops',
      );
      expect(spot('Ops', ChannelKind.voice), 'null after null, above Staff');
    });
  });

  late OpenApp app;
  setUp(() => app = OpenApp()..api.serverList = [_server()]);

  Iterable<String> sent() => app.api.log.where(
    (line) => RegExp('^(save|put|rename|delete|make|try)').hasMatch(line),
  );

  /// Drags with a mouse, and lets go unless [isHeld].
  Future<TestGesture> drag(
    WidgetTester tester,
    String from,
    Offset to, {
    bool isHeld = false,
  }) async {
    final start = tester.getCenter(_row(from));
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 1; i <= 5; i++) {
      await mouse.moveTo(Offset.lerp(start, to, i / 5)!);
      await tester.pump();
    }
    if (!isHeld) {
      await mouse.up();
      await tester.pumpAndSettle();
    }
    return mouse;
  }

  Offset above(WidgetTester tester, String name) =>
      tester.getCenter(_row(name)) - const Offset(0, 8);

  testDesktop('a channel can be dragged, and put back', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    app.api.serverList = [
      _server(channels: [_channel('three'), _channel('one'), _channel('two')]),
    ];
    await drag(tester, 'three', above(tester, 'one'));
    expect(sent(), ['save null three {"after":null}']);
    expect(find.text('Moved three to place 1 of 3'), findsOne);
    // It was not opened.
    expect(app.session.channel?.id, isNot('three'));

    await tapOn(tester, find.text('Undo'));
    expect(sent().last, 'save null three {"after":"two"}');
    expect(find.text('Moved it back'), findsOne);
  });

  testDesktop('a slip during a click only clicks', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    final start = tester.getCenter(_row('three'));
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveTo(start - const Offset(0, 5));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
    expect(app.session.channel?.id, 'three');
    expect(sent(), isEmpty);
  });

  testDesktop('Escape ends a drag', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    final to = above(tester, 'one');
    final mouse = await drag(tester, 'three', to, isHeld: true);
    expect(find.text('three'), findsNWidgets(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('three'), findsOne);
    await mouse.moveTo(to + const Offset(0, 40));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(sent(), isEmpty);
  });

  testDesktop('a move that changes who gets in asks first', (tester) async {
    app.permissions
      ..stored = {
        const Place.group('Staff'): const [
          PermissionOverride(Subject.role('all'), deny: {'view_channel'}),
        ],
      }
      ..effect = const Effect(
        check: 'c7',
        channels: ['one'],
        people: [
          AffectedPerson('tess', lost: {'view_channel'}),
          AffectedPerson('vee', lost: {'view_channel'}),
        ],
      );
    await app.open(tester);
    app.api.log.clear();
    await drag(tester, 'one', above(tester, 'notes'));
    expect(sent(), [
      'try one {"group_id":"Staff","after":null,"follows_group":true}',
    ]);
    expect(find.textContaining('Tess and Vee lose access.'), findsOne);

    // Keeping its own permissions is chosen at first.
    app.api.serverList = [
      _server(
        channels: [
          _channel('one', group: 'Staff'),
          _channel('two'),
        ],
      ),
    ];
    await tapOn(tester, button('Move'));
    expect(sent().last, 'save null one {"group_id":"Staff","after":null}');
    expect(find.text('Moved one to Staff, place 1 of 1'), findsOne);
    await tapOn(tester, find.text('Undo'));
    expect(sent().last, 'save null one {"group_id":null,"after":null}');
  });

  testDesktop('following the group can be chosen, but not undone', (
    tester,
  ) async {
    app.permissions
      ..stored = {
        const Place.channel('one'): const [
          PermissionOverride(Subject.role('mod'), allow: {'view_channel'}),
        ],
      }
      ..effect = const Effect(check: 'c7');
    await app.open(tester);
    app.api.log.clear();
    await drag(tester, 'one', above(tester, 'notes'));
    // Nobody is affected now, but a rule would be lost.
    expect(find.textContaining('Nobody gains or loses access.'), findsOne);
    await tapOn(tester, find.text('Follow the permissions of Staff'));

    // Something else changed since.
    app.permissions
      ..refusal = const ApiException(ApiProblem.conflict, '')
      ..effect = const Effect(
        check: 'c8',
        people: [
          AffectedPerson('tess', gained: {'view_channel'}),
        ],
      );
    await tapOn(tester, button('Move'));
    expect(find.textContaining('Tess gains access.'), findsOne);
    app.api.serverList = [
      _server(channels: [_channel('one', group: 'Staff', follows: true)]),
    ];
    await tapOn(tester, button('Move'));
    expect(
      sent().last,
      'save c8 one {"group_id":"Staff","after":null,"follows_group":true}',
    );
    expect(find.text('Moved one to Staff, place 1 of 1'), findsOne);
    expect(find.text('Undo'), findsNothing);
  });

  testDesktop('nothing is asked when the permissions are the same', (
    tester,
  ) async {
    await app.open(tester);
    app.api.log.clear();
    app.api.serverList = [
      _server(channels: [_channel('notes', group: 'Ops', follows: true)]),
    ];
    await drag(tester, 'notes', tester.getCenter(_row('Ops')));
    expect(
      sent().last,
      'save c1 notes {"group_id":"Ops","after":null,"follows_group":true}',
    );
    // Back in its old group, it follows that one again.
    await tapOn(tester, find.text('Undo'));
    expect(
      sent().last,
      'save null notes {"group_id":"Staff","after":null,"follows_group":true}',
    );
  });

  testDesktop('a move says so when the permissions do not load', (
    tester,
  ) async {
    await app.open(tester);
    app.permissions.unread.add(const Place.group('Ops'));
    await drag(tester, 'notes', tester.getCenter(_row('Ops')));
    expect(find.text(ApiException.offline.message), findsOne);
    expect(sent().where((call) => call.startsWith('save')), isEmpty);
  });

  testDesktop('a group can be dragged by its heading', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    app.api.serverList = [
      _server(groups: ['Arc', 'Staff', 'Ops']),
    ];
    await drag(tester, 'Arc', above(tester, 'Staff'));
    expect(sent(), ['save group null Arc {"after":null}']);
    expect(find.text('Moved Arc to place 1 of 3'), findsOne);
    await tapOn(tester, find.text('Undo'));
    expect(sent().last, 'save group null Arc {"after":"Ops"}');
  });

  testDesktop('the keyboard moves and renames too', (tester) async {
    await app.open(tester);
    await tapOn(tester, _row('two'));
    app.api.log.clear();
    Future<void> press(LogicalKeyboardKey arrow) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(arrow);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    while (!Focus.of(tester.element(_row('two'))).hasPrimaryFocus) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    // The focus moves along with the row.
    app.api.serverList = [
      _server(channels: [_channel('one'), _channel('three'), _channel('two')]),
    ];
    await press(LogicalKeyboardKey.arrowDown);
    expect(sent(), ['save null two {"after":"three"}']);
    expect(Focus.of(tester.element(_row('two'))).hasPrimaryFocus, true);
    // It is last now.
    await press(LogicalKeyboardKey.arrowDown);
    expect(sent().length, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pumpAndSettle();
    final name = find.descendant(
      of: find.byType(ChannelList),
      matching: find.byType(TextField),
    );
    await tester.enterText(name, ' second ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(sent().last, 'save null two {"name":"second"}');
    expect(name, findsNothing);
    expect(Focus.of(tester.element(_row('two'))).hasFocus, true);
  });

  testDesktop('a name that is refused stays open, and Escape closes it', (
    tester,
  ) async {
    await app.open(tester);
    app.api.log.clear();
    await tester.tap(_row('Staff'), buttons: 2);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Rename'));
    final name = find.descendant(
      of: find.byType(ChannelList),
      matching: find.byType(TextField),
    );
    app.permissions.refusal = const ApiException(ApiProblem.refused, 'No.');
    await tester.enterText(name, 'Crew');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(sent(), ['rename group Staff Crew']);
    expect(find.text('No.'), findsOne);
    expect(name, findsOne);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(name, findsNothing);
  });

  testWidgets('a phone has the same moves behind a long press', (tester) async {
    await app.open(tester, size: phone);
    app.api.log.clear();
    Future<void> choose(String text) async {
      await tester.ensureVisible(_row('two'));
      await tester.longPress(_row('two'));
      await tester.pumpAndSettle();
      await tapOn(tester, find.text(text));
    }

    await choose('Move up');
    expect(sent().last, 'save null two {"after":null}');
    await choose('Move to a group');
    await tapOn(tester, find.widgetWithText(RadioListTile<String?>, 'Ops'));
    await tapOn(tester, button('Move'));
    expect(sent().last, 'save c1 two {"group_id":"Ops"}');
    await choose('Delete');
    await tapOn(tester, button('Delete channel'));
    expect(sent().last, 'delete channel two');
  });

  testDesktop('someone who may not manage channels gets none of it', (
    tester,
  ) async {
    const held = {'view_channel', 'send_messages'};
    app.api.serverList = [
      ServerDetails(
        id: 's1',
        name: 'n',
        seq: 100,
        ownerId: 'x',
        permissions: held,
        roles: roles,
        groups: const [Group(id: 'Staff', name: 'Staff', permissions: held)],
        channels: [
          _channel('one', held: held),
          _channel('two', held: held),
          _channel('notes', group: 'Staff', held: held),
        ],
      ),
    ];
    await app.open(tester);
    app.api.log.clear();
    await drag(tester, 'two', above(tester, 'one'));
    await drag(tester, 'Staff', above(tester, 'one'));
    await tester.tap(_row('two'), buttons: 2);
    await tester.pumpAndSettle();
    expect(find.textContaining('Rename'), findsNothing);
    expect(sent(), isEmpty);
  });
}
