import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/screens/arrange_channels.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/spacers.dart';

import '../permissions/open_app.dart';

Channel _channel(
  String id,
  int position, {
  String? group,
  bool isVoice = false,
  Set<String> held = all,
}) => Channel(
  id: id,
  name: id,
  position: position,
  kind: isVoice ? ChannelKind.voice : ChannelKind.text,
  groupId: group,
  permissions: held,
);

ChannelSpacer _spacer(
  String id,
  int position, {
  String? group,
  bool isVoice = false,
  SpacerStyle style = SpacerStyle.heading,
}) => ChannelSpacer(
  id: id,
  position: position,
  kind: isVoice ? ChannelKind.voice : ChannelKind.text,
  style: style,
  text: style == SpacerStyle.heading ? id : '',
  groupId: group,
);

/// Lounge, then one, the heading Games, two and a line. In Staff: desk, the heading Crew
/// among the voice channels, and notes.
ServerDetails _server({Set<String> held = all, List<ChannelSpacer>? spacers}) =>
    ServerDetails(
      id: 's1',
      name: 'nullHybrid',
      seq: 100,
      ownerId: held == all ? 'ann' : 'x',
      permissions: held,
      roles: roles,
      groups: [Group(id: 'Staff', name: 'Staff', permissions: held)],
      channels: [
        _channel('lounge', 0, isVoice: true, held: held),
        _channel('one', 1, held: held),
        _channel('two', 3, held: held),
        _channel('desk', 5, group: 'Staff', isVoice: true, held: held),
        _channel('notes', 7, group: 'Staff', held: held),
      ],
      spacers:
          spacers ??
          [
            _spacer('Games', 2),
            _spacer('line', 4, style: SpacerStyle.line),
            _spacer('Crew', 6, group: 'Staff', isVoice: true),
          ],
    ).inParts;

Finder _row(String name) =>
    find.descendant(of: find.byType(ChannelList), matching: find.text(name));

