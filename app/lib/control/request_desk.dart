import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'commands.dart';

/// The key of a program without the dashes that make it easier to read.
String bareKey(String key) => key.replaceAll('-', '');

/// What Null9 keeps of a key. A key is random and long, so nobody can guess it from this.
String hashOfKey(String key) =>
    sha256.convert(utf8.encode(bareKey(key))).toString();

/// One valid request.
typedef ProgramRequest = ({String program, Command command, String name});

/// Reads what programs send, and sorts out everything that the app need not hear about.
class RequestDesk {
  RequestDesk({Duration Function()? clock}) : _clock = clock ?? _runningClock();

  static Duration Function() _runningClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// Far more than anyone presses.
  static const mostRequests = 50;
  static const within = Duration(seconds: 10);

  /// In bytes, with the key and the name of a channel.
  static const longestLine = 600;

  final Duration Function() _clock;

  /// Which program each key belongs to, by [hashOfKey].
  Map<String, String> keys = const {};
  final _times = <String, Queue<Duration>>{};
  final _stopped = <String>{};

  /// Lets [program] go on after it sent too much.
  void forgive(String program) {
    _stopped.remove(program);
    _times.remove(program);
  }

  static final _line = RegExp(r'^null9 1 ([a-z0-9]*) ([a-z-]+)(?: (.+))?$');

  /// What [line] asks. Null is a refusal. Calls [onFlood] once if a program sends too much,
  /// and from then on refuses whatever it sends.
  ProgramRequest? read(
    String line, {
    required void Function(String program) onFlood,
  }) {
    final match = _line.firstMatch(line);
    if (match == null) return null;
    final program = keys[hashOfKey(match[1]!)];
    if (program == null || _stopped.contains(program)) return null;
    final now = _clock();
    final times = _times[program] ??= Queue();
    while (times.isNotEmpty && now - times.first > within) {
      times.removeFirst();
    }
    times.add(now);
    if (times.length > mostRequests) {
      _stopped.add(program);
      _times.remove(program);
      onFlood(program);
      return null;
    }
    final command = Command.fromWord(match[2]!);
    final name = match[3] ?? '';
    if (command == null || command.hasName != name.isNotEmpty) return null;
    return (program: program, command: command, name: name);
  }
}
