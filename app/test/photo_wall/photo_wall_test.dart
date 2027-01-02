import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/photo_wall/models.dart';
import 'package:null9/photo_wall/photo_wall.dart';

import '../fake_null9_api.dart';

void main() {
  late FakeNull9Api api;
  late PhotoWall wall;
  late DateTime now;
  var isOn = true;

  setUp(() {
    api = FakeNull9Api();
    now = DateTime(2026, 12, 30, 12);
    isOn = true;
    wall = PhotoWall(api, isOn: () => isOn, now: () => now);
  });
  tearDown(() => wall.dispose());

  const mark = WallMark(fileId: 'x', putBy: 'mako', putByName: 'Mako');

  /// A message with one picture on the wall, called after [name].
  Message hang(String name, {DateTime? at, bool isUp = true}) {
    final message = api.post(
      'netcode',
      name,
      at: at,
      files: [SharedFile(id: name, name: '$name.png', size: 1200)],
      wall: isUp ? [WallMark(fileId: name, putBy: 'mako')] : const [],
    );
    return message;
  }

  List<String>? names() => wall.of('s1')?.map((one) => one.file.id).toList();

  test('goes by the names of files, as the server does', () {
    bool fits(String name) =>
        fitsOnWall(SharedFile(id: 'f', name: name, size: 1));
    expect(
      ['a.PNG', 'b.jpeg', 'c.webm', 'd.b.mov'].map(fits),
      everyElement(true),
    );
    expect(['png', 'a.txt', 'b.png.exe', ''].map(fits), everyElement(false));
  });

  test('shows only the files of a message that are up', () {
    const files = [
      SharedFile(id: 'a', name: 'a.png', size: 1),
      SharedFile(id: 'b', name: 'b.png', size: 1),
      SharedFile(id: 'c', name: 'c.png', size: 1),
    ];
    final message = api.post(
      'netcode',
      '',
      files: files,
      wall: const [
        WallMark(fileId: 'c'),
        WallMark(fileId: 'a', isUp: false),
      ],
    );
    expect(picturesOnWall(message).single.file.id, 'c');
  });

  test('loads the newest first, and older ones after them', () async {
    api.wallPage = 2;
    ['a', 'b', 'c'].forEach(hang);
    await wall.load('s1');
    expect(names(), ['c', 'b']);
    expect(wall.hasMore('s1'), isTrue);
    await wall.loadOlder('s1');
    expect(names(), ['c', 'b', 'a']);
    expect(wall.hasMore('s1'), isFalse);
  });

  test('asks for older ones once at a time', () async {
    api.wallPage = 1;
    ['a', 'b', 'c'].forEach(hang);
    await wall.load('s1');
    await Future.wait([wall.loadOlder('s1'), wall.loadOlder('s1')]);
    expect(names(), ['c', 'b']);
  });

  test('takes in what is put up and taken off', () async {
    final a = hang('a');
    final b = hang('b', isUp: false);
    final c = hang('c');
    await wall.load('s1');
    wall.apply('s1', api.markWall(b.id, [const WallMark(fileId: 'b')]));
    expect(names(), ['c', 'b', 'a']);
    wall.apply('s1', api.markWall(c.id, const []));
    expect(names(), ['b', 'a']);
    await api.delete(a.id);
    wall.apply('s1', api.posted.first);
    expect(names(), ['b']);
  });

  test('leaves out an old one until its part is loaded', () async {
    api.wallPage = 1;
    final a = hang('a', isUp: false);
    hang('b');
    hang('c');
    await wall.load('s1');
    wall.apply('s1', api.markWall(a.id, [const WallMark(fileId: 'a')]));
    expect(names(), ['c']);
    await wall.loadOlder('s1');
    await wall.loadOlder('s1');
    expect(names(), ['c', 'b', 'a']);
  });

  test('goes on where it was when all that was loaded is gone', () async {
    api.wallPage = 1;
    hang('a');
    final b = hang('b');
    await wall.load('s1');
    wall.apply('s1', api.markWall(b.id, const []));
    expect(names(), isEmpty);
    await wall.loadOlder('s1');
    expect(names(), ['a']);
  });

  test('keeps what changes while it loads', () async {
    final a = hang('a');
    hang('b');
    api.holdWall = Completer();
    final loading = wall.load('s1');
    await pumpEventQueue();
    wall.apply('s1', api.markWall(a.id, const []));
    api.holdWall!.complete();
    await loading;
    expect(names(), ['b']);
  });

  test('loads as much again after a lost connection', () async {
    api.wallPage = 1;
    ['a', 'b', 'c'].forEach(hang);
    await wall.load('s1');
    await wall.loadOlder('s1');
    hang('d');
    wall.miss('s1');
    expect(wall.isStale('s1'), isTrue);
    await wall.load('s1');
    expect(wall.isStale('s1'), isFalse);
    expect(names(), ['d', 'c', 'b']);
  });

  test('says why it could not load, and tries again', () async {
    hang('a');
    api.failure = ApiException.offline;
    await wall.load('s1');
    expect(wall.problemOf('s1'), ApiException.offline);
    expect(names(), isNull);
    api.failure = null;
    await wall.load('s1');
    expect(wall.problemOf('s1'), isNull);
    expect(names(), ['a']);
  });

  test('gets as far as a picture that someone wants to see', () async {
    api.wallPage = 1;
    final a = hang('a');
    ['b', 'c', 'd'].forEach(hang);
    await wall.reach('s1', a);
    expect(names(), ['d', 'c', 'b', 'a']);
  });

  group('a year ago', () {
    test('is the first picture of that day', () async {
      hang('before', at: DateTime(2025, 12, 29, 23, 59));
      hang('first', at: DateTime(2025, 12, 30));
      hang('second', at: DateTime(2025, 12, 30, 20));
      hang('after', at: DateTime(2025, 12, 31));
      await wall.load('s1');
      expect(wall.yearAgo('s1')?.file.id, 'first');
    });

    test('is the next one once that is taken off', () async {
      final first = hang('first', at: DateTime(2025, 12, 30));
      hang('second', at: DateTime(2025, 12, 30, 20));
      await wall.load('s1');
      wall.apply('s1', api.markWall(first.id, const []));
      expect(wall.yearAgo('s1'), isNull);
      await pumpEventQueue();
      expect(wall.yearAgo('s1')?.file.id, 'second');
    });

    test('is nothing on 29 February', () async {
      now = DateTime(2028, 2, 29);
      hang('march', at: DateTime(2027, 3));
      await wall.load('s1');
      expect(wall.yearAgo('s1'), isNull);
    });

    test('is out of date the day after', () async {
      hang('first', at: DateTime(2025, 12, 30));
      await wall.load('s1');
      now = DateTime(2026, 12, 31);
      expect(wall.isStale('s1'), isTrue);
    });
  });

  group('news', () {
    PutUpPicture news(String message, String file, {String by = 'mako'}) =>
        PutUpPicture(
          serverId: 's1',
          channelId: 'netcode',
          messageId: message,
          file: SharedFile(id: file, name: '$file.png', size: 1),
          putBy: by,
          putByName: by,
        );

    test('come together for one message and person', () async {
      api.wallNewsList = [news('m1', 'a'), news('m1', 'b'), news('m2', 'c')];
      await wall.loadNews();
      expect(wall.news.map((one) => one.length), [2, 1]);
      await wall.sawNews(wall.news.first);
      expect(api.log, ['saw a b']);
      expect(wall.news.single.single.file.id, 'c');
    });

    test('are told of once', () async {
      final told = <PutUpPicture>[];
      final listening = wall.arrivals.listen(told.addAll);
      addTearDown(listening.cancel);
      api.wallNewsList = [news('m1', 'a')];
      await wall.loadNews();
      api.wallNewsList = [news('m1', 'a'), news('m2', 'b')];
      await wall.loadNews();
      await pumpEventQueue();
      expect(told.map((one) => one.file.id), ['a', 'b']);
    });

    test('go once the picture is taken off', () async {
      final message = hang('a');
      api.wallNewsList = [news(message.id, 'a')];
      await wall.loadNews();
      wall.apply('s1', message);
      expect(wall.news, hasLength(1));
      wall.apply('s1', api.markWall(message.id, const []));
      expect(wall.news, isEmpty);
    });

    test(
      'are not asked for without the switch, or on an older server',
      () async {
        api.wallNewsList = [news('m1', 'a')];
        isOn = false;
        await wall.loadNews();
        expect(wall.news, isEmpty);
        isOn = true;
        api.failure = const ApiException(ApiProblem.notFound, 'Not found.');
        await wall.loadNews();
        expect(wall.news, isEmpty);
      },
    );
  });

  test('compares marks by what they say', () {
    expect(mark, const WallMark(fileId: 'x', putBy: 'mako', putByName: 'Mako'));
    expect(mark, isNot(const WallMark(fileId: 'x', isUp: false)));
  });
}