void main() {
  const games = SpacerPlace('Games'), line = SpacerPlace('line');

  test('spacers and channels share one order', () {
    final server = _server();
    List<String> ids(ChannelKind kind, String? group) => [
      for (final row in server.rowsOf(kind, group)) row.id,
    ];
    expect(ids(ChannelKind.text, null), ['one', 'Games', 'two', 'line']);
    expect(ids(ChannelKind.voice, 'Staff'), ['desk', 'Crew']);
    // Also after a channel is read, and with a server that knows no spacers.
    final read = server.withChannels([
      for (final channel in server.channels) channel.withRead(),
    ]);
    expect(read.rowsOf(ChannelKind.text, null).map((row) => row.id), [
      'one',
      'Games',
      'two',
      'line',
    ]);
  });

  test('a spacer can be dropped among both kinds of channel', () {
    final server = _server();
    String? spot(Movable dragged, Object item, {bool isLower = false}) {
      final spot = dropSpot(server, dragged, item, isLower: isLower);
      return spot == null
          ? null
          : '${spot.groupId} ${spot.kind?.name} after ${spot.after}';
    }

    const one = Place.channel('one'), two = Place.channel('two');
    expect(spot(games, one), 'null text after null');
    expect(spot(games, two), null);
    expect(spot(games, two, isLower: true), 'null text after two');
    expect(
      spot(games, const Place.channel('lounge'), isLower: true),
      'null voice after lounge',
    );
    expect(spot(games, ChannelKind.voice), 'null voice after null');
    expect(spot(games, const Place.channel('notes')), 'Staff text after null');
    expect(spot(games, const Place.group('Staff')), 'Staff voice after null');
    // A channel goes after a spacer, and keeps its kind.
    expect(spot(one, games, isLower: true), 'null null after Games');
    expect(spot(one, const SpacerPlace('Crew')), 'Staff null after null');
  });

  test('a spacer needs the right to manage the place it goes to', () {
    const held = {'view_channel'};
    final server = _server(held: held);
    const crew = SpacerPlace('Crew'), one = Place.channel('one');
    expect(dropSpot(server, crew, one, isLower: false), null);
    expect(
      dropSpot(server, games, const Place.group('Staff'), isLower: false),
      null,
    );
  });

  test('steps go past one row at a time', () {
    final server = _server();
    ({String? id, ChannelKind? kind})? step(Movable item, {bool isUp = true}) =>
        stepAfter(server, item, isUp: isUp);
    expect(step(games), (id: null, kind: ChannelKind.text));
    expect(step(games, isUp: false), (id: 'two', kind: ChannelKind.text));
    expect(step(line, isUp: false), null);
    expect(step(const Place.channel('two')), (id: 'one', kind: null));
    // From one kind to the other. In a group nothing is between them.
    const crew = SpacerPlace('Crew');
    expect(step(crew, isUp: false), (id: 'notes', kind: ChannelKind.text));
    expect(step(crew), (id: null, kind: ChannelKind.voice));
    final first = _server(spacers: [_spacer('Games', 0)]);
    expect(stepAfter(first, games, isUp: true), (
      id: 'lounge',
      kind: ChannelKind.voice,
    ));
    final last = _server(spacers: [_spacer('Games', 1, isVoice: true)]);
    expect(stepAfter(last, games, isUp: false), (
      id: null,
      kind: ChannelKind.text,
    ));
    final low = _server(spacers: [_spacer('Games', 8, group: 'Staff')]);
    expect(stepAfter(low, games, isUp: true), (
      id: null,
      kind: ChannelKind.text,
    ));
  });

  test('temporary channels stay last, whatever spacers do', () {
    const crew = SpacerPlace('Crew'), match = Place.channel('match');
    final server = _server().withChannels([
      for (final channel in _server().channels)
        if (channel.id != 'notes') channel,
      const Channel(
        id: 'match',
        name: 'Match',
        position: 7,
        kind: ChannelKind.voice,
        groupId: 'Staff',
        temporary: Temporary(),
        permissions: all,
      ),
    ]);
    expect(server.rowsOf(ChannelKind.voice, 'Staff').map((row) => row.id), [
      'desk',
      'Crew',
      'match',
    ]);
    // The server refuses a place after one.
    expect(stepAfter(server, crew, isUp: false), null);
    for (final isLower in [false, true]) {
      expect(dropSpot(server, crew, match, isLower: isLower), null);
      expect(dropSpot(server, games, match, isLower: isLower)?.after, 'Crew');
    }
  });

  test('of gaps and lines side by side, one is left', () {
    ChannelSpacer plain(String id, SpacerStyle style) =>
        _spacer(id, 0, style: style);
    final rows = [
      plain('a', SpacerStyle.gap),
      plain('b', SpacerStyle.line),
      plain('c', SpacerStyle.gap),
      _channel('one', 0),
      plain('d', SpacerStyle.gap),
      _spacer('Games', 0),
      plain('e', SpacerStyle.gap),
    ];
    expect(withoutDoubles(rows).map((row) => row.id), [
      'b',
      'one',
      'd',
      'Games',
      'e',
    ]);
  });

  late OpenApp app;
  setUp(() => app = OpenApp()..api.serverList = [_server()]);

  Iterable<String> sent() =>
      app.api.log.where((line) => RegExp('^(save|make|delete)').hasMatch(line));
  Finder rowOf(String id) => find.byWidgetPredicate(
    (widget) => widget is SpacerRow && widget.spacer.id == id,
  );
  Future<void> choose(WidgetTester tester, Finder row, String text) async {
    await tester.tap(row, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text(text));
  }

  Future<void> drag(WidgetTester tester, Finder from, Offset to) async {
    final start = tester.getCenter(from);
    final mouse = await tester.startGesture(
      start,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 1; i <= 5; i++) {
      await mouse.moveTo(Offset.lerp(start, to, i / 5)!);
      await tester.pump();
    }
    await mouse.up();
    await tester.pumpAndSettle();
  }

  testDesktop('a spacer can be added below a channel', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    await choose(tester, _row('one'), 'Add a spacer below');
    expect(find.text('Everyone on the server sees it.'), findsOne);
    await tapOn(tester, button('Add'));
    expect(find.text('Type what the heading says.'), findsOne);
    await tester.enterText(field('What it says'), 'é' * 41);
    await tapOn(tester, button('Add'));
    expect(find.textContaining('room for 40 characters'), findsOne);
    expect(sent(), isEmpty);
    await tester.enterText(field('What it says'), ' News ');
    await tapOn(tester, find.text('Center'));
    await tapOn(tester, button('Add'));
    expect(sent(), [
      'make spacer {"style":"heading","kind":"text","text":"News",'
          '"align":"center","group_id":null,"after":"one"}',
    ]);

    await choose(tester, _row('Staff'), 'Add a spacer');
    expect(find.textContaining('view Staff itself'), findsOne);
    await tapOn(tester, find.text('Line'));
    await tapOn(tester, button('Add'));
    expect(
      sent().last,
      'make spacer {"style":"line","kind":"voice","text":"","align":"left",'
      '"group_id":"Staff","after":null}',
    );
  });

  testDesktop('a spacer can be dragged, and put back', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    final above = tester.getCenter(_row('one')) - const Offset(0, 8);
    await drag(tester, rowOf('line'), above);
    expect(sent(), ['save spacer line {"after":null}']);
    expect(find.text('Moved this line'), findsOne);
    await tapOn(tester, find.text('Undo'));
    expect(
      sent().last,
      'save spacer line {"kind":"text","group_id":null,"after":"two"}',
    );
  });

  testDesktop('a heading asks before other people see it', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    final above = tester.getCenter(_row('one')) - const Offset(0, 8);
    await drag(tester, _row('Crew'), above);
    expect(sent(), isEmpty);
    expect(find.text('Everyone on the server sees it.'), findsOne);
    await tapOn(tester, button('Cancel'));
    expect(sent(), isEmpty);
    await drag(tester, _row('Crew'), above);
    await tapOn(tester, button('Move'));
    expect(sent(), [
      'save spacer Crew {"kind":"text","group_id":null,"after":null}',
    ]);
  });

  testDesktop('a spacer can be changed, renamed and deleted', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    await choose(tester, _row('Games'), 'Change Games');
    await tapOn(tester, find.text('Gap'));
    await tapOn(tester, button('Save'));
    expect(
      sent().last,
      'save spacer Games {"style":"gap","text":"","align":"left"}',
    );

    // The window opens with the text selected. F2 changes it in place.
    await choose(tester, _row('Games'), 'Change Games');
    final text = tester.widget<EditableText>(field('What it says')).controller;
    expect(text.selection.textInside(text.text), 'Games');
    await tapOn(tester, button('Cancel'));
    Focus.of(
      tester.element(
        find
            .descendant(of: rowOf('Games'), matching: find.byType(DecoratedBox))
            .first,
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pumpAndSettle();
    final name = find.descendant(
      of: find.byType(ChannelList),
      matching: find.byType(TextField),
    );
    await tester.enterText(name, 'Play');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(sent().last, 'save spacer Games {"text":"Play"}');

    // A line has no name to change.
    await tester.tap(rowOf('line'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('Change this line'), findsOne);
    await tapOn(tester, find.text('Delete this line'));
    expect(sent().last, 'delete spacer line');
    await tapOn(tester, find.text('Undo'));
    expect(
      sent().last,
      'make spacer {"style":"line","kind":"text","text":"","align":"left",'
      '"group_id":null,"after":"two"}',
    );
    expect(find.text('It is back'), findsOne);
  });

  testDesktop('the keyboard moves a spacer', (tester) async {
    await app.open(tester);
    app.api.log.clear();
    bool hasFocus() => Focus.of(
      tester.element(
        find.descendant(of: rowOf('line'), matching: find.byType(DecoratedBox)),
      ),
    ).hasPrimaryFocus;
    for (var i = 0; i < 60 && !hasFocus(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(hasFocus(), true);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(sent().last, 'save spacer line {"after":"Games"}');
  });

  testDesktop('others see spacers, and nothing to do with them', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    app.api.serverList = [
      _server(
        held: {'view_channel'},
        spacers: [
          _spacer('Games', 2),
          _spacer('line', 4, style: SpacerStyle.line),
          _spacer('gap', 4, style: SpacerStyle.gap),
        ],
      ),
    ];
    await app.open(tester);
    app.api.log.clear();
    expect(rowOf('line'), findsOne);
    expect(rowOf('gap'), findsNothing);
    // A screen reader reads headings, and passes over lines.
    expect(find.bySemanticsLabel('Games'), findsOne);
    expect(find.bySemanticsLabel('Line'), findsNothing);
    await tester.tap(_row('Games'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.textContaining('Delete'), findsNothing);
    await drag(tester, _row('Games'), tester.getCenter(_row('one')));
    expect(sent(), isEmpty);
    semantics.dispose();
  });
}
