import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp()
      ..api.serverList = [
        serverWith(ownerId: 'zed', held: {'view_channel', 'poke'}),
      ];
  });

  Finder row(String name) => find.descendant(
    of: find.byType(PeopleSidebar),
    matching: find.text(name),
  );

  Future<void> openMenu(WidgetTester tester, String name) async {
    await tester.tap(row(name), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    it.presence(['ann', 'tess']);
    await tester.pumpAndSettle();
    it.api.log.clear();
  }

  Future<void> hear(
    WidgetTester tester, {
    String from = 'tess',
    String name = 'Tess',
    String message = '',
  }) async {
    it.live.push({
      'type': 'poke',
      'server_id': 's1',
      'user_id': from,
      'user_name': name,
      'username': from,
      'message': message,
    });
    await tester.pumpAndSettle();
  }

  group('poking someone', () {
    testDesktop('works from the list of people, with a message', (
      tester,
    ) async {
      await open(tester);
      await openMenu(tester, 'Tess');
      await tapOn(tester, find.text('Poke'));
      expect(find.text('Poke Tess'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Message, if you want to add one'),
        ' Raid time ',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(it.api.log, ['poke s1 tess Raid time']);
      expect(find.text('Poke Tess'), findsNothing);
    });

    testDesktop('works from their profile', (tester) async {
      await open(tester);
      await tapOn(tester, row('Tess'));
      await tapOn(tester, button('Poke'));
      await tapOn(tester, button('Poke').last);
      expect(it.api.log, contains('poke s1 tess '));
    });

    testDesktop('is only offered for others who are online', (tester) async {
      await open(tester);
      for (final name in ['Ann (you)', 'Vee']) {
        await openMenu(tester, name);
        expect(find.text('Poke'), findsNothing);
      }
    });

    testDesktop('is not offered without the permission', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'zed', held: {'view_channel'}),
      ];
      await open(tester);
      await openMenu(tester, 'Tess');
      expect(find.text('Poke'), findsNothing);
    });

    testDesktop('says why it did not work', (tester) async {
      await open(tester);
      await openMenu(tester, 'Tess');
      await tapOn(tester, find.text('Poke'));
      it.api.failure = const ApiException(
        ApiProblem.refused,
        'They have turned pokes off.',
      );
      await tapOn(tester, button('Poke'));
      expect(find.text('They have turned pokes off.'), findsOneWidget);
    });
  });

  group('being poked', () {
    testDesktop('opens a window that stays until it is closed', (tester) async {
      await open(tester);
      await hear(tester, message: 'Raid time');
      expect(find.text('Tess poked you'), findsOneWidget);
      expect(find.text('Raid time'), findsOneWidget);
      // A click beside it was meant for something else.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('Tess poked you'), findsOneWidget);
      await tapOn(tester, button('Close'));
      expect(find.text('Tess poked you'), findsNothing);
      // What was closed does not come back.
      await hear(tester, message: 'Now');
      expect(find.text('Raid time'), findsNothing);
      expect(find.text('Now'), findsOneWidget);
    });

    testDesktop('puts everyone in one window', (tester) async {
      await open(tester);
      await hear(tester, message: 'one');
      await hear(tester, message: 'two');
      expect(find.textContaining('2 times, last at'), findsOneWidget);
      await hear(tester, from: 'mako', name: 'Mako');
      expect(find.text('2 people poked you'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      for (var i = 0; i < 9; i++) {
        await hear(tester, message: 'more $i');
      }
      expect(find.text('two'), findsNothing);
      expect(find.text('more 8'), findsOneWidget);
    });

    testDesktop('shows who it is when the name is that of someone else', (
      tester,
    ) async {
      await open(tester);
      await hear(tester);
      expect(find.text('@tess'), findsNothing);
      await hear(tester, from: 'mako', name: 'Tess');
      expect(find.text('@mako'), findsOneWidget);
    });

    testDesktop('lets the person poke back', (tester) async {
      await open(tester);
      await hear(tester);
      await tapOn(tester, button('Poke back'));
      await tapOn(tester, button('Poke'));
      expect(it.api.log, ['poke s1 tess ']);
      expect(find.text('Tess poked you'), findsNothing);
    });

    testDesktop('can be blocked, and allowed again', (tester) async {
      await open(tester);
      await hear(tester);
      await tapOn(tester, button('Block pokes and whispers'));
      expect(it.api.log, ['whispers blocked tess true']);
      expect(find.textContaining("Tess can't poke you"), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      // One that was on its way already.
      await hear(tester);
      expect(find.byType(AlertDialog), findsNothing);
      await openMenu(tester, 'Tess');
      await tapOn(tester, find.text('Unblock pokes and whispers'));
      expect(it.api.log.last, 'whispers blocked tess false');
      await hear(tester);
      expect(find.text('Tess poked you'), findsOneWidget);
    });

    testDesktop('says so when the server did not save a block', (tester) async {
      await open(tester);
      await hear(tester);
      it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await tapOn(tester, button('Block pokes and whispers'));
      expect(find.textContaining('Only this device keeps to'), findsOneWidget);
      expect(find.textContaining("can't poke you"), findsNothing);
    });

    testDesktop('waits until streamer mode is off', (tester) async {
      Future<void> use(StreamerModeUse use) async {
        StreamerMode.setUse(it.settings, use);
        await tester.pumpAndSettle();
      }

      await open(tester);
      await hear(tester, message: 'before');
      await use(StreamerModeUse.always);
      expect(find.byType(AlertDialog), findsNothing);
      await hear(tester, message: 'during');
      expect(find.byType(AlertDialog), findsNothing);

      await use(StreamerModeUse.never);
      expect(find.text('Tess poked you'), findsOneWidget);
      expect(find.text('before'), findsOneWidget);
      expect(find.text('during'), findsOneWidget);
      await tapOn(tester, button('Close'));

      // What was closed does not come back.
      await use(StreamerModeUse.always);
      await use(StreamerModeUse.never);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testDesktop('can be answered while streamer mode turns on', (tester) async {
      await open(tester);
      await hear(tester);
      await tapOn(tester, button('Poke back'));
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      await tapOn(tester, button('Poke'));
      expect(it.api.log, ['poke s1 tess ']);
      StreamerMode.setUse(it.settings, StreamerModeUse.never);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('fits on a phone in large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: phone);
      await hear(tester, message: 'W' * 100);
      expect(find.text('Tess poked you'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
