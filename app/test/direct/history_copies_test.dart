import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/files/outgoing_file.dart';

import 'fake_direct_server.dart';
import 'synced_app.dart';

void main() {
  setUpAll(loadLibrary);

  late FakeDirectServer server;
  setUp(() => server = FakeDirectServer());

  DirectApp signIn(Account account, {String name = 'A device'}) =>
      DirectApp.signIn(server, account, name: name);

  Future<DirectCopy> copyOn(DirectApp app, DirectCopyState state) async {
    await until(
      () => app.direct.copies.any((one) => one.state == state),
      'there is one that is ${state.name}',
      () =>
          '${[for (final one in app.direct.copies) (one.state, one.problem)]}',
    );
    return app.direct.copies.firstWhere((one) => one.state == state);
  }

  /// Ann wrote with Tess on a PC, and then let a laptop in.
  Future<(DirectApp, DirectApp, DirectApp)> setting() async {
    final pc = signIn(ann, name: 'PC'), t = signIn(tess);
    final (chat, there) = await talk(pc, t);
    there.send('Hi Ann');
    await chat.shows(['Hello', 'Hi Ann']);
    final laptop = signIn(ann, name: 'Laptop');
    await approve(pc, laptop);
    await until(() => laptop.direct.chats.isNotEmpty, 'it is there');
    // The PC lets it in a little later, and it can't read what was sent before that.
    await until(
      () => server.lines.values.every(
        (line) =>
            !line.people.contains(ann.id) ||
            line.members.contains(laptop.device.sessionId),
      ),
      'it is let in',
    );
    return (pc, laptop, t);
  }

  test(
    'a new device gets the older messages once the person says so',
    () async {
      final (pc, laptop, t) = await setting();
      final offered = await copyOn(pc, DirectCopyState.offered);
      expect(offered.name, 'Laptop');
      final chat = laptop.chatWith(tess);
      await chat.open();
      t.chatWith(ann).send('Newer');
      await chat.shows(['Newer']);
      expect(chat.news, contains(DirectNewsKind.noOlder));
      expect(server.files, isEmpty);

      await pc.direct.copyTo(pc.own(laptop));
      await chat.shows(['Hello', 'Hi Ann', 'Newer']);
      expect(chat.news, isNot(contains(DirectNewsKind.noOlder)));
      final received = await copyOn(laptop, DirectCopyState.received);
      expect((received.name, received.messages), ('PC', 2));
      // Nothing is news, and nothing stays on the server.
      expect(laptop.arrived, ['Newer']);
      await until(() => server.files.isEmpty, 'the file is gone');

      await laptop.direct.closeCopy(received);
      expect(laptop.direct.copies, isEmpty);
      await pc.direct.closeCopy(await copyOn(pc, DirectCopyState.sent));
      expect(pc.direct.copies, isEmpty);
      expect(laptop.problems + pc.problems, isEmpty);
    },
  );

  test('what goes to the server can not be read there', () async {
    final (pc, laptop, _) = await setting();
    laptop.goOffline();
    await pc.direct.copyTo(pc.own(laptop));
    final sealed = latin1.decode(server.files.values.single);
    expect(sealed, isNot(contains('Hello')));
    expect(sealed, isNot(contains(tess.id)));
    laptop.goOnline();
    await copyOn(laptop, DirectCopyState.received);
  });

  test('the question stays until it is answered', () async {
    final (pc, laptop, _) = await setting();
    await copyOn(pc, DirectCopyState.offered);
    final again = await pc.restart();
    final offered = await copyOn(again, DirectCopyState.offered);
    await again.direct.closeCopy(offered);
    expect(again.direct.copies, isEmpty);
    final last = await again.restart();
    await until(() => last.direct.ownDevices.length == 2, 'it knows both');
    expect(last.direct.copies, isEmpty);
    // It can still be done from the list of devices.
    await until(
      () => last.own(laptop).state == OwnDeviceState.approved,
      'the laptop counts',
    );
    await last.direct.copyTo(last.own(laptop));
    await copyOn(laptop, DirectCopyState.received);
  });

  test('nobody is asked when there is nothing to copy', () async {
    final pc = signIn(ann);
    await pc.ready();
    final laptop = signIn(ann);
    await approve(pc, laptop);
    expect(pc.direct.copies, isEmpty);
  });

  test('a device that is not approved gets nothing', () async {
    final pc = signIn(ann), t = signIn(tess);
    await talk(pc, t);
    final stranger = signIn(ann);
    await until(
      () => stranger.direct.access == DirectAccess.notApproved,
      'it is there',
    );
    await expectLater(
      pc.direct.copyTo(
        OwnDevice(
          sessionId: stranger.device.sessionId,
          name: 'A device',
          state: OwnDeviceState.isNew,
        ),
      ),
      throwsA(isA<ApiException>()),
    );
    // Now it is in the own group, but nobody compared the code.
    await stranger.direct.askToBeApproved();
    await until(() => pc.direct.ownDevices.length == 2, 'it asks');
    await pc.direct.beginApproval(pc.own(stranger));
    await expectLater(
      pc.direct.copyTo(pc.own(stranger)),
      throwsA(isA<ApiException>()),
    );
    expect(server.files, isEmpty);
    expect(pc.direct.copies, isEmpty);
    expect(stranger.direct.copies, isEmpty);
  });

  test('sending that breaks off leaves the question', () async {
    final (pc, laptop, _) = await setting();
    await copyOn(pc, DirectCopyState.offered);
    pc.api.onFile = pc.goOffline;
    await expectLater(
      pc.direct.copyTo(pc.own(laptop)),
      throwsA(isA<ApiException>()),
    );
    await copyOn(pc, DirectCopyState.offered);
    expect(laptop.direct.copies, isEmpty);
    pc.api.onFile = null;
    pc.goOnline();
    await pc.direct.copyTo(pc.own(laptop));
    await copyOn(laptop, DirectCopyState.received);
  });

  test('loading that breaks off begins again', () async {
    final (pc, laptop, _) = await setting();
    laptop.api.onFile = laptop.goOffline;
    await pc.direct.copyTo(pc.own(laptop));
    await until(() => !laptop.device.isOnline, 'it began');
    await until(() => laptop.direct.copies.isEmpty, 'it gave up');
    final chat = laptop.chatWith(tess);
    await chat.open();
    expect(chat.texts, isEmpty);
    final again = await laptop.restart();
    again.goOnline();
    await copyOn(again, DirectCopyState.received);
    final after = again.chatWith(tess);
    await after.open();
    await after.shows(['Hello', 'Hi Ann']);
  });

  for (final (what, harm) in [
    ('damaged', (List<int> file) => file[file.length ~/ 2] ^= 1),
    ('cut short', (List<int> file) => file.removeLast()),
  ]) {
    test(
      'a copy that is $what is thrown away, and the person hears it',
      () async {
        final (pc, laptop, _) = await setting();
        laptop.goOffline();
        await pc.direct.copyTo(pc.own(laptop));
        harm(server.files.values.single);
        laptop.goOnline();
        final failed = await copyOn(laptop, DirectCopyState.failed);
        expect(failed.problem, contains('damaged'));
        await until(() => server.files.isEmpty, 'the file is gone');
        final chat = laptop.chatWith(tess);
        await chat.open();
        // The PC may let the laptop into the conversation only after the copy.
        await until(
          () => chat.news.contains(DirectNewsKind.noOlder),
          'it says that nothing older is there',
        );
        expect(chat.texts, isEmpty);
        await pc.direct.copyTo(pc.own(laptop));
        await chat.shows(['Hello', 'Hi Ann']);
      },
    );
  }

  test('so is one that the server deleted', () async {
    final (pc, laptop, _) = await setting();
    laptop.goOffline();
    await pc.direct.copyTo(pc.own(laptop));
    server.files.clear();
    laptop.goOnline();
    final failed = await copyOn(laptop, DirectCopyState.failed);
    expect(failed.problem, contains('not on the server'));
    await laptop.direct.closeCopy(failed);
    final again = await laptop.restart();
    await again.ready();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(again.direct.copies, isEmpty);
  });

  test('conversations that are over come along', () async {
    final pc = signIn(ann), t = signIn(tess), b = signIn(bo);
    await pc.ready();
    await t.ready();
    await b.ready();
    final group = pc.direct.newGroup({tess.id, bo.id}, name: 'Trip');
    await group.open();
    group.send('Where to?');
    await until(() => t.direct.chats.isNotEmpty, 'Tess has it');
    final there = t.direct.chats.single;
    await there.open();
    await there.accept();
    await there.shows(['Where to?']);
    there.send('The sea');
    await group.shows(['Where to?', 'The sea']);
    await group.leave(keepsMessages: true);
    final laptop = signIn(ann);
    await approve(pc, laptop);
    expect(laptop.direct.chats, isEmpty);

    await pc.direct.copyTo(pc.own(laptop));
    await until(
      () => laptop.direct.chats.any((one) => one.name.isNotEmpty),
      'it is there',
    );
    void check(DirectChat chat) {
      expect(chat.isGroup, isTrue);
      expect(chat.name, 'Trip');
      expect(chat.state, DirectState.closed);
      expect(chat.others.map((one) => one.name), contains('Tess'));
    }

    final chat = laptop.direct.chats.single;
    check(chat);
    await chat.open();
    expect(chat.texts, ['Where to?', 'The sea']);
    chat.markRead();
    await until(() => chat.unread == 0, 'it is read');
    // Also after a restart.
    final again = await laptop.restart();
    await until(
      () => again.direct.chats.any((one) => one.name.isNotEmpty),
      'it stays',
    );
    check(again.direct.chats.single);
  });

  test('a file in an older message can be opened', () async {
    final pc = signIn(ann), t = signIn(tess);
    final (chat, there) = await talk(pc, t);
    // The server has it no longer, so it comes from another device.
    await pc.direct.setConnectDirectly(true);
    await t.direct.setConnectDirectly(true);
    there.send(
      'Notes',
      files: [
        OutgoingFile(
          name: 'notes.txt',
          size: 5,
          open: () => Stream.value(utf8.encode('Notes')),
        ),
      ],
    );
    await chat.shows(['Hello', 'Notes']);
    final laptop = signIn(ann);
    await approve(pc, laptop);
    await pc.direct.copyTo(pc.own(laptop));
    await until(() => laptop.direct.chats.isNotEmpty, 'it is there');
    final copied = laptop.chatWith(tess);
    await copied.open();
    await copied.shows(['Hello', 'Notes']);
    final file = copied.message('Notes').files.single;
    await until(() => copied.devices.length == 3, 'the laptop is in');
    final bytes = await laptop.direct.readFile(file.id, limit: 100);
    expect(utf8.decode(bytes), 'Notes');
  });

  test('signing out does not wait for the rest', () async {
    final (pc, laptop, _) = await setting();
    laptop.goOffline();
    await pc.direct.copyTo(pc.own(laptop));
    Future<void>? closing;
    laptop.api.onFile = () => closing ??= laptop.close(erases: true);
    laptop.goOnline();
    await until(() => closing != null, 'it began');
    await closing;
    expect(laptop.problems, isEmpty);
  });
}
