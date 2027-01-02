import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/direct/direct_gifts.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/giveaways/giveaway.dart';
import 'package:null9/giveaways/giveaway_view.dart';
import 'package:null9/giveaways/won_key.dart';

import 'giveaway_app.dart';

/// Not a real one.
const _won = GiftedKey(
  giveawayId: 'm1',
  game: game,
  channel: 'netcode',
  key: madeUpKey,
);

bool _isOn(WidgetTester tester, String text) =>
    tester
        .widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text(text),
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
        )
        .onPressed !=
    null;

void main() {
  group('the window', () {
    Future<void> open(WidgetTester tester) async {
      await tapOn(tester, find.byTooltip('Add something'));
      await tapOn(tester, find.text('Give away a key'));
    }

    Finder field(String label) => find.descendant(
      of: find.bySemanticsLabel(label),
      matching: find.byType(TextField),
    );

    testDesktop('gives keys away, which stay covered and here', (tester) async {
      final it = await openGiveaways(tester);
      await open(tester);
      expect(_isOn(tester, 'Give it away in netcode'), isFalse);
      await tester.enterText(find.byType(TextField).at(1), game);
      await tester.pump();
      expect(_isOn(tester, 'Give it away in netcode'), isFalse);
      await tester.enterText(find.byType(TextField).at(2), madeUpKey);
      await tapOn(tester, find.text('Another key'));
      await tester.enterText(find.byType(TextField).at(3), madeUpKey);
      await tester.pump();
      expect(find.text('Two keys are the same.'), findsOneWidget);
      expect(_isOn(tester, 'Give them away in netcode'), isFalse);
      await tester.enterText(find.byType(TextField).at(3), otherKey);
      await tester.pump();
      for (final at in [2, 3]) {
        final typed = tester.widget<TextField>(find.byType(TextField).at(at));
        expect(typed.obscureText, isTrue);
        expect(typed.enableSuggestions, isFalse);
        expect(typed.enableIMEPersonalizedLearning, isFalse);
      }
      expect(find.textContaining('whoever runs it could'), findsOneWidget);
      await tapOn(tester, find.text('Give them away in netcode'));
      expect(onCard('2 keys to give away'), findsOneWidget);
      expect(onCard(game), findsOneWidget);
      expect(it.kept.keys.map((one) => one.key), [madeUpKey, otherKey]);
      expect(it.told, isNot(contains('UPKEY')));
      expect(find.textContaining('UPKEY', findRichText: true), findsNothing);
    });

    testDesktop('has a way for gifts without a key', (tester) async {
      final it = await openGiveaways(tester);
      await open(tester);
      await tester.enterText(find.byType(TextField).at(1), game);
      await tapOn(tester, find.text('I hand it over myself'));
      expect(field('Key 1'), findsNothing);
      await tapOn(tester, find.text('Give it away in netcode'));
      expect(onCard('A gift to give away'), findsOneWidget);
      expect(it.own.all, isEmpty);
      expect(it.api.posted.single.giveaway!.byHand, isTrue);
    });

    testDesktop('sends no keys without private messages', (tester) async {
      final it = await openGiveaways(
        tester,
        before: (it) => it.direct!.access = DirectAccess.notApproved,
      );
      await open(tester);
      expect(
        find.text('Set up private messages on this device first'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField).at(1), game);
      await tester.pump();
      await tapOn(tester, find.text('Give it away in netcode'));
      expect(it.api.posted.single.giveaway!.byHand, isTrue);
    });

    testDesktop('keeps what was typed when it fails', (tester) async {
      final it = await openGiveaways(tester);
      await open(tester);
      await tester.enterText(find.byType(TextField).at(1), game);
      await tester.enterText(find.byType(TextField).at(2), madeUpKey);
      await tester.pump();
      it.api.failure = const ApiException(ApiProblem.forbidden, 'Not here.');
      await tapOn(tester, find.text('Give it away in netcode'));
      it.api.failure = null;
      expect(find.text('Not here.'), findsOneWidget);
      await tapOn(tester, find.text('Give it away in netcode'));
      expect(onCard('A key to give away'), findsOneWidget);
      expect(it.kept.keys.single.key, madeUpKey);
    });

    testDesktop('is not there for a server that does not know it', (
      tester,
    ) async {
      await openGiveaways(tester, hasGiveaways: false);
      expect(find.byTooltip('Add files'), findsOneWidget);
      expect(find.byTooltip('Add something'), findsNothing);
      expect(find.byTooltip('Give away a key'), findsNothing);
    });
  });

  group('the card', () {
    testDesktop('lets someone in and out', (tester) async {
      final it = await openGiveaways(tester);
      it.api.giveaways.post('vee', gives());
      await it.says(tester, it.api.posted.last);
      expect(onCard('Nobody is in yet'), findsOneWidget);
      expect(
        onCard(
          'If you win, Vee can send you one private message with the key.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Update Null9'), findsNothing);
      await tapOn(tester, find.text("I'd like it"));
      expect(onCard("You're in"), findsOneWidget);
      expect(onCard('1 person is in'), findsOneWidget);
      await tapOn(tester, find.text('Take me out'));
      expect(onCard('Nobody is in yet'), findsOneWidget);
    });

    testDesktop('says when entering failed, and tries again', (tester) async {
      final it = await openGiveaways(tester);
      it.api.giveaways.post('vee', gives());
      await it.says(tester, it.api.posted.last);
      it.api.failure = ApiException.offline;
      await tapOn(tester, find.text("I'd like it"));
      it.api.failure = null;
      expect(find.text('You are not in yet'), findsOneWidget);
      await tapOn(tester, find.text('Try again'));
      expect(onCard("You're in"), findsOneWidget);
      expect(find.text('You are not in yet'), findsNothing);
    });

    testDesktop('the giver can not enter', (tester) async {
      final it = await openGiveaways(tester);
      await it.give(tester, [madeUpKey]);
      expect(find.text("I'd like it"), findsNothing);
      expect(find.text('Draw now'), findsOneWidget);
      await tapOn(tester, find.text('Call it off'));
      await tapOn(tester, find.text('Call it off').last);
      expect(onCard('You called it off'), findsOneWidget);
      expect(find.text('The key is still on this device.'), findsOneWidget);
      await tapOn(tester, find.text('Show…'));
      expect(find.text(madeUpKey), findsNothing);
      await tapOn(tester, find.byTooltip('Show the key'));
      expect(find.text(madeUpKey), findsOneWidget);
    });

    testDesktop('sends someone without private messages to set them up', (
      tester,
    ) async {
      final it = await openGiveaways(
        tester,
        before: (it) => it.direct!.access = DirectAccess.notApproved,
      );
      it.api.giveaways.post('vee', gives());
      await it.says(tester, it.api.posted.last);
      expect(_isOn(tester, "I'd like it"), isFalse);
      await tapOn(tester, find.text('Set up private messages'));
      expect(find.byType(GiveawayView), findsNothing);
    });

    testDesktop('someone who may not write can not enter', (tester) async {
      final it = await openGiveaways(tester, held: {});
      it.api.giveaways.post('vee', gives());
      await it.says(tester, it.api.posted.last);
      expect(_isOn(tester, "I'd like it"), isFalse);
      expect(onCard('You may not write here'), findsOneWidget);
    });

    testDesktop('the winner reads that the key comes later', (tester) async {
      // Behind another app, nobody would have seen it.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final it = await openGiveaways(
        tester,
        chats: (direct) => [
          FakeChat(others: [vee], direct: direct),
        ],
      );
      final card = it.api.giveaways.post('vee', gives(entered: 1));
      await it.says(tester, card);
      await it.draw(tester, card.id, [(id: 'ann', name: 'Ann')]);
      expect(onCard('You won it'), findsOneWidget);
      expect(onCard('The key comes when Vee is back.'), findsOneWidget);
      expect(it.api.log, contains('seen ${card.id} false'));
      expect(it.api.log, isNot(contains('seen ${card.id} true')));

      final chat = it.direct!.chats.single;
      it.gifts.found[card.id] = (chat: chat, messageId: 'm9');
      it.direct!.change(() {});
      await tester.pumpAndSettle();
      expect(it.api.log, contains('seen ${card.id} true'));
      await tapOn(tester, find.text('Open the message'));
      expect(composer('Vee'), findsOneWidget);
    });

    testDesktop('the giver sees who won, and answers the question', (
      tester,
    ) async {
      final it = await openGiveaways(tester);
      final card = await it.give(tester, [madeUpKey]);
      it.gifts.answers['tess'] = GiftState.asks;
      await it.draw(tester, card.id, [tessWins]);
      expect(onCard('Tess got it'), findsOneWidget);
      expect(find.text('Tess won $game'), findsNWidgets(2));
      expect(it.gifts.given, isEmpty);
      await tapOn(tester, find.text('Not now'));
      expect(find.text('Tess won $game'), findsOneWidget);
      await tapOn(tester, find.text('Send it anyway'));
      expect(it.gifts.given['tess']!.key, madeUpKey);
      expect(find.text('On its way to Tess'), findsOneWidget);
      it.gifts.tell('tess', GiftState.arrived);
      await tester.pumpAndSettle();
      expect(find.text('Tess has the key'), findsNWidgets(2));
      await tapOn(tester, find.text('OK'));
      expect(find.text('Tess has the key'), findsOneWidget);
    });

    testDesktop('nobody entered, so the giver draws again or ends it', (
      tester,
    ) async {
      final it = await openGiveaways(tester);
      final card = await it.give(tester, [madeUpKey]);
      await it.draw(tester, card.id, []);
      expect(
        onCard('Nobody entered. The key is still on your device.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Once more…'));
      await tapOn(tester, find.textContaining('1 day, until'));
      expect(it.api.log, contains('again ${card.id} 1440'));
      await it.draw(tester, card.id, []);
      await tapOn(tester, find.text('End it'));
      expect(it.kept.giveaway!.state, GiveawayState.ended);
      expect(it.kept.left.single.key, madeUpKey);
    });

    testDesktop('a used up key is replaced from the menu', (tester) async {
      final it = await openGiveaways(tester);
      final card = await it.give(tester, [madeUpKey]);
      await it.draw(tester, card.id, [tessWins]);
      it.gifts.tell('tess', GiftState.arrived);
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Message options'));
      await tapOn(tester, find.text('The key was used up…'));
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        otherKey,
      );
      await tester.pump();
      await tapOn(tester, find.text('Send this key'));
      await it.own.refresh();
      await tester.pumpAndSettle();
      expect(it.gifts.given['tess']!.key, otherKey);
      expect(it.told, isNot(contains('UPKEY')));
    });

    testDesktop('is only words without the switch', (tester) async {
      final it = await openGiveaways(tester, triesLater: false);
      it.api.giveaways.post('vee', gives());
      await it.says(tester, it.api.posted.last);
      expect(find.byType(GiveawayView), findsNothing);
      expect(
        find.textContaining('Update Null9 to join in', findRichText: true),
        findsOneWidget,
      );
      expect(it.api.log, isNot(contains('giveaways of s1')));
    });

    testWidgets('fits a phone', (tester) async {
      final it = await openGiveaways(tester, size: phone);
      final card = await it.give(tester, [madeUpKey, otherKey]);
      it.gifts.answers['tess'] = GiftState.asks;
      await it.draw(tester, card.id, [tessWins]);
      expect(tester.takeException(), isNull);
      expect(onCard('Tess got it'), findsOneWidget);
    });
  });

  group('the private message', () {
    Future<OpenApp> open(WidgetTester tester, DirectMessage message) async {
      final it = await openGiveaways(
        tester,
        chats: (direct) => [
          FakeChat(others: [vee], direct: direct, entries: [message]),
        ],
      );
      await tapOn(tester, inList('Vee'));
      return it;
    }

    testDesktop('covers the key until the winner wants it', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await open(
        tester,
        wrote(vee, 'You won a key for $game. Update Null9.', gift: _won),
      );
      expect(find.byType(WonKey), findsOneWidget);
      expect(find.text('You won a key'), findsOneWidget);
      expect(find.textContaining('UPKEY', findRichText: true), findsNothing);
      expect(find.bySemanticsLabel('The key is covered'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Copy the key'));
      expect(copied, madeUpKey);
      await tapOn(tester, find.byTooltip('Show the key'));
      expect(find.text(madeUpKey), findsOneWidget);
    });

    testDesktop('the giver does not see the key any more', (tester) async {
      await open(
        tester,
        wrote(
          null,
          'You won a key for $game. Update Null9.',
          gift: const GiftedKey(
            giveawayId: 'm1',
            game: game,
            channel: 'netcode',
          ),
        ),
      );
      expect(find.text('The key that Vee won'), findsOneWidget);
      expect(find.byTooltip('Show the key'), findsNothing);
    });
  });
}
