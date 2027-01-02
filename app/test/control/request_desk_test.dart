import 'package:flutter_test/flutter_test.dart';
import 'package:null9/control/commands.dart';
import 'package:null9/control/request_desk.dart';

void main() {
  var now = Duration.zero;
  late RequestDesk desk;
  late List<String> floods;
  setUp(() {
    now = Duration.zero;
    floods = [];
    desk = RequestDesk(clock: () => now)
      ..keys = {hashOfKey('abcd-efgh'): 'box', hashOfKey('other'): 'script'};
  });
  ProgramRequest? read(String line) => desk.read(line, onFlood: floods.add);

  test('reads a command with the key of a program', () {
    expect(read('null9 1 abcdefgh mute'), (
      program: 'box',
      command: Command.mute,
      name: '',
    ));
    expect(read('null9 1 other join-open Büro 2'), (
      program: 'script',
      command: Command.joinOpen,
      name: 'Büro 2',
    ));
  });

  test('refuses everything else', () {
    for (final line in [
      '',
      'mute',
      'null9 1  mute',
      'null9 1 wrong mute',
      'null9 2 abcdefgh mute',
      'null9 1 abcdefgh',
      'null9 1 abcdefgh share',
      'null9 1 abcdefgh mute now',
      'null9 1 abcdefgh join',
      'null9 1 abcdefgh join ',
      'GET / HTTP/1.1\r',
      'POST /null9 1 abcdefgh mute',
    ]) {
      expect(read(line), isNull, reason: line);
    }
  });

  test('knows a list of commands that only the plan can make longer', () {
    expect(
      [for (final command in Command.values) command.word],
      [
        'mute',
        'unmute',
        'deafen',
        'undeafen',
        'leave',
        'join',
        'join-open',
        'sound',
        'cover',
        'uncover',
        'state',
      ],
    );
  });

  test('stops a program that sends too much, and no other', () {
    for (var i = 0; i < RequestDesk.mostRequests; i++) {
      expect(read('null9 1 abcdefgh mute'), isNotNull);
    }
    expect(floods, isEmpty);
    expect(read('null9 1 abcdefgh mute'), isNull);
    expect(read('null9 1 abcdefgh mute'), isNull);
    expect(floods, ['box'], reason: 'it is said once');
    expect(read('null9 1 other mute'), isNotNull);
    now += const Duration(hours: 1);
    expect(read('null9 1 abcdefgh mute'), isNull, reason: 'the person decides');
    desk.forgive('box');
    expect(read('null9 1 abcdefgh mute'), isNotNull);
  });

  test('counts commands that are wrong too', () {
    for (var i = 0; i <= RequestDesk.mostRequests; i++) {
      read('null9 1 abcdefgh nonsense');
    }
    expect(floods, ['box']);
  });

  test('has nothing against many commands over a long time', () {
    for (var i = 0; i < 500; i++) {
      now += const Duration(milliseconds: 250);
      expect(read('null9 1 abcdefgh state'), isNotNull);
    }
  });
}
