import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/terminal/terminal_sender.dart';

import 'fake_terminal.dart';

void main() {
  late FakeSharedWatch share;
  late FakeTerminalHost host;
  late TerminalSender sender;
  late List<String> asked;
  var count = 0;

  FakeTerminalSocket socket([String group = 'g']) => host.sockets[group]!.last;
  List<String> takeSent() {
    final all = [...socket().sent];
    socket().sent.clear();
    return all;
  }

  void give(String text, {bool whole = false}) =>
      sender.take(pictureBytes(++count, text, whole: whole));

  /// Runs a test on a clock that only moves when told to.
  void testSender(
    String name,
    Future<void> Function(WidgetTester) body, {
    bool isLive = true,
  }) => testWidgets(name, (tester) async {
    share = FakeSharedWatch();
    host = FakeTerminalHost();
    asked = [];
    sender = TerminalSender(
      share: share,
      connect: host.connect,
      askForPicture: ({required whole}) => asked.add(whole ? 'whole' : 'next'),
      now: tester.binding.clock.now,
    );
    if (isLive) sender.setLive(isLive: true);
    await tester.pump();
    await body(tester);
    sender.close();
    await tester.pump();
  });

  testSender('sends a whole picture first, then what changes', (tester) async {
    expect(asked, ['whole']);
    give('a', whole: true);
    await tester.pump();
    expect(takeSent(), ['whole a']);
    // At most 10 times a second.
    expect(asked, ['whole']);
    await tester.pump(const Duration(milliseconds: 100));
    expect(asked, ['whole', 'next']);
    // One that comes after a while goes out at once.
    await tester.pump(const Duration(seconds: 1));
    give('b');
    expect(takeSent(), ['part b']);
  });

  testSender('sends a whole one every 5 seconds only while something changes', (
    tester,
  ) async {
    give('a', whole: true);
    await tester.pump(const Duration(seconds: 6));
    // Once more for those who got the change of the group late.
    expect(asked, ['whole', 'next', 'whole']);
    give('a', whole: true);
    await tester.pump(const Duration(seconds: 20));
    expect(asked, ['whole', 'next', 'whole', 'next']);
    give('b');
    await tester.pump(const Duration(seconds: 6));
    expect(asked.skip(4), ['next', 'whole']);
    give('b', whole: true);
    await tester.pump(const Duration(seconds: 20));
    expect(asked.skip(6), ['next']);
  });

  testSender('sends nothing before it is live, and says that it is paused', (
    tester,
  ) async {
    give('secret', whole: true);
    await tester.pump(const Duration(seconds: 20));
    expect(asked, isEmpty);
    // The second time is for those who got the change of the group late.
    expect(takeSent(), ['pause', 'pause']);
  }, isLive: false);

  testSender('sends nothing of a pause, whoever comes meanwhile', (
    tester,
  ) async {
    give('a', whole: true);
    await tester.pump(const Duration(milliseconds: 100));
    // One waits for room when the pause begins.
    socket().isFull = Completer();
    give('b');
    await tester.pump(const Duration(milliseconds: 200));
    expect(takeSent(), ['whole a', 'part b']);
    give('secret 1');
    sender.setLive(isLive: false);
    give('secret 2', whole: true);
    socket().isFull!.complete();
    socket().isFull = null;
    await tester.pump();
    expect(takeSent(), ['pause']);
    share.group!.epoch = 2;
    sender.shareChanged();
    give('secret 3');
    await tester.pump();
    expect(takeSent(), ['pause']);
    await tester.pump(const Duration(seconds: 20));
    expect(takeSent(), ['pause']);
    expect(asked, ['whole', 'next']);

    sender.setLive(isLive: true);
    await tester.pump();
    expect(asked.last, 'whole');
    give('c', whole: true);
    expect(takeSent(), ['whole c']);
  });

  testSender('starts anew with a whole one after each change of the group', (
    tester,
  ) async {
    give('a', whole: true);
    await tester.pump(const Duration(seconds: 6));
    give('a', whole: true);
    await tester.pump(const Duration(seconds: 1));
    asked.clear();
    share.group!.epoch = 2;
    sender.shareChanged();
    expect(asked, ['whole']);
    give('a', whole: true);
    await tester.pump(const Duration(seconds: 5));
    expect(asked, ['whole', 'next', 'whole']);
  });

  testSender('sends nothing while someone has to go', (tester) async {
    give('a', whole: true);
    await tester.pump(const Duration(seconds: 1));
    takeSent();
    share.maySend = false;
    sender.shareChanged();
    give('b');
    await tester.pump(const Duration(seconds: 1));
    expect(takeSent(), isEmpty);
    share.maySend = true;
    asked.clear();
    sender.shareChanged();
    expect(asked, ['whole']);
  });

  testSender(
    'tries again with a whole one when the group was about to change',
    (tester) async {
      share.isLocked = true;
      give('a', whole: true);
      await tester.pump(const Duration(seconds: 1));
      expect(takeSent(), isEmpty);
      expect(asked, ['whole', 'whole']);
      share.isLocked = false;
      give('b', whole: true);
      expect(takeSent(), ['whole b']);
    },
  );

  testSender('makes no picture while the last one still waits', (tester) async {
    socket().isFull = Completer();
    give('a', whole: true);
    await tester.pump(const Duration(seconds: 3));
    expect(asked, ['whole']);
    socket().isFull!.complete();
    await tester.pump();
    expect(asked, ['whole', 'next']);
  });

  testSender('sends at most 30 KB a second for long', (tester) async {
    var sent = 0;
    for (var i = 0; i < 600; i++) {
      if (asked.isNotEmpty) {
        asked.clear();
        final large = Uint8List(40000)..setAll(0, pictureBytes(i, 'a'));
        sent += share.sealPicture(large)!.length;
        sender.take(large);
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(sent / 60, inInclusiveRange(28000, 36000));
  });

  testSender('opens the connection again, more and more slowly', (
    tester,
  ) async {
    host.isDown = true;
    final first = socket();
    unawaited(first.incoming.close());
    await tester.pump(const Duration(seconds: 3));
    give('lost');
    host.isDown = false;
    await tester.pump(const Duration(seconds: 10));
    expect(socket(), isNot(first));
    expect(first.sent, isEmpty);
    expect(asked.last, 'whole');
    give('a', whole: true);
    expect(takeSent(), ['whole a']);
  });

  testSender('goes to the new group', (tester) async {
    share.group = null;
    sender.shareChanged();
    expect(socket().isClosed, isTrue);
    share
      ..isStarted = false
      ..group = FakeWatchGroup('h', 0);
    sender.shareChanged();
    await tester.pump();
    expect(host.sockets.keys, ['g']);
    share.isStarted = true;
    asked.clear();
    sender.shareChanged();
    await tester.pump();
    expect(asked, ['whole']);
    give('a', whole: true);
    expect(socket('h').sent, ['whole a']);
  });

  testSender('sends nothing after it is closed', (tester) async {
    sender.close();
    give('a', whole: true);
    await tester.pump(const Duration(seconds: 20));
    expect(socket().sent, isEmpty);
    expect(socket().isClosed, isTrue);
  });
}
