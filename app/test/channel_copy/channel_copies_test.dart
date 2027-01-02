import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/channel_copy/channel_copies.dart';

import '../fake_null9_api.dart';
import 'fake_copy_places.dart';
import 'page_check.dart';
import 'samples.dart';

const _offline = ApiException.offline;

/// A server whose answers a test can change or hold.
class _Api extends FakeNull9Api {
  /// What the next answers are in place of the right one.
  final problems = <ApiException>[];
  FutureOr<void> Function(String id)? onRead;

  /// What the messages wait for.
  Completer<void>? holdMessages;
  bool isShut = false;

  void _fail() {
    if (isShut) throw const ApiException(ApiProblem.notFound, 'Not found.');
    if (problems.isNotEmpty) throw problems.removeAt(0);
  }

  @override
  Future<MessagePage> messages(
    String channelId, {
    int? before,
    int? after,
    int? limit,
  }) async {
    await holdMessages?.future;
    _fail();
    return super.messages(
      channelId,
      before: before,
      after: after,
      limit: limit,
    );
  }

  @override
  Future<Uint8List> readFile(String fileId, {required int limit}) async {
    await onRead?.call(fileId);
    _fail();
    return super.readFile(fileId, limit: limit);
  }
}

void main() {
  late Directory root;
  late FakeCopyPlaces places;
  late _Api api;
  late DateTime now;
  final waits = <Duration>[];
  final made = <ChannelCopies>[];

  /// The app as it starts.
  ChannelCopies open() {
    final copies = ChannelCopies(
      api: api,
      owner: 'voice.example.org ann',
      myName: () => 'Ann',
      nameOf: (id, _) => id == benId ? 'Ben' : 'Someone',
      places: places,
      now: () => now,
      pause: (time) async => waits.add(time),
    );
    made.add(copies);
    return copies;
  }

  const channel = Channel(
    id: 'netcode',
    name: 'netcode',
    kind: ChannelKind.text,
    permissions: {},
  );

  Future<ChannelCopy> begin(
    ChannelCopies copies, {
    int? largest,
    DateTime? since,
  }) async {
    final size = await api.copySize('netcode', since: since, largest: largest);
    return copies.begin(
      channel,
      server: (id: 's1', name: 'nullHybrid'),
      size: size,
      largest: largest,
      hasEnd: false,
      parent: places.documents.path,
      nonce: 'nonce',
    );
  }

  String page(ChannelCopy copy, String name) =>
      File('${copy.folder}/$name').readAsStringSync();
  List<String> filesIn(ChannelCopy copy) => [
    for (final one in Directory(copy.folder).listSync(recursive: true))
      if (one is File) one.path.substring(copy.folder.length + 1),
  ]..sort();
  int announced() =>
      api.log.where((line) => line == 'announce copy netcode').length;

  setUp(() {
    root = Directory.systemTemp.createTempSync('copies');
    places = FakeCopyPlaces(root);
    now = DateTime(2026, 12, 30, 14, 31);
    waits.clear();
    final day = DateTime(2026, 12, 30, 14);
    SharedFile file(String id, String name, [int? size]) =>
        SharedFile(id: id, name: name, size: size ?? png.length);
    api = _Api()
      ..contents.addAll({
        'a': png,
        'b': png,
        'c': 'MZ this is a program'.codeUnits,
      })
      ..posted.clear()
      ..posted.addAll([
        messageAt(
          10,
          day,
          files: [file('a', 'map.png')],
          body: 'See <@$benId>',
        ),
        messageAt(11, day, replies: 1),
        messageAt(
          12,
          day,
          root: 'm11',
          files: [file('b', 'map.png')],
          body: 'Yes',
        ),
        messageAt(13, day, files: [file('c', 'run.exe', 20)]),
        messageAt(14, day, channelId: 'roadmap', body: 'Elsewhere'),
      ]);
  });
  tearDown(() {
    for (final copies in made) {
      copies.dispose();
    }
    made.clear();
    root.deleteSync(recursive: true);
  });

  test('saves messages, threads and files', () async {
    final copy = await begin(open());
    await copy.whenDone;
    expect(copy.stage, CopyStage.ready);
    expect(copy.folder, '${places.documents.path}/netcode, 30 December 2026');
    expect(filesIn(copy), [
      '2026-12.html', 'files.html', 'files/run.exe.saved', 'index.html', //
      'pictures.html', 'pictures/map (2).png', 'pictures/map.png',
      'threads.html',
    ]);
    final month = page(copy, '2026-12.html');
    expect(month, contains('@Ben'));
    expect(month, contains('pictures/map.png'));
    expect(month, isNot(contains('Elsewhere')));
    // The line about this copy came after it.
    expect(month, isNot(contains('saved a copy')));
    expect(File('${copy.folder}/pictures/map.png').readAsBytesSync(), png);
    for (final name in filesIn(copy).where((one) => one.endsWith('.html'))) {
      expectHarmless(page(copy, name));
    }
    // Nothing stays that says who or where.
    expect(Directory('${root.path}/state').listSync(), isEmpty);
  });

  test('asks for no file that someone cleared', () async {
    api.posted.add(
      messageAt(
        15,
        now.subtract(const Duration(minutes: 1)),
        files: const [
          SharedFile(id: 'd', name: 'old.zip', size: 9, isCleared: true),
        ],
      ),
    );
    final copy = await begin(open());
    await copy.whenDone;
    expect((copy.stage, copy.missing), (CopyStage.ready, 0));
    expect(api.log, isNot(contains('read d')));
    expect(page(copy, 'left-out.html'), contains('old.zip'));
  });

  test('tells the channel first, and saves nothing if that fails', () async {
    api.copyFailure = _offline;
    final copies = open();
    await expectLater(begin(copies), throwsA(isA<ApiException>()));
    expect(places.documents.listSync(), isEmpty);
    expect(api.log.where((one) => one.startsWith('read')), isEmpty);
    expect(copies.of('netcode'), isNull);

    api.copyFailure = null;
    final copy = await begin(copies);
    await copy.whenDone;
    final told = api.log.indexOf('announce copy netcode');
    expect(told, lessThan(api.log.indexOf('messages netcode')));
  });

  test('a second one can not begin while one runs', () async {
    api.holdMessages = Completer();
    final copies = open();
    var news = 0;
    copies.addListener(() => news++);
    final both = await Future.wait([begin(copies), begin(copies)]);
    // Before the first message is here.
    expect(news, greaterThan(0));
    expect(both.first, same(both.last));
    expect(await begin(copies), same(both.first));
    expect(announced(), 1);
    expect(places.documents.listSync(), hasLength(1));
    api.holdMessages!.complete();
    await both.first.whenDone;
    expect(both.first.stage, CopyStage.ready);
  });

  test('one that can not be written down says so, and can go on', () async {
    final state = File('${root.path}/state')..createSync();
    places.states = Directory('${state.path}/none');
    final copy = await begin(open());
    await copy.whenDone;
    expect(copy.stage, CopyStage.stopped);
    expect(copy.problem, contains("can't be written"));
    places.states = null;
    state.deleteSync();
    Directory('${root.path}/state/none').createSync(recursive: true);
    copy.goOn();
    await copy.whenDone;
    expect(copy.stage, CopyStage.ready);
    expect(announced(), 1);
  });

  test('never writes over what someone put into the folder', () async {
    late File own;
    api.onRead = (id) {
      if (id != 'b') return;
      own = File(
        '${places.documents.path}/netcode, 30 December 2026/pictures/map (2).png',
      )..writeAsStringSync('my own');
    };
    final copy = await begin(open());
    await copy.whenDone;
    expect(filesIn(copy), contains('pictures/map (3).png'));
    await copy.throwAway();
    expect(own.readAsStringSync(), 'my own');
  });

  test('never writes into a folder that is there already', () async {
    final there = Directory(
      '${places.documents.path}/netcode, 30 December 2026',
    )..createSync(recursive: true);
    final copy = await begin(open());
    await copy.whenDone;
    expect(copy.folder, '${there.path} (2)');
    expect(there.listSync(), isEmpty);
  });

  test('does not tell the channel if there can be no folder', () async {
    File(places.documents.path).createSync();
    await expectLater(begin(open()), throwsA(isA<FileSystemException>()));
    expect(announced(), 0);
  });

  test(
    'takes only what was there when it began, and in the time asked for',
    () async {
      api.posted.insert(0, messageAt(5, DateTime(2024), body: 'Very old'));
      api.onRead = (_) {
        if (api.posted.any((m) => m.body == 'Too new')) return;
        api.posted
          ..add(messageAt(500, now, body: 'Too new'))
          ..add(messageAt(501, now, body: 'New answer', root: 'm11'));
      };
      final copies = open();
      final copy = await begin(copies, since: DateTime(2026));
      // Before anything is read.
      api.posted.add(messageAt(400, now, body: 'New answer too', root: 'm11'));
      await copy.whenDone;
      expect(filesIn(copy), isNot(contains('2024-01.html')));
      expect(page(copy, '2026-12.html'), isNot(contains('oo new')));
      expect(page(copy, '2026-12.html'), isNot(contains('New answer')));
    },
  );

  test('takes all pages of what was decided before it began', () async {
    final day = DateTime(2026, 12, 30);
    FakeDecision decision(int seq, String line, {String messageId = 'gone'}) =>
        FakeDecision(
          seq: seq,
          channelId: 'netcode',
          messageId: messageId,
          by: benId,
          byName: 'Ben',
          at: day,
        )..line = line;
    api
      ..pageSize = 1
      ..decided.addAll([
        decision(900, 'After it began', messageId: 'm10'),
        decision(50, 'Of a message', messageId: 'm10'),
        decision(40, 'Without its message'),
        decision(3, 'From before that time'),
      ]);
    final copy = await begin(open());
    await copy.whenDone;
    final list = page(copy, 'decisions.html');
    expect(list, contains('Of a message'));
    expect(list, contains('Without its message'));
    expect(list, isNot(contains('After it began')));
    expect(list, isNot(contains('From before that time')));
    await copy.throwAway();
    expect(Directory(copy.folder).existsSync(), isFalse);
  });

  test('leaves out large files, and says so', () async {
    api.posted.add(
      messageAt(
        15,
        now,
        files: const [SharedFile(id: 'z', name: 'z.iso', size: 9000)],
      ),
    );
    final copy = await begin(open(), largest: 1000);
    await copy.whenDone;
    expect(api.log, isNot(contains('read z')));
    expect(page(copy, 'left-out.html'), contains('z.iso'));
    expect(copy.leftOut, 1);
    expect(copy.missing, 0);
  });

  test('a file that was deleted meanwhile is only missing', () async {
    api.contents.remove('b');
    final copy = await begin(open());
    await copy.whenDone;
    expect(copy.stage, CopyStage.ready);
    expect(copy.missing, 1);
    expect(copy.picturesDone, 1);
    expect(page(copy, '2026-12.html'), contains('it was deleted'));
  });

  test('a file that is not as long as the server said is not kept', () async {
    api.contents['b'] = png.sublist(0, 20);
    final copy = await begin(open());
    await copy.whenDone;
    expect(copy.missing, 1);
    expect(page(copy, '2026-12.html'), contains('it could not be read'));
    expect(filesIn(copy), isNot(contains('pictures/map (2).png')));
    expect(filesIn(copy).where((one) => one.endsWith('.part')), isEmpty);
  });

  test(
    'waits while there is no connection, longer each time, and goes on',
    () async {
      api.problems.addAll([_offline, _offline, _offline]);
      final stages = <CopyStage>[];
      final copies = open();
      copies.addListener(() => stages.add(copies.of('netcode')!.stage));
      final copy = await begin(copies);
      await copy.whenDone;
      expect(
        stages,
        containsAllInOrder([
          CopyStage.waiting,
          CopyStage.saving,
          CopyStage.ready,
        ]),
      );
      expect(waits, hasLength(3));
      expect(waits.last, greaterThan(waits.first));
      expect(announced(), 1);
    },
  );

  test('a server that asks for patience is no lost connection', () async {
    api.problems.add(const ApiException(ApiProblem.tooFast, 'Slow down.'));
    final stages = <CopyStage>{};
    final copies = open();
    copies.addListener(() => stages.add(copies.of('netcode')!.stage));
    final copy = await begin(copies);
    await copy.whenDone;
    expect(waits, hasLength(1));
    expect(stages, isNot(contains(CopyStage.waiting)));
  });

  group('after a stop', () {
    Future<ChannelCopy> stopped(ChannelCopies copies) async {
      final second = Completer<void>();
      final reached = Completer<void>();
      api.onRead = (id) {
        if (id != 'b') return null;
        reached.complete();
        return second.future;
      };
      final copy = await begin(copies);
      await reached.future;
      final stop = copy.stop();
      second.complete();
      await stop;
      api.onRead = null;
      return copy;
    }

    test('it says how far it came, and has pages of what is there', () async {
      final copy = await stopped(open());
      expect(copy.stage, CopyStage.stopped);
      expect(copy.percent, inInclusiveRange(1, 99));
      expect(page(copy, 'index.html'), contains('not complete'));
      expect(
        page(copy, '2026-12.html'),
        contains('the copy was stopped before'),
      );
    });

    test(
      'it goes on, without telling the channel or loading files again',
      () async {
        final copy = await stopped(open());
        api.log.clear();
        api.posted.add(messageAt(600, now, body: 'Too new'));
        copy.goOn();
        await copy.whenDone;
        expect(copy.stage, CopyStage.ready);
        expect(api.log.where((line) => line.startsWith('read ')), [
          'read b',
          'read c',
        ]);
        expect(announced(), 0);
        expect(page(copy, 'index.html'), isNot(contains('not complete')));
        expect(page(copy, '2026-12.html'), isNot(contains('Too new')));
      },
    );

    test('it also goes on after the app started again', () async {
      await stopped(open());
      api.log.clear();
      final copies = open();
      await copies.look('netcode');
      final copy = copies.of('netcode')!;
      expect(copy.stage, CopyStage.stopped);
      expect(copy.percent, inInclusiveRange(1, 99));
      expect(copy.mayGoOn, isTrue);
      copy.goOn();
      await copy.whenDone;
      expect(copy.stage, CopyStage.ready);
      expect(api.log.where((line) => line.startsWith('read ')), [
        'read b',
        'read c',
      ]);
      expect(announced(), 0);
      expect(filesIn(copy), contains('pictures/map (2).png'));
    });

    test('another person on this device sees nothing of it', () async {
      await stopped(open());
      final other = ChannelCopies(
        api: api,
        owner: 'voice.example.org tess',
        myName: () => 'Tess',
        nameOf: (_, _) => '',
        places: places,
      );
      made.add(other);
      await other.look('netcode');
      expect(other.of('netcode'), isNull);
    });

    test('after a day it is too late', () async {
      final copy = await stopped(open());
      expect(copy.mayGoOn, isTrue);
      now = now.add(const Duration(hours: 25));
      expect(copy.mayGoOn, isFalse);
    });

    test('it can be thrown away, with nothing else in the folder', () async {
      final copies = open();
      final copy = await stopped(copies);
      final own = File('${copy.folder}/my notes.txt')..createSync();
      await copy.throwAway();
      expect(copies.of('netcode'), isNull);
      expect(filesIn(copy), ['my notes.txt']);
      own.deleteSync();
      expect(Directory('${root.path}/state').listSync(), isEmpty);
    });

    test('a file that is gone from the folder is loaded again', () async {
      final copy = await stopped(open());
      File('${copy.folder}/pictures/map.png').deleteSync();
      copy.goOn();
      await copy.whenDone;
      expect(
        filesIn(copy).where((one) => one.startsWith('pictures/')),
        hasLength(2),
      );
    });

    test('a file that is gone counts once, however often it tries', () async {
      final copy = await stopped(open());
      File('${copy.folder}/pictures/map.png').deleteSync();
      api.onRead = (_) =>
          throw const ApiException(ApiProblem.signedOut, 'Signed out.');
      for (var tries = 0; tries < 3; tries++) {
        copy.goOn();
        await copy.whenDone;
        expect(copy.bytes, 0);
      }
    });

    test('nothing is found if its first line can not be read', () async {
      await stopped(open());
      final state = Directory('${root.path}/state').listSync().single as File;
      final lines = state.readAsLinesSync();
      state.writeAsStringSync(['cut off', ...lines.skip(1)].join('\n'));
      final copies = open();
      await copies.look('netcode');
      expect(copies.of('netcode'), isNull);
    });

    test('what is left behind can not lead out of the folder', () async {
      final copy = await stopped(open());
      final outside = File('${root.path}/precious.txt')..writeAsStringSync('x');
      final state = Directory('${root.path}/state').listSync().single as File;
      state.writeAsStringSync(
        '{"file":"b","folder":"pictures","name":"../../../precious.txt"}\n'
        '{"file":"c","folder":"..","name":"precious.txt"}\nnot json\n',
        mode: FileMode.append,
      );
      final copies = open();
      await copies.look('netcode');
      await copies.of('netcode')!.throwAway();
      expect(outside.existsSync(), isTrue);
      expect(Directory(copy.folder).existsSync(), isFalse);
    });
  });

  test(
    'someone who can no longer read the channel keeps what there is',
    () async {
      api.onRead = (id) {
        if (id == 'b') api.isShut = true;
      };
      final copies = open();
      final copy = await begin(copies);
      await copy.whenDone;
      expect(copy.stage, CopyStage.shut);
      expect(page(copy, 'index.html'), contains('not complete'));
      expect(filesIn(copy), contains('pictures/map.png'));
      copies.forget(copy);
      expect(copies.of('netcode'), isNull);
      expect(filesIn(copy), contains('pictures/map.png'));
    },
  );

  test('a folder that can not be written stops it, and it can go on', () async {
    api.onRead = (id) {
      if (id != 'b') return;
      Directory('${places.documents.path}/netcode, 30 December 2026/pictures')
          .deleteSync(recursive: true);
      File('${places.documents.path}/netcode, 30 December 2026/pictures')
          .createSync();
    };
    final copy = await begin(open());
    await copy.whenDone;
    expect(copy.stage, CopyStage.stopped);
    expect(copy.problem, contains("can't be written"));
  });

  test('signing out stops it', () async {
    api.onRead = (id) {
      if (id == 'b') {
        throw const ApiException(ApiProblem.signedOut, 'Signed out.');
      }
    };
    final copy = await begin(open());
    await copy.whenDone;
    expect(copy.stage, CopyStage.stopped);
  });

  test('20,000 messages with 500 pictures', () async {
    final day = DateTime(2026, 6);
    api
      ..pageSize = 100
      ..posted.clear()
      ..posted.addAll([
        for (var n = 0; n < 20000; n++)
          messageAt(
            n + 1,
            day.add(Duration(minutes: 13 * n)),
            body: 'Message **$n** of https://a.example/$n',
            files: [
              if (n % 40 == 0)
                SharedFile(id: 'p$n', name: 'p.png', size: png.length),
            ],
          ),
      ])
      ..contents.addAll({for (var n = 0; n < 20000; n += 40) 'p$n': png});
    final copy = await begin(open());
    await copy.whenDone;
    expect(copy.stage, CopyStage.ready);
    expect(copy.missing, 0);
    expect((copy.messagesDone, copy.picturesDone), (20000, 500));
    expect(Directory('${copy.folder}/pictures').listSync(), hasLength(500));
    var found = 0;
    for (final file in Directory(copy.folder).listSync().whereType<File>()) {
      if (RegExp(r'\d{4}-\d\d\.html$').hasMatch(file.path)) {
        found += 'class="message"'.allMatches(file.readAsStringSync()).length;
      }
    }
    expect(found, 20000);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
