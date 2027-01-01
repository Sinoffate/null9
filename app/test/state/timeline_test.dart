import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/picture_words/outgoing_words.dart';
import 'package:null9/state/slow_wait.dart';
import 'package:null9/state/timeline.dart';

import '../fake_null9_api.dart';

void main() {
  late FakeNull9Api api;
  late Timeline timeline;
  setUp(() {
    api = FakeNull9Api();
    timeline = Timeline.channel(api, 'netcode');
    addTearDown(() => timeline.dispose());
  });

  List<String> bodies() => [for (final m in timeline.messages) m.body];

  test('loads the newest messages, then older ones', () async {
    api.pageSize = 2;
    for (final body in ['a', 'b', 'c', 'd', 'e']) {
      api.post('netcode', body);
    }
    await timeline.load();
    expect(bodies(), ['d', 'e']);
    expect(timeline.hasOlder, isTrue);
    await timeline.loadOlder();
    await timeline.loadOlder();
    expect(bodies(), ['a', 'b', 'c', 'd', 'e']);
    expect(timeline.hasOlder, isFalse);
  });

  test('shows a live message once', () async {
    await timeline.load();
    final message = api.post('netcode', 'Hello');
    timeline
      ..apply(message)
      ..apply(message);
    expect(bodies(), ['Hello']);
  });

  test('keeps an edit that arrives while the page is loading', () async {
    final old = api.post('netcode', 'old');
    api.holdPages = Completer();
    final loading = timeline.load();
    await pumpEventQueue();
    timeline.apply(await api.edit(old.id, 'new'));
    api.holdPages!.complete();
    await loading;
    expect(bodies(), ['new']);
  });

  test('ignores changes to messages further back than it has', () async {
    api.pageSize = 1;
    final old = api.post('netcode', 'old');
    api.post('netcode', 'newest');
    await timeline.load();
    timeline.apply(await api.edit(old.id, 'changed'));
    expect(bodies(), ['newest']);
  });

  test('drops a deleted message unless it has replies', () async {
    final alone = api.post('netcode', 'alone');
    final root = api.post('netcode', 'root');
    api.post('netcode', 'reply', root: root.id);
    await timeline.load();
    for (final id in [alone.id, root.id]) {
      await api.delete(id);
      timeline.apply(api.posted.firstWhere((m) => m.id == id));
    }
    expect(timeline.messages.single.id, root.id);
    expect(timeline.messages.single.isDeleted, isTrue);
  });

  test('counts each reply once', () async {
    final root = api.post('netcode', 'root');
    await timeline.load();
    final reply = api.post('netcode', 'reply', root: root.id);
    timeline
      ..noteReply(reply)
      ..noteReply(reply);
    expect(timeline.messages.single.replyCount, 1);
    expect(timeline.messages.single.lastReplyBy, benId);
  });

  test('says why it could not load', () async {
    api.failure = ApiException.offline;
    await timeline.load();
    expect(timeline.problem, ApiException.offline);
    api.failure = null;
    await timeline.load();
    expect(timeline.problem, isNull);
  });

  testWidgets('tries a failed load again by itself', (tester) async {
    api.failure = ApiException.offline;
    await timeline.load();
    expect(timeline.needsLoad, isTrue);
    api.failure = null;
    await tester.pump(const Duration(seconds: 10));
    expect(timeline.isLoaded, isTrue);
    expect(timeline.needsLoad, isFalse);
  });

  test('waits to be asked after older messages could not load', () async {
    api.pageSize = 1;
    api.post('netcode', 'old');
    api.post('netcode', 'new');
    await timeline.load();
    api.failure = ApiException.offline;
    await timeline.loadOlder();
    expect(timeline.olderProblem, ApiException.offline);
    api
      ..failure = null
      ..log.clear();
    await timeline.loadOlder();
    expect(api.log, isEmpty);
    await timeline.retryOlder();
    expect(bodies(), ['old', 'new']);
    expect(timeline.olderProblem, isNull);
  });

  test('drops an older page when everything was loaded again', () async {
    api.pageSize = 1;
    for (final body in ['a', 'b']) {
      api.post('netcode', body);
    }
    await timeline.load();
    final hold = api.holdPages = Completer();
    final older = timeline.loadOlder();
    await pumpEventQueue();
    api.holdPages = null;
    for (final body in ['missed', 'c']) {
      api.post('netcode', body);
    }
    await timeline.load();
    hold.complete();
    await older;
    expect(bodies(), ['c']);
    expect(timeline.hasOlder, isTrue);
    for (var n = 0; n < 3; n++) {
      await timeline.loadOlder();
    }
    expect(bodies(), ['a', 'b', 'missed', 'c']);
  });

  group('around a message', () {
    setUp(() {
      api.pageSize = 3;
      for (var n = 1; n <= 12; n++) {
        api.post('netcode', '$n');
      }
    });

    test('loads what is before and after it, then the rest', () async {
      await timeline.load();
      await timeline.loadAround(api.posted[4]);
      expect(bodies(), ['3', '4', '5', '6', '7', '8']);
      expect(timeline.target!.body, '5');
      expect((timeline.hasOlder, timeline.hasNewer), (true, true));
      await timeline.loadNewer();
      await timeline.loadNewer();
      await timeline.loadOlder();
      expect(bodies(), [for (var n = 1; n <= 12; n++) '$n']);
      expect((timeline.hasOlder, timeline.hasNewer), (false, false));
    });

    test('hides no gap when new messages arrive', () async {
      await timeline.loadAround(api.posted[4]);
      final live = api.post('netcode', 'live');
      timeline.apply(live);
      expect(bodies().last, '8');
      await timeline.load();
      expect(bodies(), ['11', '12', 'live']);
      expect(timeline.target, isNull);
    });

    test('stays with what is loaded when it is there', () async {
      await timeline.load();
      api.log.clear();
      await timeline.loadAround(api.posted.last);
      expect(api.log, isEmpty);
      expect(timeline.target!.body, '12');
    });

    test('waits to be asked after newer ones could not load', () async {
      await timeline.loadAround(api.posted[4]);
      api.failure = ApiException.offline;
      await timeline.loadNewer();
      expect(timeline.newerProblem, ApiException.offline);
      api
        ..failure = null
        ..log.clear();
      await timeline.loadNewer();
      expect(api.log, isEmpty);
      await timeline.retryNewer();
      expect(bodies().last, '11');
    });
  });

  group('sending with slow mode', () {
    const tooEarly = ApiException(
      ApiProblem.slowMode,
      'You can write again in 12 seconds.',
      waitSeconds: 12,
    );
    late SlowWait wait;
    setUp(() {
      wait = SlowWait(() => 30);
      timeline = Timeline.channel(api, 'netcode', wait: wait);
      addTearDown(wait.dispose);
    });

    test('starts the wait at once', () async {
      final sending = timeline.send('Hi');
      expect(wait.left, 30);
      await sending;
      expect(wait.left, 30);
    });

    test('gives the message back when the server says to wait', () async {
      api.failure = tooEarly;
      await timeline.send('Hi', comesBack: true);
      expect(timeline.pending, isEmpty);
      expect(wait.left, 12);
      expect(timeline.takeSlowed().single.body, 'Hi');
      expect(timeline.takeSlowed(), isEmpty);
    });

    test('says why when nothing can take the message back', () async {
      api.failure = tooEarly;
      await timeline.send('Hi');
      expect(timeline.pending.single.problem, tooEarly.message);
      expect(wait.left, 12);
      expect(timeline.takeSlowed(), isEmpty);
    });

    test('drops the wait when a message is refused or taken back', () async {
      api.failure = const ApiException(ApiProblem.forbidden, 'Not here.');
      await timeline.send('Hi', comesBack: true);
      expect(timeline.pending.single.problem, 'Not here.');
      expect(wait.isOn, isFalse);
      api.failure = ApiException.offline;
      await timeline.send('Ho');
      expect(wait.isOn, isTrue);
      timeline.discard(timeline.pending.last);
      expect(wait.isOn, isFalse);
    });
  });

  test('shows a refusal for slow mode as any other without it', () async {
    api.failure = const ApiException(ApiProblem.slowMode, 'Too early.');
    await timeline.send('Hi', comesBack: true);
    expect(timeline.pending.single.problem, 'Too early.');
  });

  group('sending', () {
    test('shows the message at once and then the real one', () async {
      await timeline.load();
      final sending = timeline.send('Hi');
      expect(timeline.pending.single.body, 'Hi');
      await sending;
      expect(timeline.pending, isEmpty);
      expect(bodies(), ['Hi']);
    });

    test(
      'keeps messages while offline and sends each once, in order',
      () async {
        await timeline.load();
        api.failure = ApiException.offline;
        await timeline.send('one');
        await timeline.send('two');
        expect([for (final p in timeline.pending) p.isWaiting], [true, true]);
        api.failure = null;
        await timeline.sendWaiting();
        expect(timeline.pending, isEmpty);
        expect(bodies(), ['one', 'two']);
      },
    );

    test('does not post twice when only the answer was lost', () async {
      await timeline.load();
      api.failure = ApiException.offline;
      await timeline.send('Hi');
      api.failure = null;
      final arrived = api.post(
        'netcode',
        'Hi',
        by: 'ann',
        nonce: timeline.pending.single.nonce,
      );
      timeline.apply(arrived);
      expect(timeline.pending, isEmpty);
      await timeline.sendWaiting();
      expect(bodies(), ['Hi']);
    });

    testWidgets('keeps the order when told to slow down', (tester) async {
      timeline = Timeline.channel(api, 'netcode');
      await timeline.load();
      api.failure = const ApiException(ApiProblem.tooFast, 'Slow down.');
      await timeline.send('one');
      await timeline.send('two');
      expect([for (final p in timeline.pending) p.problem], [null, null]);
      api.failure = null;
      await tester.pump(const Duration(seconds: 10));
      expect(bodies(), ['one', 'two']);
    });

    test('says why a message was refused, and can try again', () async {
      await timeline.load();
      api.failure = const ApiException(ApiProblem.forbidden, 'Not here.');
      await timeline.send('Hi');
      expect(timeline.pending.single.problem, 'Not here.');
      api.failure = null;
      await timeline.sendWaiting();
      expect(timeline.pending, hasLength(1), reason: 'only when asked');
      await timeline.retry(timeline.pending.single);
      expect(bodies(), ['Hi']);
    });

    test('forgets a refused message', () async {
      api.failure = const ApiException(ApiProblem.forbidden, 'Not here.');
      await timeline.send('Hi');
      timeline.discard(timeline.pending.single);
      expect(timeline.pending, isEmpty);
    });

    OutgoingFile file(String name, List<int> content) => OutgoingFile(
      name: name,
      size: content.length,
      open: () => Stream.fromIterable([
        for (final byte in content) [byte],
      ]),
    );

    group('with words', () {
      late Completer<String> read;
      late OutgoingFile picture;
      setUp(() {
        read = Completer();
        picture = OutgoingFile(
          name: 'a.png',
          size: 2,
          open: () => Stream.value([1, 2]),
        );
        picture.words = OutgoingWords(WordsReader((_) => read.future), picture);
      });

      List<String> requests() => [
        for (final line in api.log)
          if (line.startsWith(RegExp('upload|words|send'))) line.split(' ')[0],
      ];

      test('gives them to the server before the message', () async {
        read.complete('Route test');
        await timeline.send('Look', files: [picture]);
        expect(requests(), ['upload', 'words', 'send']);
        expect(api.words.values, ['Route test']);
      });

      test('waits for them, but not for more than 3 seconds', () {
        fakeAsync((time) {
          final slow = OutgoingFile(
            name: 'a.png',
            size: 2,
            open: () => Stream.value([1, 2]),
          );
          slow.words = OutgoingWords(
            WordsReader((_) => Completer<String>().future),
            slow,
          );
          final here = Timeline.channel(api, 'netcode');
          unawaited(here.send('Look', files: [slow]));
          time.elapse(const Duration(milliseconds: 2900));
          expect(requests(), ['upload']);
          time.elapse(const Duration(milliseconds: 200));
          expect(requests(), ['upload', 'send']);
          here.dispose();
        });
      });

      test('says nothing when they were taken out', () async {
        read.complete('Route test');
        await picture.words!.settled;
        picture.words!.areOut = true;
        await timeline.send('Look', files: [picture]);
        expect(requests(), ['upload', 'send']);
      });

      test('sends the picture anyway when the server takes no words', () async {
        read.complete('Route test');
        api.wordsFailure = const ApiException(ApiProblem.notFound, 'No.');
        await timeline.send('Look', files: [picture]);
        expect(requests(), ['upload', 'words', 'send']);
        expect(timeline.pending, isEmpty);
      });
    });

    test('uploads files first, and says how far it is', () async {
      await timeline.load();
      final progress = <double?>{};
      timeline.addListener(
        () => progress.addAll(timeline.pending.map((p) => p.progress)),
      );
      await timeline.send(
        '',
        files: [
          file('a.txt', [1, 2, 3]),
          file('b.txt', [4]),
        ],
      );
      final [a, b] = timeline.messages.single.files;
      expect((a.name, b.name), ('a.txt', 'b.txt'));
      expect(api.contents[a.id], [1, 2, 3]);
      expect(progress, {null, 0.25, 0.5, 0.75, 1});
    });

    test(
      'keeps files through a lost connection, and sends them once',
      () async {
        await timeline.load();
        api.onUpload = () async => throw ApiException.offline;
        await timeline.send(
          'Hi',
          files: [
            file('a.txt', [1]),
          ],
        );
        expect(timeline.pending.single.isWaiting, isTrue);
        expect(timeline.pending.single.progress, isNull);
        api.onUpload = null;
        await timeline.sendWaiting();
        expect(timeline.messages.single.files.single.name, 'a.txt');
        expect(
          api.announced,
          isEmpty,
          reason: 'the broken upload is cancelled',
        );

        // Only the message itself fails, so the file does not go twice.
        api.onUpload = () async => api.failure = ApiException.offline;
        await timeline.send(
          'Again',
          files: [
            file('b.txt', [2]),
          ],
        );
        api
          ..failure = null
          ..log.clear();
        await timeline.sendWaiting();
        expect(api.log, ['send Again']);
      },
    );

    test('starts over with the files after a refusal', () async {
      await timeline.load();
      const full = ApiException(ApiProblem.refused, 'No space left.');
      api.onUpload = () async => throw full;
      await timeline.send(
        'Hi',
        files: [
          file('a.txt', [1]),
        ],
      );
      expect(timeline.pending.single.problem, 'No space left.');
      expect(api.announced, isEmpty);
      api.onUpload = null;
      await timeline.retry(timeline.pending.single);
      expect(timeline.messages.single.files, hasLength(1));
    });

    test('says when a file can no longer be read', () async {
      final gone = OutgoingFile(
        name: 'a.txt',
        size: 1,
        open: () => Stream.error(const FileSystemException('gone')),
      );
      await timeline.send('Hi', files: [gone]);
      expect(timeline.pending.single.problem, contains('could not be read'));
      expect(api.announced, isEmpty);
    });

    test('stops an upload that is taken back, and goes on', () async {
      await timeline.load();
      api.onUpload = () async {
        api.onUpload = null;
        timeline.discard(timeline.pending.first);
      };
      final first = timeline.send(
        'Hi',
        files: [
          file('a.txt', [1, 2, 3]),
        ],
      );
      final second = timeline.send('Next');
      await first;
      await second;
      expect(bodies(), ['Next']);
      expect(api.announced, isEmpty);
    });

    test(
      'sends files again with another message after taking them back',
      () async {
        await timeline.load();
        final files = [
          file('a.txt', [1]),
          file('b.txt', [2]),
        ];
        // Both files arrive, but the message does not.
        api.onUpload = () async {
          if (files.first.isUploaded) api.failure = ApiException.offline;
        };
        await timeline.send('Hi', files: files);
        api
          ..failure = null
          ..onUpload = null;
        timeline.discard(timeline.pending.single);
        await timeline.send('Better', files: files);
        expect(timeline.messages.single.files, hasLength(2));
        expect(bodies(), ['Better']);
      },
    );

    test('gives every message its own random UUID', () async {
      api.failure = ApiException.offline;
      await timeline.send('a');
      await timeline.send('b');
      final [a, b] = [for (final p in timeline.pending) p.nonce];
      expect(a, isNot(b));
      expect(
        a,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
    });
  });

  test('a thread holds replies and sends to the thread', () async {
    final root = api.post('netcode', 'root');
    api.post('netcode', 'reply', root: root.id);
    timeline = Timeline.thread(api, root);
    await timeline.load();
    expect(bodies(), ['reply']);
    await timeline.send('mine');
    expect(api.posted.last.threadRootId, root.id);
  });
}
