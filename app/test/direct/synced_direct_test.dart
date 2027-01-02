import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/own_login/models.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/direct/synced_chat.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/picture_words/outgoing_words.dart';
import 'package:null9/random_id.dart';
import 'package:null9/voice_messages/voice_draft.dart';

import 'synced_app.dart';
import 'fake_direct_server.dart';

/// A recording that can't be ended.
class _StuckDraft extends Fake implements VoiceDraft {
  bool wasStopped = false;

  @override
  void stop() {
    wasStopped = true;
    throw StateError('stuck');
  }
}

void main() {
  setUpAll(loadLibrary);

  late FakeDirectServer server;
  setUp(() => server = FakeDirectServer());

  DirectApp signIn(Account account, {String name = 'A device'}) =>
      DirectApp.signIn(server, account, name: name);

  OutgoingFile fileOf(String content) => OutgoingFile(
    name: 'notes.txt',
    size: content.length,
    open: () => Stream.value(utf8.encode(content)),
  );

  test('two people with two devices each write to each other', () async {
    final annOne = signIn(ann, name: 'PC');
    await annOne.ready();
    final annTwo = signIn(ann, name: 'Phone');
    await approve(annOne, annTwo);
    final tessOne = signIn(tess);
    await tessOne.ready();
    final tessTwo = signIn(tess);
    await approve(tessOne, tessTwo);

    final (chat, _) = await talk(annOne, tessOne);
    for (final app in [annTwo, tessTwo]) {
      await until(() => app.direct.chats.isNotEmpty, 'every device has it');
    }
    final there = tessTwo.chatWith(ann);
    await there.open();
    await there.shows(['Hello']);
    there.send('Hi Ann');
    await chat.shows(['Hello', 'Hi Ann']);
    final alsoAnn = annTwo.chatWith(tess);
    await alsoAnn.open();
    await alsoAnn.shows(['Hello', 'Hi Ann']);
    expect(chat.devices, hasLength(4));
    expect(chat.hold, isNull);
  });

  test('the server is not asked again when nothing happens', () async {
    final a = signIn(ann), t = signIn(tess);
    await a.ready();
    final phone = signIn(ann);
    await approve(a, phone);
    final (_, there) = await talk(a, t);
    await until(() => there.devices.length == 3, 'everyone is in');
    // The last thing that each of them says is what it has. How long that takes depends on
    // the machine, but it has to end.
    final watch = Stopwatch()..start();
    var before = -1;
    while (server.log.length != before) {
      expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
      before = server.log.length;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    }
    expect(before, lessThan(200));
  });

  test('a message waits for someone who is offline', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    t.goOffline();
    chat.send('Are you there?');
    await chat.shows(['Hello', 'Are you there?']);
    expect(there.texts, ['Hello']);
    there.send('Written on a train');
    await until(() => there.outgoing.length == 1, 'it waits');
    t.goOnline();
    await there.shows(['Hello', 'Are you there?', 'Written on a train']);
    await chat.shows(['Hello', 'Are you there?', 'Written on a train']);
    expect(there.outgoing, isEmpty);
  });

  test(
    'what was written without a connection goes out after a restart',
    () async {
      final a = signIn(ann), t = signIn(tess);
      final (_, there) = await talk(a, t);
      a.goOffline();
      final chat = a.chatWith(tess)..send('Kept');
      await until(
        () => chat.outgoing.singleOrNull?.state == OutgoingState.waiting,
        'it waits',
      );
      final again = await a.restart();
      again.goOnline();
      await there.shows(['Hello', 'Kept']);
      final after = again.chatWith(tess);
      await after.open();
      await after.shows(['Hello', 'Kept']);
    },
  );

  test('a text is kept while the one before is still on its way', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    final slowness = server.slowness = Completer();
    addTearDown(() {
      if (!slowness.isCompleted) slowness.complete();
    });
    final before = server.log.length;
    chat.send('First');
    await until(
      () => server.log
          .skip(before)
          .any((one) => one.contains(' POST ') && one.endsWith('/messages')),
      'the first is on its way',
    );
    chat.send('Second');
    // In the file, where also a crash leaves it.
    await until(
      () =>
          chat.outgoing.length == 2 &&
          !(chat as SyncedChat).isWaiting(chat.outgoing.last.id),
      'both are kept',
    );
    final closing = a.restart();
    slowness.complete();
    server.slowness = null;
    await closing;
    await there.shows(['Hello', 'First', 'Second']);
  });

  test('a text written at the last moment is kept', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    a.goOffline();
    chat.send('First');
    chat.send('Second');
    final again = await a.restart();
    again.goOnline();
    await there.shows(['Hello', 'First', 'Second']);
  });

  test('the first message waits for a server that only just started', () async {
    final a = signIn(ann), t = signIn(tess);
    await a.ready();
    await t.ready();
    server.isStarting = true;
    final chat = a.chatWith(tess)..send('Hello');
    await until(
      () => chat.outgoing.single.state == OutgoingState.waiting,
      'it waits',
    );
    expect(chat.hold, isNull);
    server.isStarting = false;
    a.goOnline();
    await until(() => t.direct.chats.isNotEmpty, 'it goes out by itself');
  });

  test('the history is there without a connection', () async {
    final a = signIn(ann), t = signIn(tess);
    await talk(a, t);
    a.goOffline();
    final again = await a.restart();
    await until(() => again.direct.chats.isNotEmpty, 'the list is there');
    final chat = again.chatWith(tess);
    expect(chat.others.single.name, 'Tess');
    await chat.open();
    expect(chat.texts, ['Hello']);
  });

  test('search finds a word without asking the server', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    there.send('Dinner at eight?');
    await chat.shows(['Hello', 'Dinner at eight?']);
    a.goOffline();
    int asked() =>
        server.log.where((one) => one.startsWith(a.device.sessionId)).length;
    final before = asked();
    final found = await a.direct.search('dinner');
    expect(found.single.chat, same(chat));
    expect(found.single.message.body, 'Dinner at eight?');
    expect(await a.direct.search('lunch'), isEmpty);
    expect(asked(), before);
  });

  group('words in pictures', () {
    /// A picture whose words come out as [read].
    OutgoingFile picture(String name, Future<String> read) {
      final file = OutgoingFile(
        name: name,
        size: 1,
        open: () => Stream.value([name.length]),
      );
      return file..words = OutgoingWords(WordsReader((_) => read), file);
    }

    test('go inside the message, and only these devices find them', () async {
      final a = signIn(ann), t = signIn(tess);
      final (chat, there) = await talk(a, t);
      final out = picture('b.png', Future.value('Secret plan'));
      await out.words!.settled;
      out.words!.areOut = true;
      chat.send(
        'Look',
        files: [picture('a.png', Future.value('Dinner at\neight')), out],
      );
      await there.shows(['Hello', 'Look']);
      final message = there.message('Look');
      final [withWords, without] = message.files;
      expect((withWords.hasWords, without.hasWords), (true, false));
      expect(message.words, {withWords.id: 'Dinner at\neight'});

      expect(a.api.words, isEmpty);
      t.goOffline();
      final asked = server.log.length;
      final found = (await t.direct.search('eight')).single;
      expect(found.message.id, message.id);
      expect(found.inPictures, {withWords.id});
      expect((await t.direct.search('look')).single.inPictures, isEmpty);
      expect(await t.direct.search('secret'), isEmpty);
      expect(server.log, hasLength(asked));

      // They are still there after the app was closed.
      final again = await t.restart();
      again.goOffline();
      await until(() => again.direct.chats.isNotEmpty, 'the history is open');
      final kept = (await again.direct.search('eight')).single;
      expect(kept.message.words, message.words);
    });

    test('hold a message back for 3 seconds at most', () async {
      final a = signIn(ann), t = signIn(tess);
      final (chat, there) = await talk(a, t);
      final watch = Stopwatch()..start();
      chat.send(
        'Look',
        files: [
          picture('a.png', Completer<String>().future),
          picture('b.png', Completer<String>().future),
        ],
      );
      await there.shows(['Hello', 'Look']);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(there.message('Look').words, isEmpty);
    });

    test('do not hold the app back when it closes', () async {
      final a = signIn(ann), t = signIn(tess);
      final (chat, _) = await talk(a, t);
      final file = picture('a.png', Completer<String>().future);
      chat.send('Look', files: [file]);
      await until(() => server.files.isNotEmpty, 'the file is on the server');
      final watch = Stopwatch()..start();
      final again = await a.restart();
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(file.words!.isReading, isFalse);
      // The message was not lost.
      await again.ready();
      final there = t.chatWith(ann);
      await there.shows(['Hello', 'Look']);
    });
  });

  test('a new device waits until the codes were compared', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    final phone = signIn(ann, name: 'Phone');
    await approve(a, phone);
    await until(() => phone.direct.chats.isNotEmpty, 'it is let in');
    final onPhone = phone.chatWith(tess);
    await onPhone.open();
    chat.send('For both');
    await onPhone.shows(['For both']);
    expect(onPhone.news, contains(DirectNewsKind.noOlder));
    await there.shows(['Hello', 'For both']);
    expect(there.news, contains(DirectNewsKind.deviceConfirmed));
    expect(there.devices, hasLength(3));
    expect(there.hold, isNull);
  });

  test('another code is not confirmed', () async {
    final a = signIn(ann);
    await a.ready();
    final phone = signIn(ann);
    await until(
      () => phone.direct.access == DirectAccess.notApproved,
      'it may ask',
    );
    await phone.direct.askToBeApproved();
    await until(
      () =>
          a.direct.ownDevices.any((one) => one.state == OwnDeviceState.waiting),
      'the old one hears',
    );
    await a.direct.beginApproval(a.own(phone));
    expect(a.own(phone).state, OwnDeviceState.comparing);
    expect(
      await a.direct.confirmOwnCode(a.own(phone), seen: '00000 00000'),
      isFalse,
    );
    expect(phone.device.state, 'waiting');
    expect(a.own(phone).state, OwnDeviceState.comparing);
  });

  test('a device that nobody confirmed holds back what is written', () async {
    final a = signIn(ann), t = signIn(tess);
    final (_, there) = await talk(a, t);
    // Ann's own device is gone from the server, and another one stands under her name.
    a.goOffline();
    final stranger = signIn(ann);
    await until(
      () => stranger.direct.access == DirectAccess.notApproved,
      'it is there',
    );
    server.reasons[stranger.device.sessionId] = 'started_over';
    await stranger.direct.startOver(const Password('pw'));
    there.send('For Ann alone');
    await until(() => there.hold is HoldNewDevice, 'it is held back');
    final hold = there.hold! as HoldNewDevice;
    expect(hold.maySendAnyway, isTrue);
    expect(hold.devices.single.trust, DirectTrust.nobody);
    expect(there.outgoing.single.state, OutgoingState.waiting);
    expect(there.texts, ['Hello']);

    final code = there.codeOf(hold.devices.single)!;
    expect(code.username, 'ann');
    expect(
      await there.confirmCode(hold.devices.single, (
        name: code.name,
        username: code.username,
        code: '0',
      )),
      isFalse,
    );
    expect(await there.confirmCode(hold.devices.single, code), isTrue);
    await there.shows(['Hello', 'For Ann alone']);
    expect(there.hold, isNull);
    // It counts in calls too.
    expect(t.knownDevices.verified.single.userId, ann.id);
  });

  test('the person can write to it anyway', () async {
    final a = signIn(ann), t = signIn(tess);
    final (_, there) = await talk(a, t);
    a.goOffline();
    final stranger = signIn(ann);
    await until(
      () => stranger.direct.access == DirectAccess.notApproved,
      'it is there',
    );
    server.reasons[stranger.device.sessionId] = 'started_over';
    await stranger.direct.startOver(const Password('pw'));
    there.send('To anyone');
    await until(() => there.hold is HoldNewDevice, 'it is held back');
    final hold = there.hold! as HoldNewDevice;
    await there.sendAnyway(hold);
    await there.shows(['Hello', 'To anyone']);
    expect(
      there.devices.where((one) => one.trust == DirectTrust.nobody),
      hasLength(1),
    );
    expect(t.knownDevices.verified, isEmpty);
  });

  test(
    'a file arrives as it was, and the server sees only sealed bytes',
    () async {
      final a = signIn(ann), t = signIn(tess);
      final (chat, there) = await talk(a, t);
      t.goOffline();
      chat.send('Look', files: [fileOf('Nobody else reads this')]);
      await chat.shows(['Hello', 'Look']);
      final sealed = server.files.values.single;
      expect(latin1.decode(sealed), isNot(contains('Nobody')));
      t.goOnline();
      await there.shows(['Hello', 'Look']);
      final file = there.message('Look').files.single;
      expect(file.name, 'notes.txt');
      expect(file.size, 22);
      expect(
        utf8.decode(await t.direct.readFile(file.id, limit: 1000)),
        'Nobody else reads this',
      );
      final target = File('${t.disk.folder.path}/out.txt');
      await t.direct.downloadFile(file.id, target, size: file.size);
      expect(target.readAsStringSync(), 'Nobody else reads this');

      await until(() => server.files.isEmpty, 'the server deletes it');
    },
  );

  test('a voice message arrives as one, with its length', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    OutgoingFile named(String name) => OutgoingFile(
      name: name,
      size: 3,
      open: () => Stream.value(const [1, 2, 3]),
    );
    chat
      ..send('', files: [named('voice-message-0m14s.ogg')])
      ..send('With words', files: [named('voice-message-0m14s.ogg')]);
    await there.shows(['Hello', '', 'With words']);
    expect(there.message('').voiceLength, const Duration(seconds: 14));
    expect(there.message('With words').voiceLength, isNull);
  });

  test(
    'signing out throws a recording away, and erases even if that fails',
    () async {
      final a = signIn(ann), t = signIn(tess);
      final (chat, _) = await talk(a, t);
      final recording = _StuckDraft();
      chat.voiceDraft.value = recording;
      await a.direct.close(erases: true);
      expect(recording.wasStopped, isTrue);
      expect(chat.voiceDraft.value, isNull);
      expect(Directory('${a.disk.folder.path}/direct').listSync(), isEmpty);
    },
  );

  test('a file that was changed on the way is not opened', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    t.goOffline();
    chat.send('Look', files: [fileOf('Nobody else reads this')]);
    await chat.shows(['Hello', 'Look']);
    server.files.values.single[30] ^= 1;
    t.goOnline();
    await there.shows(['Hello', 'Look']);
    final file = there.message('Look').files.single;
    final target = File('${t.disk.folder.path}/out.txt');
    await expectLater(
      t.direct.downloadFile(file.id, target, size: file.size),
      throwsA(isA<ApiException>()),
    );
    expect(target.existsSync(), isFalse);
    // This device doesn't say that it has it.
    expect(server.files, isNotEmpty);
  });

  test('a file can be the first message', () async {
    final a = signIn(ann), t = signIn(tess);
    await a.ready();
    await t.ready();
    a.chatWith(tess).send('', files: [fileOf('First')]);
    await until(() => t.direct.chats.isNotEmpty, 'it is there');
    final there = t.chatWith(ann);
    await there.open();
    await until(() => there.texts.length == 1, 'it arrives');
    expect(there.message('').files.single.name, 'notes.txt');
  });

  test('the files are listed from this device alone', () async {
    final a = signIn(ann), t = signIn(tess);
    final fresh = a.chatWith(tess);
    expect(await a.ready().then((_) => fresh.messagesWithFiles()), isEmpty);
    final (chat, there) = await talk(a, t);
    chat.send('Notes', files: [fileOf('First')]);
    await there.shows(['Hello', 'Notes']);
    final again = await t.restart();
    again.goOffline();
    await until(() => again.direct.chats.isNotEmpty, 'the history is open');
    // Nothing of it was loaded.
    final list = again.chatWith(ann);
    final found = await list.messagesWithFiles();
    expect(found.single.body, 'Notes');
    expect(await list.messagesWithFiles(before: found.single.number), isEmpty);
    again.goOnline();
    final file = found.single.files.single;
    expect(
      utf8.decode(await again.direct.readFile(file.id, limit: 100)),
      'First',
    );
  });

  test(
    'messages can be changed, answered with a reaction and deleted',
    () async {
      final a = signIn(ann), t = signIn(tess);
      final (chat, there) = await talk(a, t);
      await chat.edit(chat.message('Hello'), 'Hello Tess');
      await there.shows(['Hello Tess']);
      expect(there.message('Hello Tess').isEdited, isTrue);
      // Her own app reads it from its file, and Tess can be faster.
      await chat.shows(['Hello Tess']);
      await there.react(there.message('Hello Tess'), '👍', reacted: true);
      await until(
        () => chat.message('Hello Tess').reactions.isNotEmpty,
        'the reaction is there',
      );
      final reaction = chat.message('Hello Tess').reactions.single;
      expect((reaction.emoji, reaction.count, reaction.mine), ('👍', 1, false));
      expect(reaction.people.single.name, 'Tess');
      await chat.delete(chat.message('Hello Tess'));
      await there.shows([]);
      await chat.shows([]);
    },
  );

  test('reading on one device counts on the other', () async {
    final a = signIn(ann), t = signIn(tess);
    await a.ready();
    final phone = signIn(ann);
    await approve(a, phone);
    final (chat, there) = await talk(a, t);
    await until(() => phone.direct.chats.isNotEmpty, 'the phone has it');
    there.send('News');
    final onPhone = phone.chatWith(tess);
    await until(() => onPhone.unread == 1 && chat.unread == 1, 'it counts');
    expect(a.arrived, ['News']);
    chat.markRead();
    await until(() => onPhone.unread == 0 && chat.unread == 0, 'it is read');
    await until(() => phone.cleared.contains(chat.id), 'the notice goes');
  });

  test('a group has a name, grows, shrinks and can be left', () async {
    final a = signIn(ann), t = signIn(tess), b = signIn(bo);
    await a.ready();
    await t.ready();
    await b.ready();
    final group = a.direct.newGroup({tess.id}, name: 'Friday');
    await group.open();
    group.send('Who is in?');
    await until(() => t.direct.chats.isNotEmpty, 'Tess has it');
    final there = t.direct.chats.single;
    await there.open();
    await there.shows(['Who is in?']);
    expect(there.isGroup, isTrue);
    expect(there.runBy, ann.id);
    await until(() => there.name == 'Friday', 'it has its name');
    await there.accept();

    await group.add({bo.id});
    await until(() => b.direct.chats.isNotEmpty, 'Bo has it');
    final third = b.direct.chats.single;
    await third.open();
    group.send('Hi Bo');
    await third.shows(['Hi Bo']);
    await until(() => there.others.length == 2, 'Tess sees Bo');
    expect(there.news, contains(DirectNewsKind.added));

    await group.takeOut(bo.id);
    await there.shows(['Who is in?', 'Hi Bo']);
    group.send('Without Bo');
    await there.shows(['Who is in?', 'Hi Bo', 'Without Bo']);
    expect(there.news, contains(DirectNewsKind.takenOut));
    expect(third.texts, ['Hi Bo']);
    await until(() => third.state == DirectState.closed, 'Bo is out');

    await there.leave(keepsMessages: false);
    expect(t.direct.chats, isEmpty);
    expect(await t.direct.search('Bo'), isEmpty);
    group.send('Alone');
    await group.shows(['Who is in?', 'Hi Bo', 'Without Bo', 'Alone']);
    expect(group.news, contains(DirectNewsKind.left));
  });

  test('someone who left stays out when the server lost the group', () async {
    final a = signIn(ann), t = signIn(tess), b = signIn(bo);
    await a.ready();
    await t.ready();
    await b.ready();
    final group = a.direct.newGroup({tess.id, bo.id});
    await group.open();
    group.send('Hi');
    await until(() => t.direct.chats.isNotEmpty, 'Tess has it');
    final there = t.direct.chats.single;
    await there.open();
    await there.accept();
    // Tess can have it before Ann's app hears that the server took it.
    await group.shows(['Hi']);
    await group.takeOut(bo.id);
    group.send('Bo is out');
    await there.shows(['Hi', 'Bo is out']);

    final line = server.lines.values.firstWhere((one) => one.kind == 'group');
    server
      ..reasons[b.device.sessionId] = 'started_over'
      ..restore(line, [ann.id, tess.id, bo.id]);
    group.send('One');
    await there.shows(['Hi', 'Bo is out', 'One']);
    there.send('Two');
    await group.shows(['Hi', 'Bo is out', 'One', 'Two']);
    expect(line.members, isNot(contains(b.device.sessionId)));
    for (final chat in [group, there]) {
      expect(chat.others.map((one) => one.id), isNot(contains(bo.id)));
    }

    await group.add({bo.id});
    await until(
      () => line.members.contains(b.device.sessionId),
      'Bo is there again, because Ann said so',
    );
    await until(() => there.others.length == 2, 'Tess sees Bo again');
  });

  group('when the server lost a group that Bo was taken out of', () {
    late DirectApp a, t, b;
    late DirectChat chat, there;
    late Line line;

    setUp(() async {
      a = signIn(ann);
      t = signIn(tess);
      b = signIn(bo);
      await a.ready();
      await t.ready();
      await b.ready();
      chat = a.direct.newGroup({tess.id, bo.id});
      await chat.open();
      chat.send('Hi');
      await until(() => t.direct.chats.isNotEmpty, 'Tess has it');
      there = t.direct.chats.single;
      await there.open();
      await there.accept();
      await until(() => b.direct.chats.isNotEmpty, 'Bo has it');
      // Otherwise he can be out before his app is in the group, and nothing is left of it.
      final his = b.direct.chats.single;
      await his.open();
      await his.shows(['Hi']);
      line = server.lines.values.firstWhere((one) => one.kind == 'group');
      // Tess can have it before Ann's app hears that the server took it.
      await chat.shows(['Hi']);
      await chat.takeOut(bo.id);
      await there.shows(['Hi']);
      await until(
        () => there.others.length == 1 && b.cleared.contains(line.id),
        'everyone knows',
      );
    });

    /// Only Bo's app is there when the server is back.
    void restore() {
      a.goOffline();
      t.goOffline();
      server
        ..reasons[b.device.sessionId] = 'started_over'
        ..restore(line, [ann.id, tess.id, bo.id]);
    }

    test('his app makes no new one, also after a restart', () async {
      // Otherwise its history would say that he is out.
      await b.direct.chats.single.leave(keepsMessages: false);
      expect(b.direct.chats, isEmpty);
      restore();
      final again = await b.restart();
      await again.ready();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(line.members, isEmpty);
      a.goOnline();
      t.goOnline();
      chat.send('Without Bo');
      await there.shows(['Hi', 'Without Bo']);
      expect(line.members, isNot(contains(b.device.sessionId)));
      await chat.add({bo.id});
      await until(
        () => line.members.contains(b.device.sessionId),
        'he can still be added',
      );
    });

    test('nothing goes to him if his app makes one after all', () async {
      // As a changed app would.
      await b.direct.store.forget(conversation: line.id);
      await b.direct.store.setNote(name: 'gone:${line.id}');
      restore();
      await until(() => line.members.isNotEmpty, 'his app makes the group');
      a.goOnline();
      t.goOnline();
      for (final one in [chat, there]) {
        await until(() => one.hold is HoldReturned, 'it is held back');
        expect((one.hold! as HoldReturned).people.single.id, bo.id);
        expect(
          one.devices.firstWhere((one) => one.userId == bo.id).trust,
          DirectTrust.returned,
        );
      }
      chat.send('Not for Bo');
      there.send('This neither');
      await until(() => chat.outgoing.length == 1, 'it waits');
      expect(line.entries.where((one) => one['kind'] == 'message'), isEmpty);

      await there.letStay(there.hold! as HoldReturned);
      await until(() => there.hold == null, 'Tess decided');
      await chat.shows(['Hi', 'This neither']);
      expect(chat.hold, isA<HoldReturned>());
      await chat.takeOut(bo.id);
      await there.shows(['Hi', 'This neither', 'Not for Bo']);
      expect(line.members, isNot(contains(b.device.sessionId)));
    });
  });

  test('three messages wait until the other one accepts', () async {
    final a = signIn(ann), t = signIn(tess);
    await a.ready();
    await t.ready();
    final chat = a.chatWith(tess);
    await chat.open();
    for (final text in ['1', '2', '3', '4']) {
      chat.send(text);
    }
    await until(() => chat.hold is HoldThreeWaiting, 'the fourth waits');
    expect(chat.texts, ['1', '2', '3']);
    final there = t.chatWith(ann);
    await there.accept();
    await chat.shows(['1', '2', '3', '4']);
    expect(chat.hold, isNull);
  });

  test('a declined request is gone', () async {
    final a = signIn(ann), t = signIn(tess);
    await a.ready();
    await t.ready();
    a.chatWith(tess).send('Buy this');
    await until(() => t.direct.chats.isNotEmpty, 'it is there');
    await t.direct.chats.single.decline();
    expect(t.direct.chats, isEmpty);
  });

  test('someone who can not be reached is one plain refusal', () async {
    final a = signIn(ann);
    await a.ready();
    final chat = a.chatWith(tess)..send('Hello?');
    await until(() => chat.hold is HoldRefused, 'it says so');
    expect(chat.outgoing.single.state, OutgoingState.waiting);
    final t = signIn(tess);
    await t.ready();
    chat.retry(chat.outgoing.single);
    await until(() => t.direct.chats.isNotEmpty, 'it goes out later');
  });

  test('ending a device takes it out everywhere', () async {
    final a = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(a, t);
    final phone = signIn(ann, name: 'Phone');
    await approve(a, phone);
    await until(() => chat.devices.length == 3, 'the phone is in');
    expect(await a.direct.endDevice(a.own(phone)), isEmpty);
    await until(() => chat.devices.length == 2, 'the phone is out');
    await until(() => there.devices.length == 2, 'Tess sees that too');
    chat.send('Lost my phone');
    await there.shows(['Hello', 'Lost my phone']);
    expect(a.direct.ownDevices, hasLength(1));
  });

  test('it can close at any moment while a message arrives', () async {
    final a = signIn(ann);
    var t = signIn(tess);
    final (chat, _) = await talk(a, t);
    final line = server.lines.values.firstWhere((one) => one.kind == 'pair');
    for (var i = 0; i < 40; i++) {
      final before = line.entries.length;
      final watch = Stopwatch()..start();
      chat.send('Message $i');
      await until(() => line.entries.length > before, 'the server has it');
      final wait = Duration(microseconds: i * 250);
      while (watch.elapsed < wait) {
        await Future<void>.delayed(Duration.zero);
      }
      t = await t.restart();
      await t.ready();
    }
    final again = t.chatWith(ann);
    await again.open();
    await until(
      () => again.texts.lastOrNull == 'Message 39',
      'the last one is there',
    );
    expect(again.texts.toSet(), hasLength(again.texts.length));
  });

  for (final (what, name, text) in [
    ('group name', 'n' * 101, 'Hi'),
    ('first message', 'Trip', 'm' * 8001),
  ]) {
    test('a $what that is too long does not keep the rest away', () async {
      final a = signIn(ann), t = signIn(tess), b = signIn(bo);
      final (_, there) = await talk(a, t);
      await b.ready();
      final group = a.direct.newGroup({tess.id, bo.id}, name: name);
      await group.open();
      group.send(text);
      await until(
        () => server.lines.values.any((one) => one.kind == 'group'),
        'the server has the group',
      );
      await until(
        () =>
            group.texts.isNotEmpty ||
            group.outgoing.singleOrNull?.state == OutgoingState.refused,
        'the first message is through or refused',
      );
      await a.close();
      there.send('While closed');
      await there.shows(['Hello', 'While closed']);
      final again = await a.restart();
      await until(() => again.direct.chats.length == 2, 'both are there');
      final after = again.chatWith(tess);
      await after.open();
      await after.shows(['Hello', 'While closed']);
    });
  }

  test(
    'a start that the app did not finish does not keep the rest away, and the '
    'person hears what is missing',
    () async {
      final a = signIn(ann), t = signIn(tess);
      final (chat, there) = await talk(a, t);
      // Or this app could still finish it itself.
      a.goOffline();
      // As a crash leaves it, after the server took the conversation.
      await a.direct.store.setNote(
        name: 'new_conversations',
        text: jsonEncode({
          'nonce': {
            'kind': 'pair',
            'user_ids': [tess.id],
            'name': '',
            'texts': [
              {'id': randomId(), 'body': 'm' * 8001},
              {'id': randomId(), 'body': 'Short'},
            ],
            'id': chat.id,
          },
        }),
      );
      await a.close();
      a.goOnline();
      there.send('While closed');
      await there.shows(['Hello', 'While closed']);
      final again = await a.restart();
      await there.shows(['Hello', 'While closed', 'Short']);
      expect(again.problems.single, contains('too long'));
    },
  );

  group('with a key store that fails when the sign-in is noted', () {
    /// Starts the app again, and waits until it saves which sign-in it was.
    Future<(DirectApp, Completer<void>)> restart() async {
      final a = signIn(ann);
      await a.ready();
      await a.close();
      final keys = a.disk.messageKey;
      final secret = jsonDecode(keys.saved!) as Json;
      keys.saved = jsonEncode({'key': secret['key']});
      final hold = keys.hold = Completer<void>();
      keys.log.clear();
      final again = await a.restart();
      await until(() => keys.log.contains('save'), 'it saves');
      return (again, hold);
    }

    test('signing out still erases everything', () async {
      final (app, hold) = await restart();
      final closing = app.close(erases: true);
      hold.completeError(const SecretStoreException());
      await closing;
      expect(Directory('${app.disk.folder.path}/direct').listSync(), isEmpty);
      expect(app.disk.messageKey.saved, isNull);
    });

    test('the messages work, and it is noted later', () async {
      final (app, hold) = await restart();
      final keys = app.disk.messageKey..hold = null;
      hold.completeError(const SecretStoreException());
      await app.ready();
      expect(keys.saved, isNot(contains('session')));
      app.goOnline();
      await until(() => keys.saved!.contains('session'), 'it is noted');
    });
  });

  test('only the person signing out erases what is stored', () async {
    final a = signIn(ann), t = signIn(tess);
    await talk(a, t);
    final files = Directory('${a.disk.folder.path}/direct');
    await a.close();
    expect(files.listSync(), isNotEmpty);
    expect(a.disk.messageKey.saved, isNotNull);
    final again = await a.restart();
    await again.ready();
    await again.close(erases: true);
    expect(files.listSync(), isEmpty);
    expect(a.disk.messageKey.saved, isNull);
  });

  test('without a key store there are no private messages', () async {
    final a = signIn(ann);
    a.disk.deviceKey.isBroken = true;
    await until(() => a.direct.access == DirectAccess.noKeyStore, 'it says so');
    expect(server.log.where((one) => one.contains('key-packages')), isEmpty);
  });

  test('a lost key means a new start, and the person hears it', () async {
    final a = signIn(ann), t = signIn(tess);
    await talk(a, t);
    await a.close();
    a.disk.messageKey.saved = null;
    final again = await a.restart();
    await until(() => again.problems.isNotEmpty, 'the person hears it');
    expect(again.problems.single, contains('key store'));
  });

  test('an older server has none', () async {
    server.isOld = true;
    final a = signIn(ann);
    await until(
      () => a.direct.access == DirectAccess.notOnServer,
      'it says so',
    );
    expect(a.disk.messageKey.saved, isNull);
  });
}
