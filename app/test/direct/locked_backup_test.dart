import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/direct/locked_backup.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/own_login/models.dart';

import 'fake_direct_server.dart';
import 'synced_app.dart';

void main() {
  setUpAll(loadLibrary);

  late FakeDirectServer server;
  setUp(() => server = FakeDirectServer());

  DirectApp signIn(Account account, {String name = 'A device'}) =>
      DirectApp.signIn(server, account, name: name);

  FakeBackup? kept() => server.backups[ann.id];

  Future<void> isNow(DirectApp app, DirectBackupState state) => until(
    () => app.direct.backup.state == state,
    'the backup is ${state.name}',
    () =>
        '${app.direct.backup.state.name} ${app.direct.backup.problem} '
        '${app.problems}',
  );

  /// Waits until the server has another version than [old].
  Future<int> uploaded([int old = 0]) async {
    await until(
      () => (kept()?.index != null) && kept()!.version != old,
      'it is uploaded',
    );
    return kept()!.version;
  }

  /// Turns it on, and answers the code.
  Future<String> turnOn(DirectApp app) async {
    final old = kept()?.version ?? 0;
    final code = app.direct.makeBackupCode();
    await app.direct.turnOnBackup(code);
    await uploaded(old);
    await until(() => app.direct.backup.updatedAt != null, 'it shows');
    return code.text;
  }

  /// Ann wrote with Tess on a PC.
  Future<(DirectApp, DirectApp)> setting() async {
    final pc = signIn(ann, name: 'PC'), t = signIn(tess);
    final (chat, there) = await talk(pc, t);
    there.send('Hi Ann');
    await chat.shows(['Hello', 'Hi Ann']);
    return (pc, t);
  }

  /// Ann lost every device, and goes on with a new one.
  Future<DirectApp> startOver(DirectApp old) async {
    await old.close();
    final next = signIn(ann, name: 'New');
    await until(
      () => next.direct.access == DirectAccess.notApproved,
      'it is there',
    );
    await next.direct.startOver(const Password('secret'));
    await next.ready();
    return next;
  }

  Matcher refuses(String words) => throwsA(
    isA<ApiException>().having((it) => it.message, 'message', contains(words)),
  );

  /// As if the last time was long ago.
  Future<DirectApp> anHourLater(DirectApp app) async {
    await app.direct.store.setNote(name: 'backup_last', text: '1');
    return app.restart();
  }

  test(
    'the code brings everything back after losing the only device',
    () async {
      final (pc, t) = await setting();
      await isNow(pc, DirectBackupState.off);
      expect(pc.direct.backup.asks, isTrue);
      final code = await turnOn(pc);
      expect(code.split('-'), hasLength(8));
      expect(pc.direct.backup.asks, isFalse);

      final next = await startOver(pc);
      await isNow(next, DirectBackupState.locked);
      expect(next.direct.backup.asks, isTrue);
      final restored = await next.direct.restoreBackup(
        typed: code.toLowerCase().replaceAll('-', ' '),
      );
      expect(restored.messages, 2);
      expect(
        DateTime.now().difference(restored.newest!),
        lessThan(const Duration(minutes: 1)),
      );
      final chat = next.chatWith(tess);
      await chat.open();
      await chat.shows(['Hello', 'Hi Ann']);
      expect(next.arrived, isEmpty);
      expect(t.problems + next.problems, isEmpty);
    },
  );

  test('files that the server still has come back by themselves', () async {
    final (pc, t) = await setting();
    // The server keeps the file, because one device is away.
    final away = signIn(tess);
    await approve(t, away);
    final chat = pc.chatWith(tess);
    await until(() => chat.devices.length == 3, 'the other one is in');
    away.goOffline();
    t
        .chatWith(ann)
        .send(
          'Notes',
          files: [
            OutgoingFile(
              name: 'notes.txt',
              size: 5,
              open: () => Stream.value(utf8.encode('Notes')),
            ),
          ],
        );
    await chat.shows(['Hello', 'Hi Ann', 'Notes']);
    final id = chat.message('Notes').files.single.id;
    final code = await turnOn(pc);
    final next = await startOver(pc);
    await isNow(next, DirectBackupState.locked);
    expect(server.files.keys, contains(id));
    await next.direct.restoreBackup(typed: code);
    await until(
      () => next.disk.folder
          .listSync(recursive: true)
          .any((one) => one.path.endsWith(id)),
      'the file is there without asking for it',
    );
  });

  test('after that, nothing is added until there is a new code', () async {
    final (pc, _) = await setting();
    final old = await turnOn(pc);
    final version = kept()!.version;
    final next = await startOver(pc);
    await isNow(next, DirectBackupState.locked);
    await next.direct.restoreBackup(typed: old);
    await isNow(next, DirectBackupState.needsNewCode);
    expect(next.direct.backup.wasOpened, isTrue);
    expect(next.direct.backup.asks, isTrue);
    final again = await next.restart();
    await isNow(again, DirectBackupState.needsNewCode);
    expect(kept()!.version, version);

    final code = await turnOn(again);
    await isNow(again, DirectBackupState.on);
    final last = await startOver(again);
    await isNow(last, DirectBackupState.locked);
    await expectLater(
      last.direct.restoreBackup(typed: old),
      refuses("doesn't open"),
    );
    expect((await last.direct.restoreBackup(typed: code)).messages, 2);
  });

  test('a wrong code changes nothing, and nothing is replaced', () async {
    final (pc, _) = await setting();
    await turnOn(pc);
    final version = kept()!.version;
    final next = await startOver(pc);
    await isNow(next, DirectBackupState.locked);
    for (final wrong in [next.direct.makeBackupCode().text, 'no code']) {
      await expectLater(
        next.direct.restoreBackup(typed: wrong),
        refuses("doesn't open"),
      );
    }
    await expectLater(
      next.direct.turnOnBackup(next.direct.makeBackupCode()),
      refuses('There is a backup already'),
    );
    expect(next.direct.backup.state, DirectBackupState.locked);
    expect(next.direct.backup.part, isNull);
    final chat = next.chatWith(tess);
    await chat.open();
    expect(chat.texts, isEmpty);
    expect(kept()!.version, version);
  });

  test('the server can not read it, and never sees the code', () async {
    final (pc, _) = await setting();
    final code = await turnOn(pc);
    final everything = [
      for (final file in server.files.values) latin1.decode(file),
      latin1.decode(base64Decode(kept()!.index!)),
      jsonEncode(server.log),
    ].join();
    for (final word in ['Hello', 'Hi Ann', tess.id, ...code.split('-')]) {
      if (word.length > 4) expect(everything, isNot(contains(word)));
    }
    expect(everything, isNot(contains(code.replaceAll('-', ''))));
  });

  test('something new is added once an hour', () async {
    final (pc, t) = await setting();
    await turnOn(pc);
    final version = kept()!.version;
    t.chatWith(ann).send('Later');
    await until(() => pc.arrived.contains('Later'), 'it is there');
    final soon = await pc.restart();
    await isNow(soon, DirectBackupState.on);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(kept()!.version, version);
    final later = await anHourLater(soon);
    await uploaded(version);
    expect(kept()!.parts, hasLength(2));
    // Without anything new, nothing is sent.
    final now = kept()!.version;
    final last = await anHourLater(later);
    await isNow(last, DirectBackupState.on);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(kept()!.version, now);
  });

  test('every approved device adds to it, and can bring it back', () async {
    final (pc, t) = await setting();
    await turnOn(pc);
    final version = kept()!.version;
    final laptop = signIn(ann, name: 'Laptop');
    await approve(pc, laptop);
    await isNow(laptop, DirectBackupState.on);
    expect((await laptop.direct.restoreBackup()).messages, 2);
    await until(() => laptop.direct.chats.isNotEmpty, 'it is let in');
    pc.goOffline();
    t.chatWith(ann).send('Only there');
    await until(() => laptop.arrived.contains('Only there'), 'it is there');
    await anHourLater(laptop);
    await uploaded(version);
  });

  test('a device that is faster is not overwritten', () async {
    final (pc, t) = await setting();
    await turnOn(pc);
    t.chatWith(ann).send('Later');
    await until(() => pc.arrived.contains('Later'), 'it is there');
    final version = kept()!.version;
    server.beforeBackup = () => kept()!.version++;
    await anHourLater(pc);
    await until(() => kept()!.version == version + 2, 'it tried again');
  });

  test('turning it off deletes it, for every device', () async {
    final (pc, _) = await setting();
    await turnOn(pc);
    final laptop = signIn(ann, name: 'Laptop');
    await approve(pc, laptop);
    await isNow(laptop, DirectBackupState.on);
    await pc.direct.deleteBackup();
    expect(pc.direct.backup.state, DirectBackupState.off);
    expect(pc.direct.backup.asks, isFalse);
    expect(kept()!.index, isNull);
    expect(server.files, isEmpty);
    await isNow(laptop, DirectBackupState.off);
    final again = await anHourLater(laptop);
    await isNow(again, DirectBackupState.off);
    expect(kept()!.index, isNull);
  });

  test('a lost device is a reason for a new code', () async {
    final (pc, _) = await setting();
    await turnOn(pc);
    final phone = signIn(ann, name: 'Phone');
    await approve(pc, phone);
    await isNow(phone, DirectBackupState.on);
    await until(
      () => server.lines.values.every(
        (line) =>
            !line.people.contains(ann.id) ||
            line.members.contains(phone.device.sessionId),
      ),
      'it is let in everywhere',
    );
    await pc.direct.endDevice(pc.own(phone));
    await isNow(pc, DirectBackupState.needsNewCode);
    expect(pc.direct.backup.wasOpened, isFalse);
    expect(pc.direct.backup.asks, isTrue);
    await pc.direct.putOffBackup();
    expect(pc.direct.backup.asks, isFalse);
    final version = kept()!.version;
    final code = await turnOn(pc);
    await isNow(pc, DirectBackupState.on);
    expect(kept()!.version, greaterThan(version));
    final next = await startOver(pc);
    await isNow(next, DirectBackupState.locked);
    expect((await next.direct.restoreBackup(typed: code)).messages, 2);
  });

  test(
    'a new code that breaks off keeps the old backup until it is done',
    () async {
      final (pc, _) = await setting();
      await turnOn(pc);
      final version = kept()!.version;
      pc.api.onFile = pc.goOffline;
      await pc.direct.turnOnBackup(pc.direct.makeBackupCode());
      await until(() => !pc.device.isOnline, 'it began');
      expect(kept()!.version, version);
      // The old date would say that the new code opens it already.
      expect(pc.direct.backup.state, DirectBackupState.on);
      expect(pc.direct.backup.updatedAt, isNull);
      final again = await pc.restart();
      again.goOnline();
      await uploaded(version);
      await isNow(again, DirectBackupState.on);
      expect(kept()!.parts, hasLength(1));
    },
  );

  test('a device that looked too early looks again', () async {
    LockedBackup.every = const Duration(seconds: 1);
    addTearDown(() => LockedBackup.every = const Duration(hours: 1));
    final (pc, _) = await setting();
    await turnOn(pc);
    final laptop = signIn(ann, name: 'Laptop');
    await approve(pc, laptop);
    await isNow(laptop, DirectBackupState.on);
    // The laptop hears of the new key, while the server still has the old backup.
    final old = kept()!.index!;
    final version = kept()!.version;
    await pc.direct.turnOnBackup(pc.direct.makeBackupCode());
    await uploaded(version);
    await pc.close();
    final next = kept()!.index!;
    kept()!.index = old;
    await isNow(laptop, DirectBackupState.locked);
    // Until it has no other reason to look.
    await Future<void>.delayed(const Duration(seconds: 4));
    kept()!.index = next;
    await isNow(laptop, DirectBackupState.on);
  });

  test('a damaged part is refused, and the rest stays', () async {
    final (pc, t) = await setting();
    final code = await turnOn(pc);
    final version = kept()!.version;
    final first = kept()!.parts.single;
    t.chatWith(ann).send('Later');
    await until(() => pc.arrived.contains('Later'), 'it is there');
    final later = await anHourLater(pc);
    await uploaded(version);
    final second = kept()!.parts.firstWhere((id) => id != first);
    server.files[second]![100] ^= 1;
    final next = await startOver(later);
    await isNow(next, DirectBackupState.locked);
    await expectLater(
      next.direct.restoreBackup(typed: code),
      refuses('damaged'),
    );
    expect(next.direct.backup.state, DirectBackupState.locked);
    server.files[second]![100] ^= 1;
    final restored = await next.direct.restoreBackup(typed: code);
    final chat = next.chatWith(tess);
    await chat.open();
    await chat.shows(['Hello', 'Hi Ann', 'Later']);
    expect(restored.messages, 1);
  });

  test('a backup that nobody needs can be deleted without its code', () async {
    final (pc, _) = await setting();
    await turnOn(pc);
    final next = await startOver(pc);
    await isNow(next, DirectBackupState.locked);
    await next.direct.putOffBackup();
    expect(next.direct.backup.asks, isFalse);
    await next.direct.deleteBackup();
    expect(next.direct.backup.state, DirectBackupState.off);
    expect(kept()!.index, isNull);
  });

  test('deleting that broke off goes on later', () async {
    final (pc, _) = await setting();
    await turnOn(pc);
    final version = kept()!.version;
    await pc.direct.store.setNote(name: 'backup_deleted', text: '$version');
    final again = await pc.restart();
    await until(() => kept()!.index == null, 'it is gone');
    await again.close();
  });

  test('an old deletion leaves a newer backup alone', () async {
    final (pc, _) = await setting();
    await turnOn(pc);
    await pc.direct.store.setNote(name: 'backup_deleted', text: '0');
    final again = await pc.restart();
    await isNow(again, DirectBackupState.on);
    expect(kept()!.index, isNotNull);
  });

  test('a device that is not approved can do nothing with it', () async {
    final (pc, _) = await setting();
    final code = await turnOn(pc);
    final stranger = signIn(ann);
    await until(
      () => stranger.direct.access == DirectAccess.notApproved,
      'it is there',
    );
    expect(stranger.direct.backup.state, DirectBackupState.unknown);
    await expectLater(
      stranger.direct.restoreBackup(typed: code),
      throwsA(isA<ApiException>()),
    );
    await expectLater(
      stranger.direct.deleteBackup(),
      throwsA(isA<ApiException>()),
    );
    expect(kept()!.index, isNotNull);
  });

  test('a code from the library knows its groups', () {
    final code = ShownBackupCode();
    addTearDown(code.dispose);
    final groups = code.text.split('-');
    expect(code.isGroup(2, ' ${groups[2].toLowerCase()} '), isTrue);
    expect(code.isGroup(2, 'nope'), isFalse);
  });
}
