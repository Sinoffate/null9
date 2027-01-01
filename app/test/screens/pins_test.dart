import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/command_line.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/screens/pins_view.dart';

import '../permissions/open_app.dart';

ServerDetails _server({
  Set<String> held = const {...all, 'pin_messages'},
  bool hasPins = true,
}) {
  final server = serverWith(held: held);
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: 'mako',
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    channels: server.channels,
    hasPins: hasPins,
  );
}

const _mayRead = {'view_channel', 'send_messages'};

void main() {
  late OpenApp opened;
  var seq = 1000;

  setUp(() {
    opened = OpenApp();
    opened.api.serverList = [_server()];
    opened.settings
      ..isTestVersion = true
      ..triesNext = true;
  });

  Message post(String body, {String by = 'tess', String? root}) =>
      opened.api.post('netcode', body, by: by, root: root);

  /// Someone pins or unpins [message], and everyone hears of it.
  Future<void> pin(
    WidgetTester tester,
    Message message, {
    String by = 'mako',
    bool isPinned = true,
  }) {
    final changed = opened.api.setPinned(message.id, by, isPinned: isPinned);
    opened.live.event('message_updated', ++seq, message: changed);
    return tester.pumpAndSettle();
  }

  final list = find.byType(PinsView);
  Finder inList(String text) => find.descendant(
    of: list,
    matching: find.textContaining(text, findRichText: true),
  );
  Finder tile(String body) => find.ancestor(
    of: find.textContaining(body, findRichText: true),
    matching: find.byType(MessageTile),
  );
  Finder inTile(String body, String text) =>
      find.descendant(of: tile(body), matching: find.text(text));

  Future<void> openMenu(WidgetTester tester, String body) => tapOn(
    tester,
    find.descendant(
      of: tile(body),
      matching: find.byTooltip('Message options'),
    ),
  );
  Future<void> openList(WidgetTester tester) =>
      tapOn(tester, find.byTooltip('Kept here'));

  testDesktop('pins from the menu of a message, and undoes it', (tester) async {
    final message = post('Rules');
    await opened.open(tester);
    expect(inTile('Rules', 'Pinned'), findsNothing);

    await openMenu(tester, 'Rules');
    await tapOn(tester, find.text('Pin to this channel'));
    expect(opened.api.log, contains('pin ${message.id}'));
    // Without waiting for the live update.
    expect(inTile('Rules', 'Pinned'), findsOneWidget);
    expect(find.widgetWithText(SnackBar, 'Pinned'), findsOneWidget);

    await tapOn(tester, find.text('Undo'));
    expect(opened.api.log, contains('unpin ${message.id}'));
    expect(inTile('Rules', 'Pinned'), findsNothing);
    expect(find.widgetWithText(SnackBar, 'Unpinned'), findsOneWidget);
  });

  testDesktop('unpins from the menu, and undoes it', (tester) async {
    final message = post('Rules');
    opened.api.setPinned(message.id, 'mako', isPinned: true);
    await opened.open(tester);
    expect(inTile('Rules', 'Pinned'), findsOneWidget);
    await openMenu(tester, 'Rules');
    expect(find.text('Pin to this channel'), findsNothing);
    await tapOn(tester, find.text('Unpin'));
    expect(inTile('Rules', 'Pinned'), findsNothing);
    await tapOn(tester, find.text('Undo'));
    expect(inTile('Rules', 'Pinned'), findsOneWidget);
  });

  testDesktop('says that a message is pinned, also without a name above it', (
    tester,
  ) async {
    post('First');
    final second = post('Second');
    await opened.open(tester);
    expect(tester.widget<MessageTile>(tile('Second')).follows, isTrue);
    await pin(tester, second);
    expect(inTile('Second', 'Pinned'), findsOneWidget);
    expect(inTile('First', 'Pinned'), findsNothing);
    expect(opened.session.channelHere('netcode')!.unread, 0);
  });

  testDesktop('lists the newest pin first, and follows what changes', (
    tester,
  ) async {
    final first = post('First');
    final second = post('Second', by: 'vee');
    final third = post('Third');
    opened.api
      ..setPinned(second.id, 'mako', isPinned: true)
      ..setPinned(first.id, 'ann', isPinned: true);
    await opened.open(tester);
    await openList(tester);
    expect(
      tester.getTopLeft(inList('First')).dy,
      lessThan(tester.getTopLeft(inList('Second')).dy),
    );
    expect(inList('Pinned by Mako'), findsOneWidget);
    expect(inList('Pinned by you'), findsOneWidget);
    expect(inList('Vee'), findsOneWidget);
    expect(inList('Third'), findsNothing);

    await pin(tester, third);
    expect(
      tester.getTopLeft(inList('Third')).dy,
      lessThan(tester.getTopLeft(inList('First')).dy),
    );
    await pin(tester, first, isPinned: false);
    expect(inList('First'), findsNothing);

    await opened.api.edit(second.id, 'Another text');
    opened.live.event(
      'message_updated',
      ++seq,
      message: await opened.api.message(second.id),
    );
    await tester.pumpAndSettle();
    expect(inList('Another text'), findsOneWidget);

    await opened.api.delete(third.id);
    opened.live.event(
      'message_updated',
      ++seq,
      message: await opened.api.message(third.id),
    );
    await tester.pumpAndSettle();
    expect(inList('Another text'), findsOneWidget);
    expect(inList('Pinned by'), findsOneWidget);
  });

  testDesktop('misses no change that arrives while the list loads', (
    tester,
  ) async {
    final first = post('First');
    final second = post('Second');
    opened.api.setPinned(first.id, 'mako', isPinned: true);
    await opened.open(tester);
    final hold = opened.api.holdPins = Completer();
    await openList(tester);
    expect(find.text('Loading pins…'), findsOneWidget);
    await pin(tester, first, isPinned: false);
    await pin(tester, second);
    opened.api.holdPins = null;
    hold.complete();
    await tester.pumpAndSettle();
    expect(inList('First'), findsNothing);
    expect(inList('Second'), findsOneWidget);
  });

  testDesktop('loads again after changes were missed', (tester) async {
    final message = post('Rules');
    await opened.open(tester);
    await openList(tester);
    expect(find.text('Nothing is pinned here'), findsOneWidget);
    opened.api.setPinned(message.id, 'mako', isPinned: true);
    opened.live.push({'type': 'resync', 'server_id': 's1', 'seq': ++seq});
    await tester.pumpAndSettle();
    expect(inList('Rules'), findsOneWidget);
  });

  testDesktop('unpins from the list, with the mouse and with Delete', (
    tester,
  ) async {
    for (final body in ['First', 'Second']) {
      opened.api.setPinned(post(body).id, 'mako', isPinned: true);
    }
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, find.byTooltip('Unpin').first);
    expect(inList('Second'), findsNothing);
    expect(find.widgetWithText(SnackBar, 'Unpinned'), findsOneWidget);

    Focus.of(tester.element(inList('Pinned by'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(find.text('Nothing is pinned here'), findsOneWidget);
    expect(find.text('Choose Pin in the menu of a message'), findsOneWidget);
    await tapOn(tester, find.text('Undo'));
    expect(inList('First'), findsOneWidget);
  });

  testDesktop('a click leads to the message, and the list stays', (
    tester,
  ) async {
    final message = post('Rules');
    for (var n = 0; n < 60; n++) {
      post('Later $n');
    }
    opened.api.setPinned(message.id, 'mako', isPinned: true);
    await opened.open(tester);
    expect(tile('Rules'), findsNothing);
    await openList(tester);
    await tapOn(tester, inList('Rules'));
    expect(tile('Rules'), findsOneWidget);
    expect(opened.session.timeline!.target?.id, message.id);
    expect(list, findsOneWidget);
    await openList(tester);
    expect(list, findsNothing);
  });

  testDesktop('a pinned reply opens its thread, and the list comes back', (
    tester,
  ) async {
    final root = post('Root');
    final reply = post('A reply', root: root.id);
    opened.api.setPinned(reply.id, 'mako', isPinned: true);
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, inList('A reply'));
    expect(list, findsNothing);
    expect(find.text('Thread'), findsOneWidget);
    expect(tile('A reply'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Close thread'));
    expect(list, findsOneWidget);
  });

  testDesktop('an open thread comes back when the list is closed', (
    tester,
  ) async {
    final root = post('Root');
    post('A reply', root: root.id);
    await opened.open(tester);
    await tapOn(tester, find.textContaining('1 reply'));
    expect(find.text('Thread'), findsOneWidget);
    await openList(tester);
    expect(find.text('Thread'), findsNothing);
    expect(list, findsOneWidget);
    await tapOn(tester, find.byTooltip('Close what is kept here'));
    expect(list, findsNothing);
    expect(find.text('Thread'), findsOneWidget);
  });

  testDesktop('another channel closes the list', (tester) async {
    await opened.open(tester);
    await openList(tester);
    expect(list, findsOneWidget);
    await tapOn(tester, find.text('roadmap'));
    expect(list, findsNothing);
    await tapOn(tester, find.text('netcode'));
    expect(list, findsNothing);
    await tapOn(tester, find.text('Staff room'));
    expect(find.byTooltip('Kept here'), findsNothing);
  });

  testDesktop('whoever may not pin only sees the list', (tester) async {
    opened.api.serverList = [_server(held: _mayRead)];
    final message = post('Rules', by: 'ann');
    opened.api.setPinned(message.id, 'mako', isPinned: true);
    await opened.open(tester);
    await openMenu(tester, 'Rules');
    expect(find.text('Copy text'), findsOneWidget);
    expect(find.text('Unpin'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await openList(tester);
    expect(inList('Rules'), findsOneWidget);
    expect(find.byTooltip('Unpin'), findsNothing);
    Focus.of(tester.element(inList('Pinned by'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await pin(tester, message, isPinned: false);
    expect(opened.api.log, isNot(contains('unpin ${message.id}')));
    expect(find.text('Nothing is pinned here'), findsOneWidget);
    expect(find.textContaining('Choose Pin'), findsNothing);
  });

  testDesktop('the list can be loaded again after a problem', (tester) async {
    opened.api.setPinned(post('Rules').id, 'mako', isPinned: true);
    await opened.open(tester);
    opened.api.failure = ApiException.offline;
    await openList(tester);
    expect(find.text('The pins could not be loaded'), findsOneWidget);
    opened.api.failure = null;
    await tapOn(tester, find.text('Try again'));
    expect(inList('Rules'), findsOneWidget);
  });

  testDesktop('a full list says so, and opens', (tester) async {
    post('Rules');
    await opened.open(tester);
    await openMenu(tester, 'Rules');
    const text =
        'This channel has 100 pins, which is the most. Unpin one first.';
    opened.api.failure = const ApiException(ApiProblem.conflict, text);
    await tapOn(tester, find.text('Pin to this channel'));
    opened.api.failure = null;
    expect(find.text(text), findsOneWidget);
    expect(inTile('Rules', 'Pinned'), findsNothing);
    await tapOn(tester, find.text('Show pins'));
    expect(list, findsOneWidget);
  });

  testDesktop('shows the first six lines and the names of files', (
    tester,
  ) async {
    final long = post([for (var n = 1; n < 20; n++) 'Line $n'].join('\n'));
    final short = opened.api.post(
      'netcode',
      '',
      by: 'tess',
      files: const [SharedFile(id: 'f1', name: 'notes.pdf', size: 5)],
    );
    opened.api
      ..setPinned(long.id, 'mako', isPinned: true)
      ..setPinned(short.id, 'mako', isPinned: true);
    await opened.open(tester);
    await openList(tester);
    expect(inList('notes.pdf'), findsOneWidget);
    expect(inList('…'), findsOneWidget);
    final box = tester.getRect(
      find.descendant(
        of: find.byType(FirstLines),
        matching: find.byType(SingleChildScrollView),
      ),
    );
    expect(box.height, closeTo(6 * 24, 1));
  });

  testWidgets('on a phone the list is a page of its own', (tester) async {
    opened.api.setPinned(post('Rules').id, 'mako', isPinned: true);
    await opened.open(tester, size: phone);
    await tapOn(tester, find.text('netcode'));
    await openList(tester);
    expect(list, findsOneWidget);
    expect(find.byType(MessageTile), findsNothing);
    expect(find.text('Kept here'), findsOneWidget);

    await tapOn(tester, find.byTooltip('Back'));
    expect(list, findsNothing);
    expect(tile('Rules'), findsOneWidget);

    await openList(tester);
    await tapOn(tester, inList('Rules'));
    expect(list, findsNothing);
    expect(tile('Rules'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Server settings'), findsOneWidget);
  });

  testDesktop('the command line shows the list too', (tester) async {
    final message = post('Rules');
    opened.api.setPinned(message.id, 'mako', isPinned: true);
    opened.settings.interface = commandLineInterface.id;
    await opened.open(tester);
    await openList(tester);
    expect(tile('Rules'), findsOneWidget);
    expect(list, findsOneWidget);
    // Too narrow for both.
    tester.view.physicalSize = const Size(1030, 800);
    await tester.pumpAndSettle();
    expect(find.byType(CommandLine), findsOneWidget);
    expect(tile('Rules'), findsNothing);
    await tapOn(tester, inList('Rules'));
    expect(list, findsNothing);
    expect(tile('Rules'), findsOneWidget);
  });

  group('Nothing of it shows', () {
    Future<void> looksOld(WidgetTester tester) async {
      opened.api.setPinned(post('Rules').id, 'mako', isPinned: true);
      await opened.open(tester);
      expect(find.byTooltip('Kept here'), findsNothing);
      expect(find.text('Pinned'), findsNothing);
      await openMenu(tester, 'Rules');
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Unpin'), findsNothing);
    }

    testDesktop('while the switch is off', (tester) async {
      opened.settings.triesNext = false;
      await looksOld(tester);
    });

    testDesktop('with an older server', (tester) async {
      opened.api.serverList = [_server(hasPins: false)];
      await looksOld(tester);
    });

    testDesktop('once the switch is turned off', (tester) async {
      opened.api.setPinned(post('Rules').id, 'mako', isPinned: true);
      await opened.open(tester);
      await openList(tester);
      final before = tester.element(tile('Rules'));
      opened.settings.triesNext = false;
      await tester.pumpAndSettle();
      expect(list, findsNothing);
      expect(find.text('Pinned'), findsNothing);
      // Nothing that was typed or scrolled is lost.
      expect(tester.element(tile('Rules')), same(before));
    });
  });
}
