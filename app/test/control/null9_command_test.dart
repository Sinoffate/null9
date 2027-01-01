@TestOn('linux || windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/control/control_place.dart';
import 'package:null9/control/program_door.dart';
import 'package:null9/control/request_desk.dart';

/// Runs the real command of a built app, such as `null9 mute`, against the real door.
/// NULL9_COMMAND names the program. Nothing else on this computer may run Null9.
void main() {
  final command = Platform.environment['NULL9_COMMAND'];
  final reason = command == null ? 'NULL9_COMMAND names no built app' : null;
  late Directory folder;
  late File key;
  late ProgramDoor door;
  final heard = <String>[];

  setUp(() {
    heard.clear();
    folder = Directory.systemTemp.createTempSync('command');
    key = File('${folder.path}/key')..writeAsStringSync('abcd-efgh\r\n');
    if (Platform.isLinux) Process.runSync('chmod', ['600', key.path]);
    door = _door(folder.path);
  });
  tearDown(() async {
    await door.close();
    folder.deleteSync(recursive: true);
  });

  Future<void> open() async {
    final isOpen = await door.open(
      onRequest: (request) async {
        final (:command, :name, program: _) = request;
        heard.add([command.word, if (name.isNotEmpty) name].join(' '));
        return ProgramDoor.done;
      },
      onFlood: (_) {},
      onGone: () {},
    );
    expect(isOpen, isTrue);
    door.allow({hashOfKey('abcd-efgh'): 'box'});
  }

  /// Starts it with only what it needs, so that it could not even open a window.
  Future<(int, String, String)> run(
    List<String> arguments, {
    String? input,
    Map<String, String> environment = const {},
  }) async {
    final process = await Process.start(
      command!,
      arguments,
      environment: {
        if (Platform.isWindows)
          'SystemRoot': Platform.environment['SystemRoot']!
        else
          'XDG_RUNTIME_DIR': folder.path,
        ...environment,
      },
      includeParentEnvironment: false,
    );
    if (input != null) process.stdin.write(input);
    await process.stdin.close().catchError((_) {});
    final (code, out, problem) = await (
      process.exitCode,
      utf8.decodeStream(process.stdout),
      utf8.decodeStream(process.stderr),
    ).wait.timeout(const Duration(seconds: 30));
    return (code, out, problem);
  }

  test('does what it says, and answers in one word', () async {
    await open();
    final withKey = ['--key-file', key.path];
    expect(await run([...withKey, 'mute']), (0, 'done\n', ''));
    expect(await run([...withKey, 'join', 'Büro 2']), (0, 'done\n', ''));
    expect(await run(['mute'], environment: {'NULL9_KEY_FILE': key.path}), (
      0,
      'done\n',
      '',
    ));
    expect(await run(['--key-file', '-', 'leave'], input: 'abcd-efgh\n'), (
      0,
      'done\n',
      '',
    ));
    expect(heard, ['mute', 'join Büro 2', 'mute', 'leave']);
    door.allow(const {});
    expect(await run([...withKey, 'mute']), (1, 'refused\n', ''));
  }, skip: reason);

  test('says what is wrong, and starts no app', () async {
    final withKey = ['--key-file', key.path];
    final (code, out, problem) = await run([...withKey, 'mute']);
    expect((code, out), (2, ''));
    expect(problem, contains('Null9 does not run'));
    await open();
    for (final (arguments, words) in [
      (['mute'], 'Say where the key'),
      (['--key-file', '${folder.path}/none', 'mute'], 'could not be read'),
      (['mute', 'now'], 'Usage'),
      (['join'], 'Usage'),
    ]) {
      final (code, out, problem) = await run(arguments);
      expect((code, out), (2, ''), reason: '$arguments');
      expect(problem, contains(words));
    }
    if (Platform.isLinux) {
      Process.runSync('chmod', ['644', key.path]);
      final (code, _, problem) = await run([...withKey, 'mute']);
      expect(code, 2);
      expect(problem, contains('chmod 600'));
    }
    expect(heard, isEmpty);
  }, skip: reason);

  test('works within a tenth of a second', () async {
    await open();
    final times = <int>[];
    for (var i = 0; i < 21; i++) {
      final time = Stopwatch()..start();
      final (code, _, _) = await run(['--key-file', key.path, 'mute']);
      expect(code, 0);
      times.add(time.elapsedMilliseconds);
    }
    times.sort();
    // For the log of the build, which is the only place where it runs on Windows.
    // ignore: avoid_print
    print('null9 mute took $times ms');
    expect(times[times.length ~/ 2], lessThan(100));
  }, skip: reason);
}

/// Apart from the rest, so that nothing here goes to the other isolate.
ProgramDoor _door(String folder) => FarProgramDoor(
  () => Platform.isWindows ? WindowsControlPlace() : LinuxControlPlace(folder),
);
