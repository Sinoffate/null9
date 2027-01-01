import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/random_id.dart';

import 'fake_direct_server.dart';
import 'fake_ways.dart';
import 'synced_app.dart';

void main() {
  setUpAll(loadLibrary);

  late FakeDirectServer server;
  setUp(() => server = FakeDirectServer());

  DirectApp signIn(Account account) => DirectApp.signIn(server, account);

  Line pair() => server.lines.values.firstWhere((one) => one.kind == 'pair');

  Iterable<Json> texts() =>
      pair().entries.where((one) => one['kind'] == 'message');

  bool wasUploaded() => server.log.any(
    (one) => one.contains(' PUT ') && one.endsWith('/message'),
  );

  Future<void> allow(List<DirectApp> apps) async {
    for (final app in apps) {
      await app.direct.setConnectDirectly(true);
    }
  }

  /// Ann and Tess, connected.
  Future<(DirectApp, DirectApp, DirectChat, DirectChat)> connected() async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    await allow([a, t]);
    chat.draft = 'H';
    await until(() => a.ways.open == 1 && t.ways.open == 1, 'they connect');
    return (a, t, chat, there);
  }

  test(
    'a message goes directly, and the server only gives its place',
    () async {
      final (_, _, chat, there) = await connected();
      chat.send('Straight to you');
      await there.shows(['Hello', 'Straight to you']);
      await chat.shows(['Hello', 'Straight to you']);
      there.send('And back');
      await chat.shows(['Hello', 'Straight to you', 'And back']);
      await there.shows(['Hello', 'Straight to you', 'And back']);
      expect(chat.outgoing, isEmpty);
      // Tess made new keys before she wrote, and that ended the first place. Both had the
      // message by then, so it did not go out again.
      expect(texts().map((one) => one['data'] == null), [false, true]);
      expect(wasUploaded(), isFalse);
    },
  );

  test('both write at once, and everyone has the same order', () async {
    final (_, _, chat, there) = await connected();
    for (var i = 0; i < 10; i++) {
      chat.send('Ann $i');
      there.send('Tess $i');
    }
    await until(
      () => chat.texts.length == 21 && there.texts.length == 21,
      'everything is there',
      () => '${chat.texts} ${there.texts}',
    );
    expect(chat.texts, there.texts);
    expect(wasUploaded(), isFalse);
  });

  test(
    'with two devices each, the server holds it for the one that is away',
    () async {
      final a = signIn(ann);
      await a.ready();
      final phone = signIn(ann);
      await approve(a, phone);
      final t = signIn(tess);
      final (chat, there) = await talk(a, t);
      await until(
        () => there.devices.length == 3 && phone.direct.chats.isNotEmpty,
        'everyone is in',
      );
      final onPhone = phone.chatWith(tess);
      await onPhone.open();
      await allow([a, t]);
      await until(() => phone.direct.connectDirectly == false, 'not known yet');
      phone.goOnline();
      await until(() => phone.direct.connectDirectly!, 'the phone knows');
      chat.draft = 'H';
      await until(() => a.ways.open == 2, 'Ann reaches both');
      chat.send('For three');
      await there.shows(['Hello', 'For three']);
      await onPhone.shows(['Hello', 'For three']);
      expect(texts().last['data'], isNull);

      phone.goOffline();
      for (final way in phone.ways.all) {
        await way.close();
      }
      chat.send('For later');
      await there.shows(['Hello', 'For three', 'For later']);
      expect(texts().last['data'], isNotNull);
      phone.goOnline();
      await onPhone.shows(['Hello', 'For three', 'For later']);
    },
  );

  test('what does not arrive goes through the server after a while', () async {
    final (a, _, chat, there) = await connected();
    a.ways.losesAll = true;
    chat.send('Lost on the way');
    await until(() => chat.outgoing.length == 1, 'it waits');
    await there.shows(['Hello', 'Lost on the way']);
    await chat.shows(['Hello', 'Lost on the way']);
    expect(wasUploaded(), isTrue);
  });

  test(
    'a message whose place ended is sent once more and shown once',
    () async {
      final (a, _, chat, there) = await connected();
      // It arrives, and the word of that does not.
      there.draft = 'x';
      final before = pair().last;
      a.ways.losesAll = true;
      chat.send('Only once');
      await until(() => pair().last > before, 'it has its place');
      server.endPlaces(pair());
      await there.shows(['Hello', 'Only once']);
      await chat.shows(['Hello', 'Only once']);
      chat.send('Next');
      await there.shows(['Hello', 'Only once', 'Next']);
      expect(there.news, isNot(contains(DirectNewsKind.missing)));
    },
  );

  test('the app ends before its message got there', () async {
    final (a, t, chat, there) = await connected();
    t.ways.isCut = true;
    a.ways.losesAll = true;
    final before = pair().last;
    chat.send('Still coming');
    await until(() => pair().last > before, 'it has its place');
    final again = await a.restart();
    await there.shows(['Hello', 'Still coming']);
    await until(() => again.direct.chats.isNotEmpty, 'the list is there');
    final after = again.chatWith(tess);
    await after.open();
    await after.shows(['Hello', 'Still coming']);
  });

  test('someone with places that stay empty holds nobody up', () async {
    final (a, t, chat, there) = await connected();
    // A changed app takes a place and brings nothing.
    final line = pair();
    await server.ask(
      t.device,
      'POST',
      '/conversations/${line.id}/messages',
      body: {
        'nonce': randomId(),
        'group_id': line.groupId,
        'epoch': line.epoch,
        'sha256': base64Encode(Uint8List(32)),
        'size': 300,
      },
    );
    final empty = line.last;
    chat.send('Going on');
    await until(() => line.last > empty, 'Ann still writes');
    server.endPlaces(line);
    await chat.shows(['Hello', 'Going on']);
    await there.shows(['Hello', 'Going on']);
    expect(a.problems, isEmpty);
  });

  test('nothing connects while one of them has it off', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    expect(a.direct.asksToConnect, isTrue);
    await a.direct.setConnectDirectly(true);
    expect(a.direct.asksToConnect, isFalse);
    chat.send('Are you there?');
    await there.shows(['Hello', 'Are you there?']);
    there.send('Yes');
    await chat.shows(['Hello', 'Are you there?', 'Yes']);
    expect(a.ways.all, isEmpty);
    expect(t.ways.all, isEmpty);
  });

  test('an offer that a changed server makes up gets no answer', () async {
    final a = signIn(ann), t = signIn(tess);
    await a.ready();
    await t.ready();
    await allow([a, t]);
    final chat = a.chatWith(tess);
    await chat.open();
    chat.send('Hello');
    await until(() => t.direct.chats.isNotEmpty, 'Tess has the request');
    void offer(String from) => t.device.news.add({
      'type': 'direct_signal',
      'conversation_id': pair().id,
      'from': from,
      'connection': randomId(),
      'data': FakeOffer('made up').write(),
    });

    // Before she accepted.
    offer(a.device.sessionId);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(t.ways.all, isEmpty);
    // From a device that is not in the conversation, after she did.
    await t.chatWith(ann).accept();
    offer(randomId());
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(t.ways.all, isEmpty);
    // The one that she accepted gets an answer.
    chat.draft = 'x';
    await until(() => t.ways.open == 1, 'they connect');
  });

  test('blocking someone ends the connection at once', () async {
    final (a, t, chat, _) = await connected();
    a.blocked.add(tess.id);
    a.blocks.notifyListeners();
    expect(a.ways.open, 0);
    await until(() => t.ways.open == 0, 'it ended there too');
    chat.draft = 'Hello?';
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(a.ways.open, 0);
  });

  test('turning it off ends every connection', () async {
    final (a, t, chat, there) = await connected();
    await t.direct.setConnectDirectly(false);
    expect(t.ways.open, 0);
    await until(() => a.ways.open == 0, 'it ended there too');
    chat.send('Through the server');
    await there.shows(['Hello', 'Through the server']);
    expect(texts().last['data'], isNotNull);
  });

  test('contents that are not the ones announced are not used', () async {
    final (a, t, chat, there) = await connected();
    // Someone in the middle is faster, with something else.
    final next = pair().last + 1;
    final junk = Uint8List(400);
    ByteData.sublistView(junk)
      ..setUint8(0, 1)
      ..setInt64(1, next);
    t.ways.all.last.arrive(junk);
    t.ways.all.last.arrive(Uint8List(3));
    await pumpEventQueue();
    chat.send('The real one');
    await there.shows(['Hello', 'The real one']);
    await chat.shows(['Hello', 'The real one']);
    expect(a.problems, isEmpty);
  });
}
