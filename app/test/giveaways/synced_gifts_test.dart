import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/direct/direct_gifts.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/random_id.dart';

import '../direct/fake_direct_server.dart';
import '../direct/synced_app.dart';

/// Not a real one.
const _key = 'MADE-UPKEY-FORTESTS';
const _gift = GiftedKey(
  giveawayId: '77777777-7777-4777-8777-777777777777',
  game: 'Tower of Hats',
  channel: 'off-topic',
  key: _key,
);
const _body = 'You won a key for Tower of Hats. Update Null9 to see it.';

void main() {
  setUpAll(loadLibrary);

  late FakeDirectServer server;
  setUp(() => server = FakeDirectServer());

  DirectApp signIn(Account account) => DirectApp.signIn(server, account);

  /// [from] compares codes with the one other device of [chat], as two people would.
  Future<void> compare(DirectChat chat) async {
    final other = chat.devices.singleWhere((one) => !one.isMine);
    await until(() => chat.codeOf(other) != null, 'there is a code');
    expect(await chat.confirmCode(other, chat.codeOf(other)!), isTrue);
  }

  /// Waits until a look gives [state].
  Future<void> becomes(DirectApp app, String id, GiftState state) async {
    var now = GiftState.none;
    final watch = Stopwatch()..start();
    while (now != state) {
      if (watch.elapsed > const Duration(seconds: 15)) {
        fail('Waited in vain for $state. Now: $now');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      now = await app.direct.gifts.look(tess.id, id);
    }
  }

  List<GiftedKey?> giftsIn(DirectChat chat) => [
    for (final one in chat.entries)
      if (one is DirectMessage && one.gift != null) one.gift,
  ];

  test('a key goes by itself to a device that was verified', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    await compare(chat);
    final id = randomId();
    final state = await a.direct.gifts.give(
      tess.id,
      messageId: id,
      gift: _gift,
    );
    expect(state, GiftState.sent);
    await there.shows(['Hello', _body]);
    expect(giftsIn(there).single!.key, _key);
    expect(giftsIn(there).single!.channel, 'off-topic');
    await becomes(a, id, GiftState.arrived);

    // The giver sees what went, and has the key no more.
    await chat.shows(['Hello', _body]);
    expect(giftsIn(chat).single!.key, isNull);
    final found = await t.direct.gifts.find(_gift.giveawayId);
    expect(found!.chat, there);
    expect(found.messageId, id);
    expect(await a.direct.gifts.find(_gift.giveawayId), isNull);

    // Notifications, reading aloud and the search only know the text.
    expect(t.arrived, ['Hello', _body]);
    expect(await t.direct.search(_key), isEmpty);
    expect(await t.direct.search('FORTESTS'), isEmpty);
    expect(server.log.join('\n'), isNot(contains(_key)));
    expect(jsonEncode([...a.problems, ...t.problems]), isNot(contains(_key)));
  });

  test('nothing begins with someone who was never verified', () async {
    final a = signIn(ann), t = signIn(tess);
    await a.ready();
    await t.ready();
    final id = randomId();
    final gifts = a.direct.gifts;
    expect(
      await gifts.give(tess.id, messageId: id, gift: _gift),
      GiftState.asks,
    );
    expect(a.direct.chats, isEmpty);
    expect(t.direct.chats, isEmpty);

    final state = await gifts.give(
      tess.id,
      messageId: id,
      gift: _gift,
      anyway: true,
    );
    expect(state, GiftState.sent);
    await until(() => t.direct.chats.isNotEmpty, 'it is there');
    final there = t.chatWith(ann);
    await there.open();
    await there.shows([_body]);
    // Answering would accept the request, which only the person may do.
    expect(there.state, DirectState.request);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(there.state, DirectState.request);
    expect(await gifts.look(tess.id, id), GiftState.sent);
    await there.accept();
    await becomes(a, id, GiftState.arrived);
  });

  test('a device that was not compared is asked about first', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    final id = randomId();
    final gifts = a.direct.gifts;
    expect(
      await gifts.give(tess.id, messageId: id, gift: _gift),
      GiftState.asks,
    );
    expect(chat.outgoing, isEmpty);
    expect(there.texts, ['Hello']);
    await compare(chat);
    expect(
      await gifts.give(tess.id, messageId: id, gift: _gift),
      GiftState.sent,
    );
    await there.shows(['Hello', _body]);
  });

  test('a new device of the winner is asked about again', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    await compare(chat);
    final phone = signIn(tess);
    await approve(t, phone);
    await until(() => chat.devices.length == 3, 'the phone is in');
    final id = randomId();
    final gifts = a.direct.gifts;
    final state = await gifts.give(tess.id, messageId: id, gift: _gift);
    expect(state, isIn([GiftState.asks, GiftState.needsCodes]));
    expect(there.texts, ['Hello']);
    expect(chat.outgoing, isEmpty);
  });

  test('a key that may have left can not be taken back', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    await compare(chat);
    final id = randomId();
    final gifts = a.direct.gifts;
    expect(await gifts.takeBack(tess.id, id), isTrue);
    a.goOffline();
    await expectLater(
      gifts.give(tess.id, messageId: id, gift: _gift),
      throwsA(anything),
    );
    expect(await gifts.look(tess.id, id), GiftState.waiting);
    expect(await gifts.takeBack(tess.id, id), isFalse);
    a.goOnline();
    await there.shows(['Hello', _body]);
    await becomes(a, id, GiftState.arrived);
    expect(await gifts.takeBack(tess.id, id), isFalse);
  });

  test('a key that the server refused never leaves by itself', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    await compare(chat);
    final id = randomId();
    final gifts = a.direct.gifts;
    server.unreachable.add(tess.id);
    expect(
      await gifts.give(tess.id, messageId: id, gift: _gift),
      GiftState.refused,
    );
    server.unreachable.clear();
    expect(await gifts.takeBack(tess.id, id), isTrue);
    expect(await gifts.look(tess.id, id), GiftState.none);
    chat.send('Sorry');
    await there.shows(['Hello', 'Sorry']);

    // The giver can still try it again on purpose.
    server.unreachable.add(tess.id);
    final next = randomId();
    await gifts.give(tess.id, messageId: next, gift: _gift);
    server.unreachable.clear();
    expect(
      await gifts.give(tess.id, messageId: next, gift: _gift),
      GiftState.sent,
    );
    await there.shows(['Hello', 'Sorry', _body]);
  });

  test('sending twice gives one message', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    await compare(chat);
    final id = randomId();
    for (var i = 0; i < 2; i++) {
      await a.direct.gifts.give(tess.id, messageId: id, gift: _gift);
    }
    await there.shows(['Hello', _body]);
  });

  test('what is kept is sealed, and stays after a restart', () async {
    final a = signIn(ann);
    await a.ready();
    await a.direct.gifts.keep(_key);
    final again = await a.restart();
    await again.ready();
    expect(await again.direct.gifts.kept(), _key);
    await again.close();
    for (final file in a.disk.folder.listSync(recursive: true)) {
      if (file is! File) continue;
      final text = latin1.decode(file.readAsBytesSync());
      expect(text, isNot(contains(_key)), reason: file.path);
    }
  });
}
