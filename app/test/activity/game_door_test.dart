@TestOn('linux || windows')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/activity/game_activity.dart';
import 'package:null9/activity/game_door.dart';

import 'fake_game.dart';

/// Real connections. The game at the other end is this same process.
void main() {
  late StreamController<(int, GameDetails?)> heard;
  late StreamIterator<(int, GameDetails?)> news;
  setUp(() {
    heard = StreamController();
    news = StreamIterator(heard.stream);
  });

  /// Apart from the rest, so that nothing here goes to the other isolate.
  GameDoor farDoor(String path) =>
      BackgroundGameDoor(() => LinuxGameDoor(path));

  void onDetails(int process, GameDetails? details) =>
      heard.add((process, details));

  Future<(int, GameDetails?)> next() async {
    await news.moveNext().timeout(const Duration(seconds: 10));
    return news.current;
  }

  const lobby = GameDetails(state: 'Lobby');

  group('on Linux', () {
    late Directory folder;
    late LinuxGameDoor door;
    late InternetAddress place;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('door');
      door = LinuxGameDoor(folder.path);
      place = InternetAddress(
        '${folder.path}/discord-ipc-0',
        type: InternetAddressType.unix,
      );
    });
    tearDown(() async {
      await door.close();
      folder.deleteSync(recursive: true);
    });

    test('hears a game, and knows by itself which process it is', () async {
      await door.open(onDetails);
      final game = await Socket.connect(place, 0);
      final answers = StreamIterator(game);
      game.add(hello);
      expect(await answers.moveNext(), isTrue);
      expect(readFrames(answers.current).single.$1, 1);
      game.add(setActivity({'state': 'Lobby'}));
      expect(await next(), (pid, lobby));
      game.destroy();
      expect(await next(), (pid, null));
    });

    test('leaves the place to whoever has it, and takes it later', () async {
      final other = await ServerSocket.bind(place, 0);
      other.listen((socket) => socket.destroy());
      await door.open(onDetails);
      await door.close();
      expect(
        File(place.address).statSync().type,
        isNot(FileSystemEntityType.notFound),
      );
      await other.close();
      if (File(place.address).existsSync()) File(place.address).deleteSync();

      await door.open(onDetails);
      (await Socket.connect(place, 0)).destroy();
      await door.close();
      expect(
        FileSystemEntity.typeSync(place.address),
        FileSystemEntityType.notFound,
      );
    });

    test('takes the place of a program that crashed', () async {
      // Python leaves the socket behind, as a crash does.
      final made = await Process.run('python3', [
        '-c',
        'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])',
        place.address,
      ]);
      expect(made.exitCode, 0);
      await door.open(onDetails);
      (await Socket.connect(place, 0)).destroy();
    });

    test('stays away from a folder that others can open', () async {
      expect(Process.runSync('chmod', ['755', folder.path]).exitCode, 0);
      await door.open(onDetails);
      expect(
        FileSystemEntity.typeSync(place.address),
        FileSystemEntityType.notFound,
      );
    });

    test('works from an isolate of its own', () async {
      final far = farDoor(folder.path);
      await far.open(onDetails);
      await far.open(onDetails);
      while (!File(place.address).statSync().type.toString().contains('ock')) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final game = await Socket.connect(place, 0);
      game.add([
        ...hello,
        ...setActivity({'state': 'No'}),
      ]);
      game.add(setActivity({'state': 'Lobby'}));
      expect(await next(), (pid, lobby));
      await far.close();
      expect(
        FileSystemEntity.typeSync(place.address),
        FileSystemEntityType.notFound,
      );
      await far.open(onDetails);
      await far.close();
      game.destroy();
    });

    test('touches nothing that is not a socket', () async {
      File(place.address).writeAsStringSync('mine');
      await door.open(onDetails);
      expect(File(place.address).readAsStringSync(), 'mine');
    });
  }, skip: !Platform.isLinux);

  group('on Windows', () {
    final name = 'null9-test-$pid';
    final path = '\\\\.\\pipe\\$name';
    late WindowsGameDoor door;
    setUp(() => door = WindowsGameDoor(name));
    tearDown(() => door.close());

    /// The door looks for a game four times a second.
    Future<void> wait() => Future.delayed(const Duration(milliseconds: 700));

    test('hears a game, and knows by itself which process it is', () async {
      await door.open(onDetails);
      final game = File(path).openSync(mode: FileMode.append);
      game.writeFromSync(hello);
      await wait();
      final head = game.readSync(8);
      final body = game.readSync(head[4] | head[5] << 8);
      expect(readFrames(Uint8List.fromList([...head, ...body])).single.$1, 1);
      game.writeFromSync(setActivity({'state': 'Lobby'}));
      expect(await next(), (pid, lobby));
      game.closeSync();
      expect(await next(), (pid, null));
    });

    test('takes several games, one after another and at once', () async {
      await door.open(onDetails);
      for (var i = 0; i < 3; i++) {
        // Gone before the door looks.
        File(path).openSync(mode: FileMode.append).closeSync();
        await wait();
      }
      final games = <RandomAccessFile>[];
      for (var i = 0; i < 3; i++) {
        final game = File(path).openSync(mode: FileMode.append)
          ..writeFromSync([
            ...hello,
            ...setActivity({'state': 'Lobby'}),
          ]);
        games.add(game);
        expect(await next(), (pid, lobby));
        await wait();
      }
      for (final game in games) {
        game.closeSync();
      }
    });

    test('leaves the place to whoever has it, and takes it later', () async {
      final other = WindowsGameDoor(name);
      await other.open((_, _) => fail('This is not its game'));
      await door.open(onDetails);
      await other.close();
      expect(
        () => File(path).openSync(mode: FileMode.append),
        throwsA(isA<FileSystemException>()),
      );
      await door.open(onDetails);
      File(path).openSync(mode: FileMode.append)
        ..writeFromSync([
          ...hello,
          ...setActivity({'state': 'Lobby'}),
        ])
        ..closeSync();
    });
  }, skip: !Platform.isWindows);
}
