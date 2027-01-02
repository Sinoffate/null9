import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/decisions/decisions_view.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/command_line.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/screens/pins_view.dart';

import '../fake_null9_api.dart';
import '../permissions/open_app.dart';

ServerDetails _server({Set<String> held = all, bool hasDecisions = true}) {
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
    hasPins: true,
    hasDecisions: hasDecisions,
  );
}

const _mayWrite = {'view_channel', 'send_messages'};

void main() {
  late OpenApp opened;
  var seq = 1000;

  setUp(() {
    opened = OpenApp();
    opened.api.serverList = [_server()];
    opened.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  Message post(String body, {String by = 'tess', String? root}) =>
      opened.api.post('netcode', body, by: by, root: root);

  /// Everyone hears that something about the decisions changed.
  Future<void> tell(WidgetTester tester, [String? messageId]) async {
    opened.live.event('decisions_changed', ++seq, channel: 'netcode');
    if (messageId != null) {
      opened.live.event(
        'message_updated',
        ++seq,
        message: await opened.api.message(messageId),
      );
    }
    await tester.pumpAndSettle();
  }

  final list = find.byType(DecisionsView);
  final tab = find.widgetWithText(Tab, 'Decisions');
  Finder inList(String text) =>
      find.descendant(of: list, matching: find.text(text));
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
  Future<void> startMarking(WidgetTester tester, String body) async {
    await openMenu(tester, body);
    await tapOn(tester, find.text('Keep'));
    await tapOn(tester, find.text('Mark as decided'));
  }

  Future<void> openList(WidgetTester tester) =>
      tapOn(tester, find.byTooltip('Kept here'));
  Future<void> openOptions(WidgetTester tester, [int at = 0]) =>
      tapOn(tester, find.byTooltip('Decision options').at(at));

  testDesktop('a decision does not tell what its message hides', (
    tester,
  ) async {
    final made = post('It is ||the ghost||');
    opened.api.setDecided(made.id, 'tess');
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    expect(inList('It is [Spoiler]'), findsOneWidget);
  });

  testDesktop('marks a message, which replaces an older decision', (
    tester,
  ) async {
    final old = post('Saturday it is');
    final made = post("ok, let's do that", by: 'mako');
    opened.api.setDecided(old.id, 'tess', line: 'We raid on Saturdays');
    await opened.open(tester);
    await startMarking(tester, 'ok, let');
    expect(find.textContaining('From the message of Mako'), findsOneWidget);
    expect(
      find.text('Everyone who can see netcode sees it. Nobody is notified.'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(EditableText).last, ' We raid Fridays ');
    await tapOn(tester, find.text('Nothing'));
    await tapOn(tester, find.text('We raid on Saturdays, today').last);
    await tapOn(tester, find.text('Mark it'));
    expect(
      opened.api.log,
      contains('decide ${made.id} "We raid Fridays" replaces d1'),
    );
    expect(find.text('Mark as decided'), findsNothing);
    // Without waiting for the live update.
    expect(inTile('ok, let', 'Decided'), findsOneWidget);
    await tell(tester, old.id);
    expect(inTile('Saturday it is', 'Decided, replaced later'), findsOneWidget);

    await tapOn(tester, inTile('ok, let', 'Decided'));
    expect(inList('We raid Fridays'), findsOneWidget);
    expect(inList("Mako: ok, let's do that"), findsOneWidget);
    expect(inList('You marked it, today'), findsOneWidget);
    expect(inList('Now: We raid Fridays'), findsOneWidget);
    expect(
      tester.widget<Text>(inList('We raid on Saturdays')).style!.decoration,
      TextDecoration.lineThrough,
    );

    // Once it is marked, the menu leads there.
    await openMenu(tester, 'ok, let');
    await tapOn(tester, find.text('Keep'));
    expect(find.text('Mark as decided'), findsNothing);
    expect(find.text('Show the decision'), findsOneWidget);
  });

  testDesktop('without a line, the message stands in the list', (tester) async {
    final message = post('Loot goes\nto whoever needs it');
    await opened.open(tester);
    await startMarking(tester, 'Loot goes');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(opened.api.log, contains('decide ${message.id} "" replaces null'));
    await tapOn(tester, find.text('Decided'));
    expect(inList('Loot goes to whoever needs it'), findsOneWidget);
    expect(find.textContaining('Tess: Loot'), findsNothing);
  });

  testDesktop('the tab comes with the first decision, and goes with the last', (
    tester,
  ) async {
    final message = post('Fridays');
    await opened.open(tester);
    await openList(tester);
    expect(find.byType(PinsView), findsOneWidget);
    expect(tab, findsNothing);

    opened.api.setDecided(message.id, 'mako', line: 'We raid on Fridays');
    await tell(tester, message.id);
    expect(find.byType(PinsView), findsOneWidget);
    await tapOn(tester, tab);
    expect(inList('Mako marked it, today'), findsOneWidget);

    await openOptions(tester);
    await tapOn(tester, find.text('Take the mark off'));
    expect(
      find.text('"We raid on Fridays" leaves the list. The message stays.'),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Take it off'));
    expect(opened.api.log, contains('remove decision d1'));
    expect(find.text('Nothing is marked'), findsOneWidget);
    expect(find.text('Use "Keep" in the menu of a message.'), findsOneWidget);

    // It opens again where it was, unless that is gone.
    await openList(tester);
    await openList(tester);
    expect(tab, findsNothing);
    expect(find.byType(PinsView), findsOneWidget);
  });

  testDesktop('opens on the tab that was used last', (tester) async {
    opened.api.setDecided(post('Fridays').id, 'mako');
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    await openList(tester);
    expect(list, findsNothing);
    await openList(tester);
    expect(list, findsOneWidget);
    await tapOn(tester, find.widgetWithText(Tab, 'Pins'));
    expect(find.byType(PinsView), findsOneWidget);
  });

  testDesktop('a press leads to the message, with the talk before it', (
    tester,
  ) async {
    post('Friday or Saturday?');
    final message = post('Friday');
    for (var n = 0; n < 60; n++) {
      post('Later $n');
    }
    opened.api.setDecided(message.id, 'mako', line: 'We raid then');
    await opened.open(tester);
    expect(tile('Friday'), findsNothing);
    await openList(tester);
    await tapOn(tester, tab);
    await tapOn(tester, inList('We raid then'));
    expect(opened.session.timeline!.target?.id, message.id);
    expect(tile('Friday or Saturday?'), findsOneWidget);
    expect(list, findsOneWidget);
  });

  testDesktop('taking a mark off says what holds again', (tester) async {
    final old = opened.api.setDecided(post('One').id, 'tess', line: 'Saturday');
    opened.api.setDecided(
      post('Two').id,
      'ann',
      line: 'Friday',
      replaces: old.id,
    );
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    await openOptions(tester);
    await tapOn(tester, find.text('Take the mark off'));
    expect(
      find.text(
        '"Friday" leaves the list. The message stays. '
        '"Saturday" is then no longer crossed out.',
      ),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Cancel'));
    expect(inList('Friday'), findsOneWidget);
    await openOptions(tester);
    await tapOn(tester, find.text('Take the mark off'));
    opened.api.failure = ApiException.offline;
    await tapOn(tester, find.text('Take it off'));
    opened.api.failure = null;
    expect(find.byType(SnackBar), findsOneWidget);
    expect(inList('Friday'), findsOneWidget);
  });

  testDesktop('changes what was said, and keeps what it replaces', (
    tester,
  ) async {
    final old = opened.api.setDecided(post('One').id, 'tess', line: 'Saturday');
    final two = post('Two');
    opened.api.setDecided(two.id, 'ann', line: 'Friday', replaces: old.id);
    final three = post('Three');
    opened.api.setDecided(three.id, 'ann', line: 'Something newer');
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    await openOptions(tester, 1);
    await tapOn(tester, find.text('Change it'));
    // A newer one can't be replaced.
    expect(find.text('Saturday, today'), findsOneWidget);
    await tapOn(tester, find.text('Saturday, today'));
    expect(find.text('Something newer, today'), findsNothing);
    await tapOn(tester, find.text('Saturday, today').last);
    await tester.enterText(find.byType(EditableText).last, 'Friday at 21:00');
    await tapOn(tester, find.text('Save'));
    expect(
      opened.api.log,
      contains('decide ${two.id} "Friday at 21:00" replaces d1'),
    );
    expect(inList('Friday at 21:00'), findsOneWidget);

    // Nobody changes the line of someone else.
    await openOptions(tester, 2);
    expect(find.text('Take the mark off'), findsOneWidget);
    expect(find.text('Change it'), findsNothing);
  });

  testDesktop('says who marked it a moment before', (tester) async {
    final message = post('Fridays');
    await opened.open(tester);
    await startMarking(tester, 'Fridays');
    await tester.enterText(find.byType(EditableText).last, 'Mine');
    opened.api.setDecided(message.id, 'tess', line: 'Raids are on Fridays');
    await tapOn(tester, find.text('Mark it'));
    expect(find.text('This is marked already'), findsOneWidget);
    expect(
      find.text('Tess marked it as "Raids are on Fridays".'),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Show it'));
    expect(inList('Raids are on Fridays'), findsOneWidget);
  });

  testDesktop('keeps the typed line after a problem', (tester) async {
    final message = post('Fridays');
    await opened.open(tester);
    await startMarking(tester, 'Fridays');
    await tester.enterText(find.byType(EditableText).last, 'Every Friday');
    opened.api.failure = ApiException.offline;
    await tapOn(tester, find.text('Mark it'));
    expect(
      find.textContaining('It was not marked.', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Every Friday'), findsOneWidget);
    opened.api.failure = null;
    await tapOn(tester, find.text('Try again'));
    expect(
      opened.api.log,
      contains('decide ${message.id} "Every Friday" replaces null'),
    );
    expect(inTile('Fridays', 'Decided'), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
  });

  testDesktop('keeps what is left once the message is deleted', (tester) async {
    final one = post('One'), two = post('Two');
    opened.api
      ..setDecided(one.id, 'mako', line: 'We raid on Fridays')
      ..setDecided(two.id, 'mako');
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    await opened.api.delete(one.id);
    await opened.api.delete(two.id);
    await tell(tester, one.id);
    await tell(tester, two.id);
    expect(inList('We raid on Fridays'), findsOneWidget);
    expect(inList('The message was deleted'), findsOneWidget);
    expect(inList('Words gone with the message'), findsOneWidget);
    expect(inTile('This message was deleted', 'Decided'), findsNothing);
    await openOptions(tester);
    expect(find.text('Show in chat'), findsNothing);
    expect(find.text('Take the mark off'), findsOneWidget);
  });

  testDesktop('follows an edited message', (tester) async {
    final message = post('Fridays');
    opened.api.setDecided(message.id, 'mako');
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    opened.live.event(
      'message_updated',
      ++seq,
      message: await opened.api.edit(message.id, 'Sundays'),
    );
    await tester.pumpAndSettle();
    expect(inList('Sundays'), findsOneWidget);
  });

  testDesktop('goes to an old decision, however many came after it', (
    tester,
  ) async {
    late FakeDecision first;
    final messages = [for (var n = 0; n < 130; n++) post('Message $n')];
    for (final (at, message) in messages.indexed) {
      final made = opened.api.setDecided(message.id, 'mako', line: 'Line $at');
      if (at == 0) first = made;
    }
    opened.api.setDecided(
      post('The newest').id,
      'mako',
      line: 'New',
      replaces: first.id,
    );
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    expect(inList('Line 0'), findsNothing);
    expect(find.text('Show older ones'), findsOneWidget);
    await opened.session.openAt(messages.first);
    await tester.pumpAndSettle();
    // Something else can cover the sign where it is now.
    tester
        .widget<TextButton>(
          find.ancestor(
            of: find.text('Decided, replaced later'),
            matching: find.bySubtype<TextButton>(),
          ),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    expect(inList('Line 0').hitTestable(), findsOneWidget);
    await tapOn(tester, inList('Now: New'));
    expect(inList('New').hitTestable(), findsOneWidget);
  });

  testDesktop('works with the keyboard and a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    final old = opened.api.setDecided(post('One').id, 'tess', line: 'Saturday');
    final two = post('Two');
    opened.api.setDecided(two.id, 'mako', line: 'Friday', replaces: old.id);
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    expect(
      find.bySemanticsLabel('Friday, decided, marked by Mako today, 1 of 2'),
      findsOneWidget,
    );
    final below = find.bySemanticsLabel(
      'Saturday, replaced, marked by Tess today, 2 of 2',
    );
    expect(below, findsOneWidget);
    Focus.of(tester.element(inList('Saturday'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened.session.timeline!.target?.id, two.id);
    handle.dispose();
  });

  testDesktop('whoever may not write only reads the list', (tester) async {
    opened.api.serverList = [
      _server(held: const {'view_channel'}),
    ];
    final message = post('Fridays');
    post('Something else');
    opened.api.setDecided(message.id, 'mako');
    await opened.open(tester);
    await openMenu(tester, 'Something else');
    expect(find.text('Copy text'), findsOneWidget);
    expect(find.text('Keep'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tapOn(tester, find.text('Decided'));
    expect(
      find.text('Only people who may write here can mark decisions.'),
      findsOneWidget,
    );
    await openOptions(tester);
    expect(find.text('Show in chat'), findsOneWidget);
    expect(find.text('Take the mark off'), findsNothing);
  });

  testDesktop('members take off only their own marks', (tester) async {
    opened.api.serverList = [_server(held: _mayWrite)];
    opened.api
      ..setDecided(post('One').id, 'mako', line: 'Theirs')
      ..setDecided(post('Two').id, 'ann', line: 'Mine');
    await opened.open(tester);
    await openList(tester);
    await tapOn(tester, tab);
    await openOptions(tester);
    expect(find.text('Take the mark off'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await openOptions(tester, 1);
    expect(find.text('Show in chat'), findsOneWidget);
    expect(find.text('Take the mark off'), findsNothing);
  });

  testDesktop('the list can be loaded again after a problem', (tester) async {
    opened.api.setDecided(post('Fridays').id, 'mako');
    await opened.open(tester);
    opened.api.failure = ApiException.offline;
    await tapOn(tester, find.text('Decided'));
    expect(find.text('The decisions could not be loaded'), findsOneWidget);
    opened.api.failure = null;
    await tapOn(tester, find.text('Try again'));
    expect(inList('Fridays'), findsOneWidget);
  });

  testWidgets('on a phone', (tester) async {
    post('Fridays');
    await opened.open(tester, size: phone);
    await tapOn(tester, find.text('netcode'));
    await startMarking(tester, 'Fridays');
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(EditableText).last, 'We raid then');
    await tapOn(tester, find.text('Mark it'));
    await tapOn(tester, find.text('Decided'));
    expect(find.byType(MessageTile), findsNothing);
    await tapOn(tester, inList('We raid then'));
    expect(list, findsNothing);
    expect(tile('Fridays'), findsOneWidget);
  });

  testDesktop('the command line has a word for it', (tester) async {
    opened.api.setDecided(post('Fridays').id, 'mako', line: 'We raid then');
    opened.settings.interface = commandLineInterface.id;
    await opened.open(tester);
    expect(inTile('Fridays', 'Decided'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byType(CommandLine),
        matching: find.byType(EditableText),
      ),
      '/decisions',
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(inList('We raid then'), findsOneWidget);
  });

  testDesktop('is there without pins too', (tester) async {
    opened.settings.triesNext = false;
    post('Fridays');
    await opened.open(tester);
    await openList(tester);
    expect(find.text('Nothing is marked'), findsOneWidget);
    expect(find.byType(PinsView), findsNothing);
  });

  group('Nothing of it shows', () {
    Future<void> looksOld(WidgetTester tester) async {
      opened.api.setDecided(post('Fridays').id, 'mako');
      await opened.open(tester);
      expect(find.text('Decided'), findsNothing);
      await openMenu(tester, 'Fridays');
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Keep'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await openList(tester);
      expect(tab, findsNothing);
      expect(opened.api.log.where((one) => one.contains('decision')), isEmpty);
    }

    testDesktop('while the switch is off', (tester) async {
      opened.settings.triesLater = false;
      await looksOld(tester);
    });

    testDesktop('with an older server', (tester) async {
      opened.api.serverList = [_server(hasDecisions: false)];
      await looksOld(tester);
    });
  });
}
