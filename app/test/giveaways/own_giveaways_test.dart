import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/direct/direct_gifts.dart';
import 'package:null9/giveaways/giveaway.dart';

import 'giveaway_app.dart';

/// What the app does with keys by itself.
void main() {
  testDesktop('the key is kept here before the card goes, and not in it', (
    tester,
  ) async {
    final it = await openGiveaways(tester);
    it.gifts.problem = ApiException.offline;
    final timeline = it.session.timeline!;
    timeline.draftGiveaway
      ..game = game
      ..keys = [madeUpKey];
    await expectLater(it.own.begin(timeline), throwsA(isA<ApiException>()));
    // Without a place for the key there is no card.
    expect(it.api.posted, isEmpty);
    expect(timeline.draftGiveaway.keys, [madeUpKey]);

    it.gifts.problem = null;
    final card = await it.give(tester, [madeUpKey]);
    expect(it.gifts.text, contains(madeUpKey));
    expect(it.told, isNot(contains('UPKEY')));
    expect(card.giveaway!.keys, 1);
    expect(timeline.draftGiveaway.keys, ['']);
    expect(it.gifts.given, isEmpty);
  });

  testDesktop('each winner gets another key, and only one', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey, otherKey]);
    await it.draw(tester, card.id, [tessWins, makoWins]);
    final given = it.gifts.given;
    expect(given['tess']!.key, madeUpKey);
    expect(given['mako']!.key, otherKey);
    expect(given['tess']!.giveawayId, card.id);
    expect(given['tess']!.channel, 'netcode');
    await it.own.refresh();
    await it.own.refresh();
    expect(it.gifts.ids['tess'], hasLength(1));
    expect(it.told, isNot(contains('UPKEY')));
  });

  testDesktop('a key is deleted only once it arrived', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    await it.draw(tester, card.id, [tessWins]);
    expect(it.kept.keys.single.state, GiftState.sent);
    expect(it.gifts.text, contains(madeUpKey));
    it.gifts.tell('tess', GiftState.arrived);
    await tester.pumpAndSettle();
    expect(it.gifts.text, isNot(contains('UPKEY')));
    expect(it.kept.keys.single.key, isNull);
    expect(find.text('Tess has the key'), findsWidgets);
  });

  testDesktop('without a connection the same message is tried again', (
    tester,
  ) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    it.gifts.problem = ApiException.offline;
    await it.draw(tester, card.id, [tessWins]);
    expect(it.gifts.given, isEmpty);
    it.gifts.problem = null;
    await it.own.refresh();
    expect(it.gifts.given['tess']!.key, madeUpKey);
    expect(it.gifts.ids['tess'], hasLength(1));
  });

  testDesktop('the key goes out when the giver is back', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    // While the app was closed or offline.
    it.api.giveaways.next = [tessWins];
    it.api.giveaways.draw(card.id);
    expect(it.gifts.given, isEmpty);
    it.live.drop();
    await tester.pump(const Duration(seconds: 90));
    it.live.ready({'s1': 9000});
    await tester.pumpAndSettle();
    expect(it.gifts.given['tess']!.key, madeUpKey);
  });

  testDesktop('the giver is asked before it goes to a device that is new', (
    tester,
  ) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    it.gifts.answers['tess'] = GiftState.asks;
    await it.draw(tester, card.id, [tessWins]);
    await it.own.refresh();
    expect(it.gifts.given, isEmpty);
    expect(it.kept.keys.single.asks, isTrue);
    await it.own.sendAnyway(it.kept, it.kept.keys.single);
    await tester.pumpAndSettle();
    expect(it.gifts.given['tess']!.key, madeUpKey);
  });

  testDesktop('it stays here when it is called off or nobody wins', (
    tester,
  ) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    await it.draw(tester, card.id, []);
    expect(it.kept.left.single.key, madeUpKey);
    expect(it.kept.isOver, isFalse);
    await it.says(tester, await it.api.giveaways.again(card.id, minutes: 60));
    await it.says(tester, await it.api.giveaways.end(card.id));
    expect(it.kept.giveaway!.state, GiveawayState.calledOff);
    expect(it.kept.isOver, isTrue);
    expect(it.kept.left.single.key, madeUpKey);
    expect(it.gifts.given, isEmpty);
    await it.own.forget(it.kept, it.kept.left.single);
    expect(it.gifts.text, isNull);
    await tester.pumpAndSettle();
  });

  testDesktop('a deleted card leaves the key here', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    await it.api.delete(card.id);
    await it.own.refresh();
    await tester.pumpAndSettle();
    expect(it.kept.isGone, isTrue);
    expect(it.kept.left.single.key, madeUpKey);
    expect(find.text('Nobody can win $game any more'), findsOneWidget);
  });

  testDesktop('a card that the server refused leaves nothing', (tester) async {
    final it = await openGiveaways(tester);
    final timeline = it.session.timeline!;
    timeline.draftGiveaway
      ..game = game
      ..keys = [madeUpKey];
    it.api.failure = const ApiException(ApiProblem.forbidden, 'No.');
    await expectLater(it.own.begin(timeline), throwsA(isA<ApiException>()));
    it.api.failure = null;
    expect(it.own.all, isEmpty);
    expect(it.gifts.text, isNull);
  });

  testDesktop('a card whose answer got lost is found again', (tester) async {
    final it = await openGiveaways(tester);
    final timeline = it.session.timeline!;
    timeline.draftGiveaway
      ..game = game
      ..keys = [madeUpKey];
    it.api.losesNextAnswer = true;
    await expectLater(it.own.begin(timeline), throwsA(isA<ApiException>()));
    expect(it.kept.messageId, isNull);
    await it.own.refresh();
    expect(it.kept.messageId, it.api.posted.single.id);
    // Trying again sends no second card, and keeps no second key.
    await it.own.begin(timeline);
    expect(it.api.posted, hasLength(1));
    expect(it.kept.keys.single.key, madeUpKey);
    await tester.pumpAndSettle();
  });

  testDesktop('someone else is drawn when it can not be sent', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    it.gifts.answers['tess'] = GiftState.refused;
    await it.draw(tester, card.id, [tessWins]);
    final key = it.kept.keys.single;
    expect(key.failed, isTrue);
    it.api.giveaways.next = [makoWins];
    await it.own.drawAgain(it.kept, key);
    await it.own.refresh();
    expect(it.api.giveaways.passed, ['tess']);
    expect(it.gifts.given['mako']!.key, madeUpKey);
    expect(key.winner, makoWins);
    await tester.pumpAndSettle();
  });

  testDesktop('the key follows a draw whose answer got lost', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    it.gifts.answers['tess'] = GiftState.asks;
    await it.draw(tester, card.id, [tessWins]);
    it.api.giveaways.next = [makoWins];
    await it.api.giveaways.drawInstead(card.id, 'tess');
    it.gifts.answers.clear();
    await it.own.refresh();
    expect(it.gifts.given.keys, ['mako']);
    expect(it.kept.keys.single.winner, makoWins);
    await tester.pumpAndSettle();
  });

  testDesktop('one on its way can not go to someone else', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    await it.draw(tester, card.id, [tessWins]);
    final key = it.kept.keys.single;
    await expectLater(
      it.own.drawAgain(it.kept, key),
      throwsA(isA<ApiException>()),
    );
    await expectLater(it.own.handOver(key), throwsA(isA<ApiException>()));
    expect(it.api.giveaways.passed, isEmpty);
    expect(key.winner, tessWins);
    await tester.pumpAndSettle();
  });

  testDesktop('what the giver hands over is never sent', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    it.gifts.answers['tess'] = GiftState.refused;
    await it.draw(tester, card.id, [tessWins]);
    final key = it.kept.keys.single;
    it.gifts.given.clear();
    await it.own.handOver(key);
    it.gifts.answers.clear();
    await it.own.refresh();
    expect(it.gifts.given, isEmpty);
    expect(key.key, madeUpKey);
    await it.own.forget(it.kept, key);
    await it.own.refresh();
    expect(it.gifts.text, isNot(contains('UPKEY')));
    expect(it.gifts.given, isEmpty);
    await tester.pumpAndSettle();
  });

  testDesktop('another key goes in place of one that was used up', (
    tester,
  ) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey]);
    await it.draw(tester, card.id, [tessWins]);
    it.gifts.tell('tess', GiftState.arrived);
    await tester.pumpAndSettle();
    await it.own.replace(
      it.kept,
      it.kept.keys.single,
      otherKey,
      drawsAgain: false,
    );
    await it.own.refresh();
    expect(it.gifts.given['tess']!.key, otherKey);
    expect(it.gifts.ids['tess'], hasLength(2));

    it.api.giveaways.next = [makoWins];
    await it.own.replace(
      it.kept,
      it.kept.keys.single,
      'THIRD-UPKEY-FORTESTS',
      drawsAgain: true,
    );
    await it.own.refresh();
    expect(it.gifts.given['mako']!.key, 'THIRD-UPKEY-FORTESTS');
    expect(it.told, isNot(contains('UPKEY')));
    await tester.pumpAndSettle();
  });

  testDesktop('the keys are there after a restart', (tester) async {
    final it = await openGiveaways(tester);
    final card = await it.give(tester, [madeUpKey, otherKey]);
    await it.draw(tester, card.id, [tessWins]);
    it.gifts.tell('tess', GiftState.arrived);
    await tester.pumpAndSettle();
    final text = it.gifts.text;
    final posted = it.api.posted;
    final giveaways = {...it.api.giveaways.all};

    final next = await openGiveaways(
      tester,
      before: (it) {
        it.direct!.gifts.text = text;
        it.api.posted.addAll(posted);
        it.api.giveaways.all.addAll(giveaways);
      },
    );
    await next.own.refresh();
    expect(next.kept.messageId, card.id);
    expect(next.kept.keys.map((one) => one.key), [null, otherKey]);
    expect(next.gifts.given, isEmpty);
    await tester.pumpAndSettle();
  });

  testDesktop('someone who left the server keeps the key', (tester) async {
    final it = await openGiveaways(tester);
    await it.give(tester, [madeUpKey]);
    it.api.failure = const ApiException(ApiProblem.notFound, 'No.');
    await it.own.refresh();
    it.api.failure = null;
    expect(it.kept.isGone, isTrue);
    expect(it.kept.left.single.key, madeUpKey);
    await tester.pumpAndSettle();
  });
}
