import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/interfaces/arcade/arcade_interface.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/screens/voice_view.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/tabletop/dice.dart';
import 'package:null9/tabletop/roll_card.dart';
import 'package:null9/tabletop/table_panel.dart';
import 'package:null9/tabletop/turns.dart';

import '../permissions/open_app.dart';
import 'table_parts.dart';

const _tess = Turn(id: 'a', name: 'Tess', userId: 'tess');
const _ann = Turn(id: 'b', name: 'Ann', userId: 'ann');
const _troll = Turn(id: 'c', name: 'Cave troll');
const _list = TurnList(
  revision: 5,
  round: 2,
  currentId: 'a',
  turns: [_tess, _ann, _troll],
);

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
  });

  final panel = find.byType(TablePanel);
  Finder inPanel(String text) =>
      find.descendant(of: panel, matching: find.text(text));
  final dice = find.descendant(of: panel, matching: find.byType(TextField));

  Future<void> join(
    WidgetTester tester, {
    Size size = desktop,
    List<String> others = const ['tess', 'mako'],
  }) async {
    await it.open(tester, size: size);
    await it.session.joinCall(it.session.channelHere('room')!);
    it.session.selectChannel('room');
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', ...others],
      'calls': {
        'room': {
          for (final id in ['ann', ...others]) id: <String, Object>{},
        },
      },
    });
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    await tapOn(tester, button('Activities'));
    await tapOn(tester, find.text('Dice and turns'));
  }

  Future<void> hearTable(
    WidgetTester tester, {
    String? master,
    TurnList turns = const TurnList(),
  }) async {
    it.live.push({
      'type': 'table_changed',
      'channel_id': 'room',
      'game_master': master,
      ...turns.toJson(),
    });
    await tester.pumpAndSettle();
  }

  Future<void> hearRoll(WidgetTester tester, DiceRoll roll) async {
    it.live.push({
      'type': 'dice_rolled',
      'channel_id': 'room',
      'roll': rollJson(roll),
    });
    await tester.pumpAndSettle();
  }

  void lacks(Set<String> gone) => it.api.serverList = [
    serverWith(
      ownerId: 'zed',
      held: all.difference({'administrator', ...gone}),
    ),
  ];

  group('"Dice and turns"', () {
    testDesktop('opens beside the call, and closes again', (tester) async {
      await join(tester);
      expect(panel, findsNothing);
      await open(tester);
      expect(panel, findsOneWidget);
      expect(find.byType(VoiceView), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close dice and turns'));
      expect(panel, findsNothing);
    });

    testDesktop('is not there without the switch for later', (tester) async {
      it.settings.triesLater = false;
      await join(tester);
      expect(find.text('Activities'), findsNothing);
      it.settings.triesLater = true;
      await tester.pumpAndSettle();
      expect(find.text('Activities'), findsOneWidget);
    });

    testDesktop('takes the place of the call in a narrow window', (
      tester,
    ) async {
      await join(tester, size: const Size(900, 700));
      await open(tester);
      expect(panel, findsOneWidget);
      expect(find.byType(VoiceView), findsNothing);
      await tapOn(tester, find.byTooltip('Close dice and turns'));
      expect(find.byType(VoiceView), findsOneWidget);
    });

    testDesktop('goes for a thread and for what is kept in a channel', (
      tester,
    ) async {
      it.settings.triesNext = true;
      it.api.serverList = [serverWith(hasPins: true)];
      await join(tester);
      it.session.selectChannel('netcode');
      await tester.pumpAndSettle();
      await it.session.timeline!.send('Hello');
      await tester.pumpAndSettle();
      it.session.selectChannel('room');
      await tester.pumpAndSettle();
      for (final (what, close) in [
        (
          () => tapOn(tester, find.byTooltip('Kept here')),
          () => tapOn(tester, find.byTooltip('Close what is kept here')),
        ),
        (
          () async =>
              it.session.openThread(it.session.timeline!.messages.single),
          () async => it.session.closeThread(),
        ),
      ]) {
        it.session.selectChannel('room');
        await tester.pumpAndSettle();
        await open(tester);
        it.session.selectChannel('netcode');
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        await what();
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        await close();
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
      }
    });

    testDesktop('goes for another channel, and for the call itself', (
      tester,
    ) async {
      await join(tester, size: const Size(900, 700));
      for (final place in ['netcode', 'In Staff room']) {
        it.session.selectChannel('room');
        await tester.pumpAndSettle();
        await open(tester);
        expect(panel, findsOneWidget);
        await tapOn(tester, find.text(place));
        expect(panel, findsNothing, reason: place);
      }
      expect(find.byType(VoiceView), findsOneWidget);
    });

    testDesktop('goes when the call ends', (tester) async {
      await join(tester);
      await open(tester);
      await it.session.leaveCall();
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
    });

    testDesktop('says what there is before anyone did anything', (
      tester,
    ) async {
      await join(tester);
      await open(tester);
      expect(
        inPanel(
          'Nobody has rolled yet. Everyone in Staff room sees what falls.',
        ),
        findsOneWidget,
      );
      expect(inPanel('Nobody is the game master'), findsOneWidget);
      expect(inPanel('Everyone here'), findsOneWidget);
    });
  });

  group('rolling', () {
    testDesktop('works with Enter, and what was typed stays', (tester) async {
      await join(tester);
      await open(tester);
      it.api.nextRoll = rollOf(
        '2d6+3',
        [5, 6],
        total: 14,
        by: 'ann',
        whatFor: 'climbing',
      );
      await tester.enterText(dice, '2d6+3 climbing');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(it.api.log.last, 'roll room 2d6+3 climbing');
      expect(find.text('2d6+3 climbing'), findsOneWidget);
      expect(inPanel('14'), findsOneWidget);
      expect(inPanel('+ 3'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Ann rolled 14 for climbing. 2d6+3: 5 and 6, plus 3',
        ),
        findsOneWidget,
      );
    });

    testDesktop('starts from the buttons with dice', (tester) async {
      await join(tester);
      await open(tester);
      await tapOn(tester, inPanel('d6'));
      await tapOn(tester, inPanel('d6'));
      await tapOn(tester, inPanel('d20'));
      expect(tester.widget<TextField>(dice).controller!.text, '2d6+1d20');
      it.api.nextRoll = rollOf('2d6+1d20', [5, 6], total: 14, by: 'ann');
      await tapOn(tester, button('Roll'));
      expect(it.api.log.last, 'roll room 2d6+1d20');
    });

    testDesktop('says why it did not work, until something is typed', (
      tester,
    ) async {
      await join(tester);
      await open(tester);
      it.api.failure = const ApiException(
        ApiProblem.refused,
        'Write dice like 2d6+3 or 1d20.',
      );
      await tester.enterText(dice, '2d6+banana');
      await tapOn(tester, button('Roll'));
      expect(inPanel('Write dice like 2d6+3 or 1d20.'), findsOneWidget);
      expect(find.text('2d6+banana'), findsOneWidget);
      await tester.enterText(dice, '2d6');
      await tester.pumpAndSettle();
      expect(inPanel('Write dice like 2d6+3 or 1d20.'), findsNothing);
    });

    testDesktop('is not offered to someone who may not write', (tester) async {
      lacks({'send_messages'});
      await join(tester);
      await open(tester);
      expect(inPanel('You can watch, but not roll here.'), findsOneWidget);
      expect(dice, findsNothing);
      expect(inPanel('Be the game master'), findsNothing);
      expect(inPanel('Everyone here'), findsNothing);
    });

    testDesktop('waits while the connection is lost', (tester) async {
      await join(tester);
      await open(tester);
      await tester.enterText(dice, '2d6');
      it.live.failure = ApiException.offline;
      it.live.drop();
      await tester.pumpAndSettle();
      expect(
        inPanel('Reconnecting. You can roll again in a moment.'),
        findsOneWidget,
      );
      expect(dice, findsNothing);
      it.live.failure = null;
      it.session.tryNow();
      await tester.pumpAndSettle();
      it.live.ready({'s1': 100});
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(dice).controller!.text, '2d6');
    });
  });

  group('a roll', () {
    testDesktop('of many dice shows only the total until someone asks', (
      tester,
    ) async {
      await join(tester);
      await open(tester);
      await hearRoll(
        tester,
        rollOf('40d6', [for (var n = 0; n < 40; n++) 4], total: 160),
      );
      expect(inPanel('160'), findsOneWidget);
      expect(find.byType(DieFace), findsNothing);
      await tapOn(tester, inPanel('Show all 40'));
      expect(find.byType(DieFace), findsNWidgets(40));
    });

    testDesktop('that is hidden says so', (tester) async {
      await join(tester);
      await open(tester);
      expect(inPanel('Only I see it'), findsNothing);
      await hearTable(tester, master: 'ann');
      it.api.nextRoll = rollOf(
        '1d20',
        [3],
        sides: 20,
        total: 3,
        by: 'ann',
        isHidden: true,
      );
      await tapOn(tester, inPanel('Only I see it'));
      await tester.enterText(dice, '1d20');
      await tapOn(tester, button('Roll'));
      expect(it.api.log.last, 'roll room 1d20 hidden');
      expect(inPanel('Only you see this'), findsOneWidget);
    });
  });

  group('the game master', () {
    testDesktop('is anyone who asks, and can stop', (tester) async {
      await join(tester);
      await open(tester);
      await tapOn(tester, button('Be the game master'));
      expect(it.api.log.last, 'game master room true');
      await hearTable(tester, master: 'ann');
      expect(inPanel('You are the game master'), findsOneWidget);
      await tapOn(tester, button('Step down'));
      expect(it.api.log.last, 'game master room false');
    });

    testDesktop('is asked first if hidden rolls would go', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, master: 'ann');
      await hearRoll(
        tester,
        rollOf('1d6', [3], total: 3, by: 'ann', isHidden: true),
      );
      it.api.log.clear();
      await tapOn(tester, button('Step down'));
      expect(it.api.log, isEmpty);
      await tapOn(tester, button('Step down').last);
      expect(it.api.log, ['game master room false']);
    });

    testDesktop('is named to everyone, also while away', (tester) async {
      lacks({'move_members'});
      await join(tester, others: ['tess']);
      await open(tester);
      await hearTable(tester, master: 'tess', turns: _list);
      expect(inPanel('Tess is the game master'), findsOneWidget);
      expect(inPanel('Be the game master'), findsNothing);
      await hearTable(tester, master: 'mako', turns: _list);
      expect(
        inPanel('Mako is the game master, and not here now'),
        findsOneWidget,
      );
      expect(inPanel('Tess can press "Done".'), findsOneWidget);
      expect(inPanel('End it'), findsNothing);
    });

    testDesktop('can be ended by whoever may move people', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, master: 'mako');
      await tapOn(tester, button('End it'));
      expect(it.api.log.last, 'game master room false');
    });
  });

  group('turns', () {
    testDesktop('start with everyone in the call', (tester) async {
      await join(tester);
      await open(tester);
      await tapOn(tester, button('Everyone here'));
      expect(it.api.log.last, 'turns room 0 Ann, Tess, Mako');
    });

    testDesktop('leave out guests, who see neither dice nor turns', (
      tester,
    ) async {
      await join(tester);
      it.live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': ['ann', 'tess', 'mako'],
        'calls': {
          'room': {
            for (final id in ['ann', 'tess', 'mako', 'gus'])
              id: <String, Object?>{},
          },
        },
        'guests': {
          'room': {
            'gus': {
              'name': 'Gus',
              'guest_of': 'ann',
              'may_speak': true,
              'expires_at': '2030-12-30T22:20:00Z',
            },
          },
        },
      });
      await tester.pumpAndSettle();
      expect(it.session.nameOf('gus'), 'Gus');
      await open(tester);
      await tapOn(tester, button('Everyone here'));
      expect(it.api.log.last, 'turns room 0 Ann, Tess, Mako');
    });

    testDesktop('name the round, who has it, and go on', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, turns: _list);
      expect(inPanel('Turns, round 2'), findsOneWidget);
      expect(inPanel('Now'), findsOneWidget);
      expect(inPanel('Ann (you)'), findsOneWidget);
      await tapOn(tester, button('Next'));
      expect(it.api.log.last, 'next room 5');
    });

    testDesktop('are kept by the game master alone', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, master: 'mako', turns: _list);
      expect(inPanel('Next'), findsNothing);
      expect(inPanel('Add'), findsNothing);
      expect(find.byTooltip('Take Tess out'), findsNothing);
      expect(find.byTooltip('More for turns'), findsNothing);
      // One's own turn can always be ended.
      await hearTable(tester, master: 'mako', turns: _list.at('b'));
      await tapOn(tester, button('Done').first);
      expect(it.api.log.last, 'next room 5');
    });

    testDesktop('lose one entry with its cross', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, turns: _list);
      await tapOn(tester, find.byTooltip('Take Cave troll out'));
      expect(it.api.log.last, 'turns room 5 Tess*, Ann');
    });

    testDesktop('take a person or any name', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, turns: _list);
      await tapOn(tester, button('Add'));
      expect(find.widgetWithText(MenuItemButton, 'Tess'), findsNothing);
      await tapOn(tester, find.widgetWithText(MenuItemButton, 'Mako'));
      expect(it.api.log.last, 'turns room 5 Tess*, Ann, Cave troll, Mako');
      await tapOn(tester, button('Add'));
      await tapOn(tester, find.text('Someone else…'));
      await tester.enterText(field('Name'), 'Goblin');
      await tapOn(tester, button('Add').last);
      expect(
        it.api.log.last,
        'turns room 6 Tess*, Ann, Cave troll, Mako, Goblin',
      );
    });

    testDesktop('move with Alt and the arrow keys', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, turns: _list);
      Focus.of(tester.element(inPanel('Cave troll'))).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(it.api.log.last, 'turns room 5 Tess*, Cave troll, Ann');
    });

    testDesktop('move by dragging', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, turns: _list);
      final handle = find.byIcon(Icons.drag_indicator).first;
      final drag = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 200));
      for (var n = 0; n < 10; n++) {
        await drag.moveBy(const Offset(0, 15));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(it.api.log.last, 'turns room 5 Ann, Cave troll, Tess*');
    });

    testDesktop('go back, start again and end from the menu', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, turns: _list);
      Future<void> pick(String what) async {
        await tapOn(tester, find.byTooltip('More for turns'));
        await tapOn(tester, find.text(what));
      }

      await pick('Go back one');
      expect(it.api.log.last, 'turns room 5 Tess, Ann, Cave troll*');
      await pick('Start again at round 1');
      expect(it.api.log.last, 'turns room 6 Tess*, Ann, Cave troll');
      await pick('Clear the list…');
      await tapOn(tester, button('Clear the list'));
      expect(it.api.log.last, 'turns room 7 ');
    });

    testDesktop('say it if someone was faster', (tester) async {
      await join(tester);
      await open(tester);
      await hearTable(tester, turns: _list);
      it.api
        ..turnsClash = true
        ..tableNow = (gameMaster: null, turns: _list.at('b'), rolls: const []);
      await tapOn(tester, find.byTooltip('Take Cave troll out'));
      expect(find.textContaining('just changed the turns'), findsOneWidget);
    });
  });

  group('without the panel', () {
    testDesktop('the call says whose turn it is, and opens the panel', (
      tester,
    ) async {
      await join(tester);
      await hearTable(tester, turns: _list);
      expect(find.text("Tess's turn"), findsOneWidget);
      expect(find.text('then you'), findsOneWidget);
      await tapOn(tester, find.text("Tess's turn"));
      expect(panel, findsOneWidget);
    });

    testDesktop('one\'s own turn can be ended from every page', (tester) async {
      await join(tester);
      await hearTable(tester, master: 'mako', turns: _list.at('b'));
      it.session.selectChannel('netcode');
      await tester.pumpAndSettle();
      expect(find.text('It is your turn'), findsOneWidget);
      expect(find.text('then Cave troll'), findsOneWidget);
      await tapOn(tester, button('Done'));
      expect(it.api.log.last, 'next room 5');
    });

    testDesktop('a roll stays for some seconds, three at most', (tester) async {
      await join(tester);
      for (var n = 1; n <= 4; n++) {
        await hearRoll(tester, rollOf('${n}d6', [n], total: 100 + n));
      }
      expect(find.text('101'), findsNothing);
      expect(find.text('104'), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
      await tester.pumpAndSettle();
      expect(find.text('104'), findsNothing);
    });

    testDesktop('nothing falls twice while the panel is open', (tester) async {
      await join(tester);
      await open(tester);
      await hearRoll(tester, rollOf('1d6', [3], total: 103));
      expect(find.text('103'), findsOneWidget);
    });

    testDesktop('a hidden roll does not fall over a shared screen', (
      tester,
    ) async {
      await join(tester);
      await it.calls.startShare(
        const ShareSource(id: '0', name: 'Screen 1', kind: ShareKind.screen),
        frameRate: 30,
      );
      await tester.pumpAndSettle();
      await hearRoll(
        tester,
        rollOf('1d6', [3], total: 103, by: 'ann', isHidden: true),
      );
      expect(find.text('103'), findsNothing);
      await hearRoll(tester, rollOf('2d6', [3], total: 104));
      expect(find.text('104'), findsOneWidget);
    });
  });

  testDesktop('the page of the call stays the same one beside it', (
    tester,
  ) async {
    await join(tester);
    Element page() => tester.element(find.byType(VoiceView));
    final before = page();
    await open(tester);
    expect(page(), same(before));
    await tapOn(tester, find.byTooltip('Close dice and turns'));
    expect(page(), same(before));
  });

  testWidgets('can be opened while someone has a camera on', (tester) async {
    await join(tester);
    it.calls.cameras.all = [
      const CallCamera(personId: 'me', isMine: true, sign: CameraSign.shown),
    ];
    await tester.pumpAndSettle();
    await open(tester);
    expect(panel, findsOneWidget);
  });

  group('on a phone', () {
    testWidgets('the activities leave the buttons of the call in reach', (
      tester,
    ) async {
      await join(tester, size: phone);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Activities'));
      expect(find.text('Dice and turns'), findsOneWidget);
      await tapOn(tester, find.text('Leave'));
      expect(it.session.callChannel, isNull);
      expect(find.text('Dice and turns'), findsNothing);
    });

    Future<void> openOnPhone(WidgetTester tester) async {
      await join(tester, size: phone);
      await tapOn(tester, find.text('In Staff room'));
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Activities'));
      await tapOn(tester, find.text('Dice and turns'));
    }

    testWidgets('opens with one thumb, and says whose turn it is', (
      tester,
    ) async {
      it.settings.callThumb = CallThumb.right;
      await openOnPhone(tester);
      expect(panel, findsOneWidget);
      await hearTable(tester, turns: _list.at('b'));
      expect(find.text('It is your turn'), findsOneWidget);
    });

    testWidgets('a window over the call says whose turn it is', (tester) async {
      await join(tester, size: phone);
      await hearTable(tester, turns: _list.at('b'));
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Sleep timer…'));
      await tapOn(tester, find.text('Done').last);
      expect(it.api.log.last, 'next room 5');
    });

    testWidgets('has a page with two tabs, and remembers the last', (
      tester,
    ) async {
      await openOnPhone(tester);
      expect(panel, findsOneWidget);
      expect(dice, findsOneWidget);
      expect(inPanel('Everyone here'), findsNothing);
      // The call stays in reach.
      expect(find.text('Leave'), findsOneWidget);
      await tapOn(tester, inPanel('Turns'));
      expect(dice, findsNothing);
      expect(inPanel('Everyone here'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Back'));
      expect(panel, findsNothing);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Activities'));
      await tapOn(tester, find.text('Dice and turns'));
      expect(inPanel('Everyone here'), findsOneWidget);
    });

    testWidgets('keeps its buttons on screen with a long list', (tester) async {
      await openOnPhone(tester);
      await tapOn(tester, inPanel('Turns'));
      await hearTable(
        tester,
        turns: TurnList(
          turns: [
            for (var n = 0; n < 50; n++) Turn(id: '$n', name: 'Goblin $n'),
          ],
        ),
      );
      final next = tester.getRect(button('Next'));
      expect(next.bottom, lessThan(phone.height));
      expect(tester.takeException(), isNull);
    });
  });

  group('in the arcade hall', () {
    setUpAll(
      () => Future.wait([for (final font in SceneFont.values) font.load()]),
    );
    setUp(() => it.settings.interface = arcadeInterface.id);

    testDesktop('the activities leave the buttons of the call in reach', (
      tester,
    ) async {
      await join(tester);
      it.session.selectChannel('netcode');
      await tester.pumpAndSettle();
      await tapOn(tester, button('More'));
      await tapOn(tester, find.text('Activities'));
      expect(find.text('Dice and turns'), findsOneWidget);
      await tapOn(tester, find.text('Leave'));
      expect(it.session.callChannel, isNull);
      expect(find.text('Dice and turns'), findsNothing);
    });

    testDesktop('the call says once that it is this person\'s turn', (
      tester,
    ) async {
      await join(tester);
      await hearTable(tester, turns: _list.at('b'));
      expect(find.text('It is your turn'), findsOneWidget);
    });
  });
}
