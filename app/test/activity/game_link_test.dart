import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/activity/game_activity.dart';
import 'package:null9/activity/game_link.dart';

import 'fake_game.dart';

void main() {
  late List<Object?> heard;
  late BytesBuilder sent;
  late bool isClosed;
  late GameLink link;

  setUp(() {
    heard = [];
    sent = BytesBuilder();
    isClosed = false;
    link = GameLink(
      send: sent.add,
      close: () => isClosed = true,
      onDetails: heard.add,
    );
  });

  List<(int, Object?)> answers() => readFrames(sent.takeBytes());

  test('greets a game, and keeps only text and the size of the party', () {
    link.receive(hello);
    final (kind, ready as Map) = answers().single;
    expect((kind, ready['cmd'], ready['evt']), (1, 'DISPATCH', 'READY'));

    link.receive(
      setActivity({
        'details': ' Ranked\u202E ',
        'state': 'In the lobby',
        'party': {
          'id': 'secret',
          'size': [2, 4],
        },
        'assets': {'large_image': 'https://example.org/a.png'},
        'secrets': {'join': 'secret'},
        'buttons': [
          {'label': 'Join', 'url': 'https://example.org'},
        ],
      }),
    );
    expect(
      heard.single,
      const GameDetails(
        details: 'Ranked',
        state: 'In the lobby',
        party: (size: 2, max: 4),
      ),
    );
    expect((answers().single.$2 as Map)['nonce'], 'n1');

    link.receive(setActivity(null));
    expect(heard.last, isNull);
    expect(isClosed, isFalse);
  });

  test('takes messages in any pieces', () {
    final all = [
      ...hello,
      ...setActivity({'state': 'a'}),
      ...frame(3, 'hi'),
    ];
    for (final byte in all) {
      link.receive([byte]);
    }
    expect(heard, [const GameDetails(state: 'a')]);
    expect(answers().map((answer) => answer.$1), [1, 1, 4]);
  });

  test('answers what it does not do', () {
    link.receive(hello);
    answers();
    link
      ..receive(frame(1, {'cmd': 'SUBSCRIBE', 'evt': 'ACTIVITY_JOIN'}))
      ..receive(frame(1, {'cmd': 'GET_GUILDS'}));
    final events = [for (final (_, body) in answers()) (body as Map)['evt']];
    expect(events, [null, 'ERROR']);
    expect(heard, isEmpty);
  });

  test('sends nothing back as it came', () {
    link.receive(hello);
    answers();
    final deep = nested(5000);
    link
      ..receive(
        frameOf(
          1,
          '{"cmd":"SET_ACTIVITY","nonce":"n1",'
          '"args":{"activity":{"state":" Lobby ","assets":$deep}}}',
        ),
      )
      ..receive(frameOf(1, '{"cmd":"SET_ACTIVITY","nonce":$deep}'))
      ..receive(frameOf(1, '{"cmd":"SUBSCRIBE","evt":$deep}'))
      ..receive(frameOf(1, '{"cmd":$deep}'));
    final [first, second, third, fourth] = [
      for (final (_, body) in answers()) body as Map,
    ];
    expect(first['data'], {'state': 'Lobby'});
    expect((second['nonce'], second['data']), (null, null));
    expect(third['data'], {'evt': null});
    expect((fourth['cmd'], fourth['evt']), (null, 'ERROR'));
    expect(isClosed, isFalse);
  });

  test('ends on any error, and lets nothing out', () {
    final link = GameLink(
      send: sent.add,
      close: () => isClosed = true,
      onDetails: (_) => throw StackOverflowError(),
    )..receive(hello);
    expect(isClosed, isFalse);
    link.receive(setActivity({'state': 'Lobby'}));
    expect(isClosed, isTrue);
  });

  test('ends with whoever does not keep to the rules', () {
    final tooLong = Uint8List(8)
      ..buffer.asByteData().setUint32(4, 1 << 30, Endian.little);
    for (final bad in <List<int>>[
      tooLong,
      setActivity({'state': 'before the greeting'}),
      frame(0, {'v': 2}),
      frame(9, null),
      [0, 0, 0, 0, 1, 0, 0, 0, 0xFF],
      [...hello, ...hello],
      [
        ...hello,
        ...frame(1, [1]),
      ],
      [...hello, ...frame(2, {})],
    ]) {
      isClosed = false;
      GameLink(
        send: sent.add,
        close: () => isClosed = true,
        onDetails: heard.add,
      ).receive(bad);
      expect(isClosed, isTrue, reason: '$bad');
    }
    expect(heard, isEmpty);
  });

  test('leaves out what makes no sense', () {
    for (final activity in <Map<String, Object?>>[
      {},
      {'details': 3, 'state': '\u200B', 'party': 'x'},
      {
        'party': {
          'size': [5, 4],
        },
      },
      {
        'party': {
          'size': [0, 0],
        },
      },
    ]) {
      expect(readDetails(activity), isNull, reason: jsonEncode(activity));
    }
    final long = readDetails({'state': 'é' * 500})!.state!;
    expect(long.runes, hasLength(128));
    expect(long, endsWith('…'));
  });

  test('keeps names in other scripts, on one line', () {
    expect(tidyLine('東京\n 2  Zoë'), '東京 2 Zoë');
    expect(tidyLine('a\uD800b'), 'ab');
    expect(tidyLine(' \u{E0041}\uFE0F '), isNull);
  });
}
