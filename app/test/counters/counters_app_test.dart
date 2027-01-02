import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/counters/counter_row.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/sign_row.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../interfaces/command_line_test.dart' show run;
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

const deaths = Counter(
  id: 'd',
  name: 'Deaths',
  number: 47,
  changedBy: 'mako',
  changedByName: 'Mako',
);
const wins = Counter(id: 'w', name: 'Wins', number: 12);

/// Anyone who may write can call one this.
const invite = Counter(
  id: 'i',
  name: 'Join null9.example#abc123',
  number: 3,
  changedBy: 'mako',
  changedByName: 'Mako',
);

const _reader = {'view_channel', 'connect', 'speak'};
const _writer = {..._reader, 'send_messages'};

Counter numbered(int number, {String by = 'ann', bool canUndo = true}) =>
    Counter(
      id: 'd',
      name: 'Deaths',
      number: number,
      changedBy: by,
      changedByName: by == 'ann' ? 'Ann' : 'Mako',
      canUndo: canUndo,
    );

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
    it.api
      ..serverList = [serverWith(hasCounters: true, hasPins: true)]
      ..counterLists['room'] = const [deaths, wins]
      ..counterLists['netcode'] = const [deaths, wins];
  });

  void hold(Set<String> held) => it.api.serverList = [
    serverWith(ownerId: 'mako', held: held, hasCounters: true, hasPins: true),
  ];

  Future<void> tell(
    WidgetTester tester,
    List<Counter> counters, {
    String channel = 'room',
  }) async {
    it.live.push({
      'type': 'counters',
      'server_id': 's1',
      'channel_id': channel,
      'counters': [
        for (final one in counters)
          {
            'id': one.id,
            'name': one.name,
            'number': one.number,
            'changed_by': one.changedBy,
            'changed_by_name': one.changedByName,
            'can_undo': one.canUndo,
          },
      ],
    });
    await tester.pumpAndSettle();
  }

  /// Joins the call of the voice channel.
  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Staff room').first);
    await tester.pumpAndSettle();
  }

  /// Opens the list of counters of the text channel.
  Future<void> openList(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    if (size == phone) await tapOn(tester, find.text('netcode').first);
    await tapOn(tester, find.byTooltip('Kept here'));
    await tapOn(tester, find.text('Counters'));
  }

  Finder rowOf(String name) =>
      find.ancestor(of: find.text(name), matching: find.byType(CounterRow));
  Finder inRow(String name, Finder what) =>
      find.descendant(of: rowOf(name), matching: what);
  Future<void> openMenu(WidgetTester tester, String name) =>
      tapOn(tester, inRow(name, find.byTooltip('Options of $name')));

  /// The button behind a tooltip.
  bool isOn(WidgetTester tester, Finder tooltip) =>
      tester
          .widget<IconButton>(
            find.ancestor(of: tooltip, matching: find.byType(IconButton)),
          )
          .onPressed !=
      null;

  group('in a call', () {
    testDesktop('nothing shows without the switch', (tester) async {
      it.settings.triesLater = false;
      await join(tester);
      expect(find.text('Deaths'), findsNothing);
      expect(it.api.log, isNot(contains('counters room')));
    });

    testDesktop('nothing shows on an older server', (tester) async {
      it.api.serverList = [serverWith()];
      await join(tester);
      expect(find.text('Deaths'), findsNothing);
      expect(it.api.log, isNot(contains('counters room')));
    });

    testDesktop('a sign has the number and a plus', (tester) async {
      await join(tester);
      expect(find.text('Deaths'), findsOneWidget);
      expect(find.text('47'), findsOneWidget);
      await tapOn(tester, find.byTooltip('One more: Deaths'));
      expect(it.api.log, contains('count d more'));
      // Only what comes live counts.
      expect(find.text('47'), findsOneWidget);
      await tell(tester, [numbered(48), wins]);
      expect(find.text('48'), findsOneWidget);
    });

    testDesktop('a press opens the rest', (tester) async {
      await join(tester);
      await tapOn(tester, find.text('Deaths'));
      expect(rowOf('Deaths'), findsOneWidget);
      expect(find.text('Last: Mako'), findsOneWidget);
      expect(find.text('Undo'), findsNothing);
      await tapOn(tester, find.byTooltip('One less: Deaths'));
      expect(it.api.log, contains('count d less'));
      await tell(tester, [numbered(46), wins]);
      expect(find.text('Last: you'), findsOneWidget);
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log, contains('count d undo'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(rowOf('Deaths'), findsNothing);
    });

    testDesktop('someone who may not write only reads', (tester) async {
      hold(_reader);
      await join(tester);
      expect(find.text('47'), findsOneWidget);
      expect(find.byTooltip('One more: Deaths'), findsNothing);
      await tapOn(tester, find.text('Deaths'));
      expect(find.byTooltip('One less: Deaths'), findsNothing);
    });

    testDesktop('a press that fails says so', (tester) async {
      await join(tester);
      it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await tapOn(tester, find.byTooltip('One more: Deaths'));
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testDesktop('the row stays one line, with the rest behind a button', (
      tester,
    ) async {
      it.api.counterLists['room'] = [
        for (var i = 1; i <= 20; i++)
          Counter(id: '$i', name: 'Times Dax got lost $i', number: i),
      ];
      await join(tester);
      final row = tester.getSize(find.byType(SignRow));
      expect(row.height, lessThan(50));
      final shown = tester.widgetList(find.byType(CallSign)).length - 1;
      expect(shown, inInclusiveRange(1, 19));
      await tapOn(tester, find.text('${20 - shown} more'));
      expect(rowOf('Times Dax got lost 20'), findsOneWidget);
      expect(find.byType(CounterRow), findsNWidgets(20 - shown));
    });

    testDesktop('one with a long name does not get wider than the page', (
      tester,
    ) async {
      it.api.counterLists['room'] = [
        Counter(id: 'd', name: 'W' * 40, number: 999),
        wins,
      ];
      await join(tester, size: phone);
      expect(tester.takeException(), isNull);
      expect(find.text('999'), findsOneWidget);
      expect(find.text('1 more'), findsOneWidget);
    });

    testDesktop('a new one comes from the activities', (tester) async {
      await join(tester);
      await tapOn(tester, find.text('Activities'));
      await tapOn(tester, find.text('Counter'));
      expect(
        find.text('Everyone who can write in Staff room can count.'),
        findsOneWidget,
      );
      await tester.enterText(field('Name'), 'Eggs');
      await tester.pump();
      await tapOn(tester, button('Add'));
      expect(it.api.log, contains('add counter Eggs 0 in room'));
      expect(find.text('New counter'), findsNothing);
    });

    testDesktop('nobody adds one who may not write', (tester) async {
      hold(_reader);
      await join(tester);
      await tapOn(tester, find.text('Activities'));
      expect(find.text('Dice and turns'), findsOneWidget);
      expect(find.text('Counter'), findsNothing);
    });

    testDesktop('the channel has the list too', (tester) async {
      await join(tester);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(rowOf('Deaths'), findsOneWidget);
      // Pins are only in text channels.
      expect(find.text('Pins'), findsNothing);
    });

    testDesktop('the list stays open when the last one goes', (tester) async {
      await join(tester);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(rowOf('Wins'), findsOneWidget);
      await tell(tester, const []);
      expect(tester.takeException(), isNull);
      expect(button('New counter'), findsOneWidget);
      // Closed, there is nothing left to open.
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(button('New counter'), findsNothing);
      expect(find.byTooltip('Kept here'), findsNothing);
    });

    testDesktop('streamer mode hides an invite in a name', (tester) async {
      final handle = tester.ensureSemantics();
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      it.api.counterLists['room'] = const [invite];
      await join(tester);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(rowOf('Join (invite hidden)'), findsOneWidget);
      expect(find.textContaining('null9.example'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('null9.example')), findsNothing);
      expect(
        find.byTooltip('One more: Join null9.example#abc123'),
        findsNothing,
      );
      await openMenu(tester, 'Join (invite hidden)');
      await tapOn(tester, find.text('Remove…'));
      expect(find.text('Remove Join (invite hidden)?'), findsOneWidget);
      await tapOn(tester, button('Keep it'));
      // Typing in a number leaves the hidden name as it is.
      await openMenu(tester, 'Join (invite hidden)');
      await tapOn(tester, find.text('Change the name or number…'));
      expect(find.textContaining('null9.example'), findsNothing);
      await tester.enterText(field('Number'), '9');
      await tester.pump();
      await tapOn(tester, button('Save'));
      expect(it.api.log.last, allOf(contains('9'), isNot(contains('hidden'))));
      await openMenu(tester, 'Join (invite hidden)');
      await tapOn(tester, find.text('Change the name or number…'));
      await tapOn(tester, find.text('Show anyway'));
      expect(find.text('Join null9.example#abc123'), findsOneWidget);
      handle.dispose();
    });

    testDesktop('the menu of a sign stays open', (tester) async {
      await join(tester);
      await tapOn(tester, find.text('Deaths'));
      await openMenu(tester, 'Deaths');
      await tapOn(tester, find.text('Remove…'));
      expect(find.text('Remove Deaths?'), findsOneWidget);
    });

    testWidgets('on a phone it opens above the call panel', (tester) async {
      await join(tester, size: phone);
      await tapOn(tester, find.text('Deaths'));
      expect(rowOf('Deaths'), findsOneWidget);
      expect(find.text('Hotkeys…'), findsNothing);
      expect(find.text('Text file for OBS…'), findsNothing);
      expect(find.text('Leave').hitTestable(), findsOneWidget);
      await tapOn(tester, find.text('Remove…'));
      expect(find.text('Remove Deaths?'), findsOneWidget);
    });
  });

  group('in a text channel', () {
    testDesktop('they are a tab of what is kept here', (tester) async {
      await openList(tester);
      expect(find.text('Deaths'), findsOneWidget);
      expect(find.text('Last: Mako'), findsOneWidget);
      expect(find.text('Last: someone who left'), findsOneWidget);
      expect(
        find.text(
          'Everyone who can write in netcode can count. The server keeps the '
          'name, the number and who changed it last.',
        ),
        findsOneWidget,
      );
      await tapOn(tester, inRow('Wins', find.byTooltip('One more: Wins')));
      expect(it.api.log, contains('count w more'));
    });

    testDesktop('there is no tab without one', (tester) async {
      it.api.counterLists['netcode'] = const [];
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(find.text('Counters'), findsNothing);
      // Someone else adds the first one.
      await tell(tester, [deaths], channel: 'netcode');
      expect(find.text('Counters'), findsOneWidget);
    });

    testDesktop('the last one may go while the list is open', (tester) async {
      await openList(tester);
      await tell(tester, const [], channel: 'netcode');
      expect(find.text('Nothing is counted yet'), findsOneWidget);
      expect(
        find.text('Deaths, wins, or how often Dax gets lost.'),
        findsOneWidget,
      );
      expect(button('New counter'), findsOneWidget);
    });

    testDesktop('a reader of an empty list learns who can add', (tester) async {
      hold(_reader);
      await openList(tester);
      await tell(tester, const [], channel: 'netcode');
      expect(
        find.text('People who can write here can add a counter.'),
        findsOneWidget,
      );
      expect(find.text('New counter'), findsNothing);
    });

    testDesktop('a new one shows its list', (tester) async {
      it.api.counterLists['netcode'] = const [];
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Add something'));
      await tapOn(tester, find.text('Add a counter'));
      await tester.enterText(field('Name'), ' Eggs ');
      await tester.enterText(field('Starts at'), '5');
      await tester.pump();
      await tapOn(tester, button('Add'));
      expect(it.api.log, contains('add counter Eggs 5 in netcode'));
      await tell(tester, [
        const Counter(id: 'e', name: 'Eggs', number: 5, changedBy: 'ann'),
      ], channel: 'netcode');
      await tapOn(tester, find.text('Show'));
      expect(rowOf('Eggs'), findsOneWidget);
    });

    testDesktop('it needs a name and a number', (tester) async {
      await openList(tester);
      await tapOn(tester, button('New counter'));
      expect(isEnabled(tester, 'Add'), isFalse);
      await tester.enterText(field('Name'), '  ');
      await tester.pump();
      expect(isEnabled(tester, 'Add'), isFalse);
      await tester.enterText(field('Name'), '😀' * 41);
      await tester.pump();
      expect(find.text('😀' * 41), findsNothing);
      await tester.enterText(field('Name'), '😀' * 40);
      await tester.pump();
      expect(isEnabled(tester, 'Add'), isTrue);
      await tester.enterText(field('Starts at'), '');
      await tester.pump();
      expect(isEnabled(tester, 'Add'), isFalse);
      await tester.enterText(field('Starts at'), '12a3456');
      await tester.pump();
      expect(find.text('123456'), findsOneWidget);
    });

    testDesktop('a problem stays in the window', (tester) async {
      await openList(tester);
      await tapOn(tester, button('New counter'));
      await tester.enterText(field('Name'), 'Eggs');
      await tester.pump();
      it.api.failure = const ApiException(ApiProblem.conflict, 'No.');
      await tapOn(tester, button('Add'));
      expect(find.textContaining('20 counters is the most.'), findsOneWidget);
      expect(button('Add'), findsOneWidget);
    });

    testDesktop('20 are the most', (tester) async {
      it.api.counterLists['netcode'] = [
        for (var i = 1; i <= 20; i++) Counter(id: '$i', name: 'C$i', number: i),
      ];
      await openList(tester);
      expect(isEnabled(tester, 'New counter'), isFalse);
      expect(
        find.text(
          '20 counters is the most. Someone who may manage messages can '
          'remove one.',
        ),
        findsOneWidget,
      );
    });

    testDesktop('it goes from 0 to 999,999', (tester) async {
      it.api.counterLists['netcode'] = const [
        Counter(id: 'd', name: 'Deaths', number: 0),
        Counter(id: 'w', name: 'Wins', number: 999999),
      ];
      await openList(tester);
      expect(isOn(tester, find.byTooltip('One less: Deaths')), isFalse);
      expect(isOn(tester, find.byTooltip('One more: Deaths')), isTrue);
      expect(isOn(tester, find.byTooltip('One less: Wins')), isTrue);
      expect(isOn(tester, find.byTooltip('One more: Wins')), isFalse);
    });

    testDesktop('an undo that came too late says who counted', (tester) async {
      it.api.counterLists['netcode'] = [numbered(48)];
      await openList(tester);
      it.api.failure = const ApiException(ApiProblem.conflict, 'No.');
      await tapOn(tester, find.text('Undo'));
      it.api.failure = null;
      await tell(tester, [numbered(49, by: 'mako')], channel: 'netcode');
      expect(find.text('Mako counted since. Not undone'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('Last: Mako'), findsOneWidget);
    });

    testDesktop('two presses that fail leave nothing behind', (tester) async {
      await openList(tester);
      it.api.failure = ApiException.offline;
      final more = find.byTooltip('One more: Deaths');
      await tester.tap(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      it.api.failure = null;
      await tapOn(tester, find.byTooltip('Kept here'));
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    });

    testDesktop('without a connection nothing is counted', (tester) async {
      await openList(tester);
      it.live
        ..failure = Exception()
        ..drop();
      await tester.pump();
      await tester.pump();
      expect(find.text('No connection. Last known number'), findsNWidgets(2));
      expect(find.byTooltip('One more: Deaths'), findsNothing);
      it.live.failure = null;
      await tester.pumpWidget(const SizedBox());
    });

    testDesktop('the menu has only what someone may do', (tester) async {
      hold(_writer);
      await openList(tester);
      await openMenu(tester, 'Deaths');
      expect(find.text('Text file for OBS…'), findsOneWidget);
      expect(find.text('Show on my stream…'), findsNothing);
      expect(find.text('Change the name or number…'), findsNothing);
      expect(find.text('Remove…'), findsNothing);
    });

    testDesktop('a moderator changes one', (tester) async {
      await openList(tester);
      await openMenu(tester, 'Deaths');
      await tapOn(tester, find.text('Change the name or number…'));
      // Only what was changed is sent, because others count meanwhile.
      expect(isEnabled(tester, 'Save'), isFalse);
      await tester.enterText(field('Number'), '50');
      await tester.pump();
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('change counter d null 50'));

      await openMenu(tester, 'Deaths');
      await tapOn(tester, find.text('Change the name or number…'));
      await tester.enterText(field('Name'), 'Falls');
      await tester.pump();
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('change counter d Falls null'));
    });

    testDesktop('removing asks first', (tester) async {
      await openList(tester);
      await openMenu(tester, 'Deaths');
      await tapOn(tester, find.text('Remove…'));
      expect(
        find.text(
          "It stands at 47. Everyone loses it, and it can't be brought back.",
        ),
        findsOneWidget,
      );
      await tapOn(tester, button('Keep it'));
      expect(it.api.log, isNot(contains('remove counter d')));
      await openMenu(tester, 'Deaths');
      await tapOn(tester, find.text('Remove…'));
      await tapOn(tester, button('Remove'));
      expect(it.api.log, contains('remove counter d'));
      expect(find.text('Remove Deaths?'), findsNothing);
    });

    testDesktop('a screen reader hears the own number only', (tester) async {
      final handle = tester.ensureSemantics();
      await openList(tester);
      expect(
        find.bySemanticsLabel('Deaths, 47, last changed by Mako'),
        findsOneWidget,
      );
      tester.takeAnnouncements();
      await tell(tester, [numbered(48, by: 'mako'), wins], channel: 'netcode');
      expect(tester.takeAnnouncements(), isEmpty);
      await tapOn(tester, find.byTooltip('One more: Deaths'));
      await tell(tester, [numbered(49), wins], channel: 'netcode');
      expect(tester.takeAnnouncements().map((one) => one.message), ['49']);
      handle.dispose();
    });

    testWidgets('on a phone the list fills the page', (tester) async {
      await openList(tester, size: phone);
      expect(rowOf('Deaths'), findsOneWidget);
      expect(button('New counter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('in the command line', () {
    setUp(() {
      it
        ..watcher = FakeWatcher()
        ..settings.interface = commandLineInterface.id;
    });

    testDesktop('/count counts', (tester) async {
      await it.open(tester);
      await run(tester, '/count deaths');
      expect(it.api.log, contains('count d more'));
    });

    testDesktop('/count keeps an invite in a name off a stream', (
      tester,
    ) async {
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      it.api.counterLists['netcode'] = const [invite];
      await it.open(tester);
      await tester.enterText(find.byType(EditableText).first, '/count ');
      await tester.pumpAndSettle();
      expect(find.textContaining('null9.example'), findsNothing);
      expect(
        find.textContaining('(invite hidden)', findRichText: true),
        findsOneWidget,
      );
    });

    testDesktop('/count says so when it has no connection', (tester) async {
      await it.open(tester);
      it.live
        ..failure = Exception()
        ..drop();
      await tester.pump();
      await tester.pump();
      await run(tester, '/count deaths');
      expect(
        find.textContaining('There is no connection, so nothing was counted.'),
        findsOneWidget,
      );
      expect(it.api.log, isNot(contains('count d more')));
      it.live.failure = null;
      await tester.pumpWidget(const SizedBox());
    });

    testDesktop('/counters opens the list', (tester) async {
      await it.open(tester);
      await run(tester, '/counters');
      await tester.pumpAndSettle();
      expect(rowOf('Wins'), findsOneWidget);
    });
  });
}
