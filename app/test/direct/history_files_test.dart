import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/keys/messages.dart';
import 'package:null9/direct/direct_files.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/direct/history_files.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/random_id.dart';

import 'fake_direct_server.dart';
import 'synced_app.dart';

/// The files of older messages, which come along to a new device.
void main() {
  setUpAll(loadLibrary);

  late FakeDirectServer server;
  setUp(() {
    server = FakeDirectServer();
    final (every, most) = (HistoryFiles.every, HistoryFiles.most);
    HistoryFiles.every = const Duration(milliseconds: 20);
    final mayBeLate = DirectFiles.mayBeLate;
    DirectFiles.mayBeLate = Duration.zero;
    addTearDown(() => DirectFiles.mayBeLate = mayBeLate);
    addTearDown(() {
      HistoryFiles.every = every;
      HistoryFiles.most = most;
    });
  });

  DirectApp signIn(Account account, {String name = 'A device'}) =>
      DirectApp.signIn(server, account, name: name);

  OutgoingFile file(String name) => OutgoingFile(
    name: name,
    size: name.length,
    open: () => Stream.value(utf8.encode(name)),
  );

  /// Not all of the disk: temporary folders there can go while this looks.
  Set<String> kept(DirectApp app) {
    final direct = Directory('${app.disk.folder.path}/direct');
    return {
      for (final one in direct.listSync())
        if (one is Directory && one.path.endsWith('.files'))
          for (final file in one.listSync())
            if (file is File) file.path.split('/').last,
    };
  }

  /// Tess sent Ann [names], and the server deleted them once the PC had them. Then Ann let a
  /// laptop in. Answers also the ids, in the same order.
  Future<(DirectApp, DirectApp, List<String>)> setting(
    List<String> names,
  ) async {
    final pc = signIn(ann, name: 'PC'), t = signIn(tess);
    final (chat, there) = await talk(pc, t);
    for (final name in names) {
      there.send('Message with $name', files: [file(name)]);
    }
    final texts = ['Hello', for (final name in names) 'Message with $name'];
    await chat.shows(texts);
    await until(() => server.files.isEmpty, 'the server has none any more');
    final ids = [
      for (final text in texts.skip(1)) chat.message(text).files.single.id,
    ];
    final laptop = signIn(ann, name: 'Laptop');
    await approve(pc, laptop);
    await until(
      () => server.lines.values.every(
        (line) =>
            !line.people.contains(ann.id) ||
            line.members.contains(laptop.device.sessionId),
      ),
      'it is let in',
    );
    return (pc, laptop, ids);
  }

  Future<void> copyTo(
    DirectApp pc,
    DirectApp laptop, {
    bool withFiles = true,
  }) => pc.direct.copyTo(pc.own(laptop), withFiles: withFiles);

  Future<void> has(DirectApp app, List<String> ids) => until(
    () => kept(app).containsAll(ids),
    'the files are there',
    () =>
        '${kept(app)} of $ids, ${app.problems}, on the server '
        '${server.files.keys}',
  );

  DirectCopy? copyOn(DirectApp app, DirectCopyState state) =>
      app.direct.copies.where((one) => one.state == state).firstOrNull;

  test('files that the server deleted come along', () async {
    final names = ['photo.png', 'Voice message.ogg', 'notes.txt'];
    final (pc, laptop, ids) = await setting(names);
    final there = await pc.direct.filesToCopy();
    expect((there.files, there.size), (3, names.join().length));

    await copyTo(pc, laptop);
    await has(laptop, ids);
    await until(() => server.files.isEmpty, 'nothing stays on the server');
    await until(
      () => copyOn(laptop, DirectCopyState.received)?.files == 3,
      'it says so',
    );
    await until(
      () => copyOn(pc, DirectCopyState.sent)?.files == 3,
      'the PC says so too',
    );
    await pc.close();
    await laptop.chatWith(tess).open();
    for (final (at, name) in names.indexed) {
      final bytes = await laptop.direct.readFile(ids[at], limit: 100);
      expect(utf8.decode(bytes), name);
    }
    expect(laptop.problems + pc.problems, isEmpty);
  });

  test('only the messages, if the person says so', () async {
    final (pc, laptop, ids) = await setting(['notes.txt']);
    await copyTo(pc, laptop, withFiles: false);
    await until(
      () => copyOn(laptop, DirectCopyState.received) != null,
      'the messages are there',
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(kept(laptop), isNot(contains(ids.single)));
    // It can still be had later.
    await copyTo(pc, laptop);
    await has(laptop, ids);
  });

  test('the server gets nothing that it can read', () async {
    final (pc, laptop, ids) = await setting(['a secret.txt']);
    laptop.goOffline();
    await copyTo(pc, laptop);
    await until(() => server.files.length == 2, 'both are on the server');
    for (final sealed in server.files.values) {
      expect(latin1.decode(sealed), isNot(contains('secret')));
    }
    // Nor does it hear which older file it is.
    expect(server.files.keys, isNot(contains(ids.single)));
    laptop.goOnline();
    await has(laptop, ids);
  });

  test('a device that closes halfway goes on later', () async {
    final (pc, laptop, ids) = await setting([
      for (var i = 0; i < 14; i++) 'file $i',
    ]);
    laptop.goOffline();
    var uploads = 0;
    pc.api.onFile = () {
      // The messages come first.
      if (++uploads == 5) pc.goOffline();
    };
    await copyTo(pc, laptop);
    await until(() => uploads >= 5, 'it was cut off');
    final again = await pc.restart();
    expect(again.device.isOnline, isFalse);
    again.goOnline();
    await until(
      () => copyOn(again, DirectCopyState.sendingFiles) != null,
      'it goes on',
      () => '${again.direct.copies.map((one) => one.state)}',
    );
    await until(
      () => copyOn(again, DirectCopyState.sent) != null,
      'all are on the server',
    );
    laptop.goOnline();
    var loads = 0;
    laptop.api.onFile = () {
      if (++loads == 4) laptop.goOffline();
    };
    await until(() => loads >= 4, 'it was cut off too');
    final there = await laptop.restart();
    there.goOnline();
    await has(there, ids);
    await until(() => server.files.isEmpty, 'nothing stays');
  });

  test('a damaged file is missing, and can come again', () async {
    final (pc, laptop, ids) = await setting(['one', 'two']);
    laptop.goOffline();
    await copyTo(pc, laptop);
    await until(
      () => copyOn(pc, DirectCopyState.sent) != null,
      'all are on the server',
    );
    // The messages, then the newest file.
    final damaged = server.files.keys.elementAt(1);
    server.files[damaged] = [...server.files[damaged]!]..last ^= 1;
    laptop.goOnline();
    await has(laptop, [ids.first]);
    await until(() => server.files.isEmpty, 'nothing stays');
    final chat = laptop.chatWith(tess);
    await chat.open();
    await chat.shows(['Hello', 'Message with one', 'Message with two']);
    expect(kept(laptop), isNot(contains(ids.last)));
    expect(kept(pc), containsAll(ids));
    bool isGone() => chat.message('Message with two').files.single.isGone;
    await until(isGone, 'it says that it is missing');
    expect(chat.message('Message with one').files.single.isGone, isFalse);

    await copyTo(pc, laptop);
    await has(laptop, ids);
    await until(() => !isGone(), 'it is there');
  });

  test('a file that no message names is not kept', () async {
    final (pc, laptop, _) = await setting(['one']);
    final own = server.lines.values
        .firstWhere(
          (line) => line.kind == 'own' && line.people.contains(ann.id),
        )
        .id;
    final other = randomId();
    final sentAs =
        ((await pc.api.askDirect(
                  'POST',
                  '/conversations/$own/files',
                  body: {'size': 3},
                ))!
                as Json)['id']
            as String;
    await pc.api.uploadFile(sentAs, 3, Stream.value([1, 2, 3]));
    await pc.direct.store.sendCopiedFiles(
      own: own,
      other: '${ann.id}:${laptop.device.sessionId}',
      files: [CopiedFile(id: other, sentAs: sentAs)],
      now: DateTime.now().millisecondsSinceEpoch,
    );
    await copyTo(pc, laptop, withFiles: false);
    await until(() => server.files.isEmpty, 'it was dropped');
    expect(kept(laptop), isNot(contains(other)));
    expect(kept(laptop), isNot(contains(sentAs)));
  });

  test('the next ones wait until there is space', () async {
    final (pc, laptop, ids) = await setting(['one', 'two', 'three']);
    HistoryFiles.most = 30;
    laptop.goOffline();
    await copyTo(pc, laptop);
    await until(
      () => copyOn(pc, DirectCopyState.sendingFiles)?.isWaiting == true,
      'it waits',
    );
    // The messages and one file.
    expect(server.files.length, 2);
    laptop.goOnline();
    await has(laptop, ids);
    await until(() => copyOn(pc, DirectCopyState.sent) != null, 'it is done');
  });

  test('a server without space does not hold up the messages', () async {
    final (pc, laptop, ids) = await setting(['one', 'two']);
    laptop.goOffline();
    server.mostFiles = 1;
    await copyTo(pc, laptop);
    laptop.goOnline();
    final chat = laptop.chatWith(tess);
    await chat.open();
    await chat.shows(['Hello', 'Message with one', 'Message with two']);
    expect(pc.problems + laptop.problems, isEmpty);
    // The messages are gone from there by now, so there is space for one at a time.
    await has(laptop, ids);
  });

  test('a file that the old device lost does not count', () async {
    final (pc, laptop, ids) = await setting(['one', 'two']);
    HistoryFiles.most = 1;
    laptop.goOffline();
    await copyTo(pc, laptop);
    await until(
      () => copyOn(pc, DirectCopyState.sendingFiles)?.isWaiting == true,
      'it waits',
    );
    await pc.direct.sealedFiles.remove([ids.first]);
    laptop.goOnline();
    await until(
      () => copyOn(pc, DirectCopyState.sent)?.files == 1,
      'only the other one went',
    );
    await has(laptop, [ids.last]);
  });

  test('the person can stop it', () async {
    final (pc, laptop, ids) = await setting(['one', 'two', 'three']);
    HistoryFiles.most = 30;
    laptop.goOffline();
    await copyTo(pc, laptop);
    await until(
      () => copyOn(pc, DirectCopyState.sendingFiles)?.isWaiting == true,
      'it waits',
    );
    await pc.direct.closeCopy(copyOn(pc, DirectCopyState.sendingFiles)!);
    expect(pc.direct.copies, isEmpty);
    laptop.goOnline();
    await has(laptop, [ids.last]);
    await until(() => server.files.isEmpty, 'nothing stays');
    final again = await pc.restart();
    await again.ready();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(again.direct.copies, isEmpty);
    expect(kept(laptop), isNot(contains(ids.first)));
  });
}
