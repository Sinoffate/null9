import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/terminal/watched_terminal.dart';

import 'fake_terminal.dart';

/// Opens messages of the form `<epoch> <what>`.
class _Watch extends Fake implements Watch {
  @override
  WatchPhase phase = WatchPhase.watching;
  @override
  String groupId = 'g';
  @override
  FakeWatchGroup? group = FakeWatchGroup('g', 1);
  int joins = 0;
  bool isStopped = false;
  int _count = 0;

  @override
  TerminalNews? open(Uint8List message) {
    if (phase != WatchPhase.watching) return null;
    final [epoch, what] = utf8.decode(message).split(' ');
    final ahead = int.parse(epoch) - group!.epoch!;
    if (ahead != 0) {
      return TerminalNews(
        kind: ahead > 0 ? TerminalNewsKind.early : TerminalNewsKind.late_,
      );
    }
    return switch (what) {
      'paused' => const TerminalNews(kind: TerminalNewsKind.paused),
      'wrong' => const TerminalNews(kind: TerminalNewsKind.wrong),
      'false' => const TerminalNews(kind: TerminalNewsKind.unopened),
      _ => TerminalNews(
        kind: TerminalNewsKind.picture,
        picture: picture(++_count, what, whole: true),
      ),
    };
  }

  @override
  void joinAnew() => joins++;
  @override
  void stop() => isStopped = true;
}

void main() {
  late FakeTerminalHost host;
  late _Watch watch;
  late WatchedTerminal terminal;

  void hear(String message) => host.sockets[watch.groupId]!.last.incoming.add(
    Uint8List.fromList(utf8.encode(message)),
  );
  String shown() => terminal.screen.isEmpty
      ? ''
      : terminal.screen.rows.first.map((run) => run.text).join();

  /// Runs a test on a clock that only moves when told to.
  void testWatched(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        host = FakeTerminalHost();
        watch = _Watch();
        terminal = WatchedTerminal(host.connect)..use(watch);
        await tester.pump();
        await body(tester);
        terminal.close();
        await tester.pump();
      });

  testWatched('shows what comes, and that there is a pause', (_) async {
    hear('1 a');
    expect(shown(), 'a');
    hear('1 paused');
    expect(terminal.isPaused, isTrue);
    expect(shown(), 'a');
    hear('1 b');
    expect(terminal.isPaused, isFalse);
    expect(shown(), 'b');
  });

  testWatched('keeps what came before its change of the group for 2 seconds', (
    tester,
  ) async {
    hear('2 b');
    hear('2 c');
    // Nothing gets past those that wait.
    hear('1 a');
    expect(shown(), '');
    watch.group!.epoch = 2;
    terminal.watchChanged();
    expect(shown(), 'c');

    hear('3 d');
    await tester.pump(const Duration(seconds: 3));
    watch.group!.epoch = 3;
    terminal.watchChanged();
    expect(shown(), 'c');
    hear('3 e');
    expect(shown(), 'e');
  });

  testWatched('shows nothing before it may', (tester) async {
    watch.phase = WatchPhase.checking;
    hear('1 a');
    expect(shown(), '');
    watch.phase = WatchPhase.watching;
    terminal.watchChanged();
    expect(shown(), 'a');
  });

  testWatched('joins anew after 10 seconds with nothing that it can open', (
    tester,
  ) async {
    for (var i = 0; i < 9; i++) {
      hear('1 false');
      await tester.pump(const Duration(seconds: 1));
    }
    hear('1 a');
    for (var i = 0; i < 9; i++) {
      hear('0 old');
      await tester.pump(const Duration(seconds: 1));
    }
    expect(watch.joins, 0);
    hear('0 old');
    await tester.pump(const Duration(seconds: 1));
    expect(watch.joins, 1);
    // What is there stays until then.
    expect(shown(), 'a');
  });

  testWatched('waits without a word while nothing comes', (tester) async {
    hear('1 a');
    await tester.pump(const Duration(minutes: 5));
    expect(watch.joins, 0);
    expect(shown(), 'a');
  });

  testWatched('ends after three wrong ones in a row', (tester) async {
    hear('1 wrong');
    hear('1 wrong');
    hear('1 a');
    hear('1 wrong');
    hear('1 wrong');
    expect(shown(), 'a');
    expect(terminal.isBroken, isFalse);
    final socket = host.sockets['g']!.single;
    hear('1 wrong');
    expect(terminal.isBroken, isTrue);
    expect(watch.isStopped, isTrue);
    expect(socket.isClosed, isTrue);
    expect(shown(), '');
  });

  testWatched('forgets the text at the end', (tester) async {
    hear('1 a');
    watch.phase = WatchPhase.ended;
    terminal.watchChanged();
    expect(shown(), '');
    await tester.pump(const Duration(minutes: 1));
    expect(host.sockets['g'], hasLength(1));
  });

  testWatched('opens the connection again, also for a new group', (
    tester,
  ) async {
    hear('1 a');
    host.isDown = true;
    unawaited(host.sockets['g']!.single.incoming.close());
    await tester.pump(const Duration(seconds: 3));
    host.isDown = false;
    await tester.pump(const Duration(seconds: 5));
    expect(host.sockets['g'], hasLength(2));
    hear('1 b');
    expect(shown(), 'b');

    watch.group = null;
    terminal.watchChanged();
    watch
      ..groupId = 'h'
      ..group = FakeWatchGroup('h', 0);
    terminal.watchChanged();
    await tester.pump();
    expect(host.sockets['g']!.last.isClosed, isTrue);
    // It counts from the start again.
    watch._count = 0;
    hear('0 c');
    expect(shown(), 'c');
  });

  testWatched('keeps only so many that it can not open yet', (tester) async {
    for (var i = 0; i < 1000; i++) {
      hear('2 $i');
    }
    watch.group!.epoch = 2;
    terminal.watchChanged();
    expect(shown(), '999');
    expect(watch._count, lessThan(30));
  });
}
