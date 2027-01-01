@TestOn('linux || windows')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/control/commands.dart';
import 'package:null9/control/control_place.dart';
import 'package:null9/control/program_door.dart';
import 'package:null9/control/request_desk.dart';

import '../activity/pipe_client.dart';

/// Real connections, as programs make them.
void main() {
  final keys = {hashOfKey('abcdefgh'): 'box'};
  late List<String> heard, floods;
  setUp(() {
    heard = [];
    floods = [];
  });

  Future<bool> open(ProgramDoor door) async {
    final isOpen = await door.open(
      onRequest: (request) async {
        heard.add(request.command.word);
        return request.command == Command.state ? 'in-call' : ProgramDoor.done;
      },
      onFlood: floods.add,
      onGone: () => fail('The door closed by itself'),
    );
    door.allow(keys);
    return isOpen;
  }

  group('on Linux', () {
    late Directory folder;
    late ProgramDoor door;
    late InternetAddress place;
    setUp(() {
      folder = Directory.systemTemp.createTempSync('control');
      final path = folder.path;
      door = _linuxDoor(path);
      place = InternetAddress(
        '$path/${ControlPlace.name}',
        type: InternetAddressType.unix,
      );
    });
    tearDown(() async {
      await door.close();
      folder.deleteSync(recursive: true);
    });

    /// What comes back until the app closes the connection.
    Future<String> send(List<int> bytes) async {
      final socket = await Socket.connect(place, 0);
      socket.add(bytes);
      final answer = await utf8
          .decodeStream(socket)
          .timeout(const Duration(seconds: 10));
      socket.destroy();
      return answer;
    }

    Future<String> ask(String line) => send(utf8.encode('$line\n'));

    test('answers a program with a key, and refuses all others', () async {
      expect(await open(door), isTrue);
      expect(await ask('null9 1 abcdefgh mute'), 'done\n');
      expect(await ask('null9 1 abcdefgh state'), 'in-call\n');
      expect(heard, ['mute', 'state']);
      expect(await ask('null9 1 wrong mute'), 'refused\n');
      door.allow(const {});
      expect(await ask('null9 1 abcdefgh mute'), 'refused\n');
      expect(heard, hasLength(2));
    });

    test('gives a page in a browser nothing', () async {
      await open(door);
      expect(_listeningPorts(), isEmpty);
      // So that the line above can fail.
      final port = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      expect(_listeningPorts(), hasLength(1));
      await port.close();
      // Even if a page could reach it, its request is no command.
      for (final request in [
        'GET /mute HTTP/1.1\r\nHost: localhost\r\n\r\nnull9 1 abcdefgh mute\n',
        'null9 1 abcdefgh mute HTTP/1.1\r\n\r\n',
        'POST / HTTP/1.1\r\n\r\nnull9 1 abcdefgh mute\n',
      ]) {
        expect(await send(utf8.encode(request)), 'refused\n');
      }
      expect(heard, isEmpty);
    });

    test('gives another user of the computer nothing', () async {
      await open(door);
      expect(folder.statSync().mode & 0x3F, 0);
      // The place itself turns them away too, should the folder ever be open.
      final isRoot =
          Process.runSync('id', ['-u']).stdout.toString().trim() == '0';
      if (!isRoot && !_maySudo()) {
        return markTestSkipped('Only root can be someone else');
      }
      const visit = '''
import os, socket, sys
os.setgid(65534)
os.setuid(65534)
one = socket.socket(socket.AF_UNIX)
one.settimeout(5)
try:
    one.connect(sys.argv[1])
    one.sendall(b"null9 1 abcdefgh mute\\n")
    print("got", one.recv(100))
except OSError as error:
    print("no", type(error).__name__)
''';
      Future<String> asOther() async => (await Process.run('/usr/bin/env', [
        if (!isRoot) ...['sudo', '-n'],
        'python3',
        '-c',
        visit,
        place.address,
      ])).stdout.toString().trim();
      expect(await asOther(), 'no PermissionError');
      Process.runSync('chmod', ['755', folder.path]);
      Process.runSync('chmod', ['777', place.address]);
      expect(await asOther(), anyOf("got b''", startsWith('no ')));
      expect(heard, isEmpty);
    });

    test('stays away from a folder that others can open', () async {
      Process.runSync('chmod', ['755', folder.path]);
      expect(await open(door), isFalse);
      expect(
        FileSystemEntity.typeSync(place.address),
        FileSystemEntityType.notFound,
      );
    });

    test('leaves the place to another copy, and takes it after it', () async {
      await open(door);
      final second = _linuxDoor(folder.path);
      expect(await open(second), isFalse);
      expect(await ask('null9 1 abcdefgh mute'), 'done\n');
      await door.close();
      expect(
        FileSystemEntity.typeSync(place.address),
        FileSystemEntityType.notFound,
      );
      expect(await open(second), isTrue);
      expect(await ask('null9 1 abcdefgh mute'), 'done\n');
      await second.close();
    });

    test('ends with whoever says nothing or too much', () async {
      await open(door);
      final silent = await Socket.connect(place, 0);
      final time = Stopwatch()..start();
      await silent.drain<void>();
      expect(time.elapsed, lessThan(const Duration(seconds: 5)));
      silent.destroy();
      expect(
        await send(List.filled(RequestDesk.longestLine + 1, 0x61)),
        'refused\n',
      );
      expect(await send([0xFF, 0xFE, 0x0A]), 'refused\n');
    });

    test('works in parts, and only once for each connection', () async {
      await open(door);
      final socket = await Socket.connect(place, 0);
      socket.add(utf8.encode('null9 1 abcd'));
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      socket.add(utf8.encode('efgh mute\nnull9 1 abcdefgh leave\n'));
      expect(await utf8.decodeStream(socket), 'done\n');
      socket.destroy();
      expect(heard, ['mute']);
    });

    test('a flood stops its program, and does not hold up the app', () async {
      await open(door);
      var longest = Duration.zero;
      final since = Stopwatch()..start();
      final beat = Timer.periodic(const Duration(milliseconds: 5), (_) {
        if (since.elapsed > longest) longest = since.elapsed;
        since.reset();
      });
      // From another isolate, as it comes from another program.
      await _floodFromElsewhere(place.address);
      beat.cancel();
      expect(floods, ['box']);
      expect(heard, hasLength(RequestDesk.mostRequests));
      // A call must not stutter.
      expect(longest, lessThan(const Duration(milliseconds: 250)));
      door.forgive('box');
      expect(await ask('null9 1 abcdefgh mute'), 'done\n');
    });
  }, skip: Platform.isLinux ? null : 'Only on Linux');

  group('on Windows', () {
    final name = 'null9-control-test-$pid';
    late ProgramDoor door;
    setUp(() => door = _windowsDoor(name));
    tearDown(() => door.close());

    Future<String> ask(String line) async {
      PipeClient? program;
      while (program == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        program = PipeClient.connect(name);
      }
      program.write(utf8.encode('$line\n'));
      // Reading waits, and this isolate has to give the answer.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final answer = utf8.decode(program.read());
      program.close();
      return answer;
    }

    test('answers a program with a key, and refuses all others', () async {
      expect(await open(door), isTrue);
      expect(await ask('null9 1 abcdefgh mute'), 'done\n');
      expect(await ask('null9 1 abcdefgh state'), 'in-call\n');
      expect(heard, ['mute', 'state']);
      expect(await ask('null9 1 wrong mute'), 'refused\n');
      expect(await ask('GET /mute HTTP/1.1\r'), 'refused\n');
      door.allow(const {});
      expect(await ask('null9 1 abcdefgh mute'), 'refused\n');
      expect(heard, hasLength(2));
    });

    test('leaves the place to another copy, and takes it after it', () async {
      await open(door);
      final second = _windowsDoor(name);
      expect(await open(second), isFalse);
      await door.close();
      expect(await open(second), isTrue);
      expect(await ask('null9 1 abcdefgh mute'), 'done\n');
      await second.close();
    });

    test('has room again after whoever says nothing', () async {
      await open(door);
      final silent = <PipeClient>[];
      final time = Stopwatch()..start();
      while (silent.length < 8 && time.elapsed < const Duration(seconds: 1)) {
        if (PipeClient.connect(name) case final one?) silent.add(one);
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(silent, hasLength(8));
      expect(await ask('null9 1 abcdefgh mute'), 'done\n');
      for (final one in silent) {
        one.close();
      }
    });
  }, skip: Platform.isWindows ? null : 'Only on Windows');
}

/// Apart from the rest, so that nothing here goes to the other isolate.
ProgramDoor _linuxDoor(String path) =>
    FarProgramDoor(() => LinuxControlPlace(path));
ProgramDoor _windowsDoor(String name) =>
    FarProgramDoor(() => WindowsControlPlace(name));

Future<void> _floodFromElsewhere(String path) =>
    Isolate.run(() => _flood(path));

Future<void> _flood(String path) async {
  final place = InternetAddress(path, type: InternetAddressType.unix);
  final time = Stopwatch()..start();
  while (time.elapsed < const Duration(seconds: 2)) {
    await Future.wait([
      for (var i = 0; i < 20; i++)
        () async {
          try {
            final socket = await Socket.connect(place, 0);
            socket.done.ignore();
            socket.add(utf8.encode('null9 1 abcdefgh mute\n'));
            await socket.drain<void>();
            socket.destroy();
          } on IOException {
            // Turned away.
          }
        }(),
    ]);
  }
}

/// As on the machines that build the app.
bool _maySudo() {
  try {
    return Process.runSync('sudo', ['-n', 'true']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// The TCP ports that this process listens on. Other tests open ports at the same time.
Set<String> _listeningPorts() {
  final own = <String>{};
  for (final open in Directory('/proc/self/fd').listSync(followLinks: false)) {
    try {
      final target = Link(open.path).targetSync();
      if (RegExp(r'^socket:\[(\d+)\]$').firstMatch(target) case final match?) {
        own.add(match[1]!);
      }
    } on FileSystemException {
      // The list names the file that read it, which is closed by now.
    }
  }
  return {
    for (final table in ['tcp', 'tcp6'])
      if (File('/proc/net/$table') case final file when file.existsSync())
        for (final line in file.readAsLinesSync().skip(1))
          if (line.trim().split(RegExp(r'\s+'))
              case [_, final at, _, '0A', _, _, _, _, _, final socket, ...]
              when own.contains(socket))
            at,
  };
}
