// A shared terminal with the real program, a real shell, a real Null9 server and real keys. The
// README says how to run it. The numbers in the names are those of "How it is tested" in
// docs/shared-terminal.md.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 30))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_key_library.dart';
import 'package:null9/call/key_agreement.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/terminal/own_terminal.dart';
import 'package:null9/terminal/terminal_part.dart';

import 'terminal_person.dart';
import 'test_server.dart';

/// How long the terminal prints as fast as it can.
final _flood = Duration(
  seconds: int.parse(Platform.environment['NULL9_TEST_FLOOD'] ?? '20'),
);

/// How long someone has no connection.
final _away = Duration(
  seconds: int.parse(Platform.environment['NULL9_TEST_AWAY'] ?? '15'),
);

void main() {
  late TestCall call;
  late List<TerminalPerson> people;

  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Calls also work without a service that knows the network.
    LiveKitCallService();
    await loadCallKeyLibrary();
  });
  setUp(() async {
    people = [];
    call = await TestCall.create();
  });
  tearDown(() async {
    for (final one in people) {
      await one.goAway();
    }
  });

  Future<TerminalPerson> person({bool isInCall = true}) async {
    final one = await TerminalPerson.of(call);
    people.add(one);
    if (isInCall) await one.join();
    return one;
  }

  Future<void> watching(TerminalPerson viewer, TerminalPerson sharer) async {
    await until(
      'they see that there is a terminal',
      () => viewer.sharesOf(call.channel, sharer.server.id).isNotEmpty,
    );
    viewer.watch(sharer);
  }

  test(
    'a viewer reads what the person agreed to, and nothing before',
    () async {
      final ana = await person();
      final ben = await person();
      final cleo = await person(isInCall: false);
      await ana.open();
      ana.run('echo SEC""RET; clear');
      await until('it is gone', () => ana.ownText.startsWith('ready>'));
      ana.run('echo hel""lo');
      await until('it is printed', () => ana.ownText.contains('hello'));
      expect(ana.sharesOf(call.channel, ana.server.id), isEmpty);
      await ana.show();
      await watching(ben, ana);
      await until('ben sees it', () => ben.sees.contains('hello'));
      ana.run('echo and mo""re');
      await until('ben sees more', () => ben.sees.contains('and more'));
      expect(ana.viewers, {ben.me});
      expect('${ben.read}', isNot(contains('SECRET')));

      // Someone outside the call can't.
      cleo.watch(ana);
      await until('cleo is told', () => cleo.terminals.watched.single.isEnded);
      expect('${cleo.read}'.trim(), isEmpty);

      ana.own.stopSharing();
      await until('ben is told', () => ben.terminals.watched.single.isEnded);
      ana.run('echo la""ter');
      await until('the shell goes on', () => ana.ownText.contains('later'));
    },
  );

  test('5: nothing printed during a pause reaches anyone', () async {
    final ana = await person();
    final ben = await person();
    final cleo = await person();
    final dan = await person();
    await ana.open();
    await ana.show();
    for (final one in [ben, cleo]) {
      await watching(one, ana);
      await until('they see it', () => one.sees.contains('ready>'));
    }
    ana.own.pause();
    await until(
      'both see the pause',
      () => [
        ben,
        cleo,
      ].every((one) => one.terminals.watched.single.terminal.isPaused),
    );
    ana.run(r'printf "SEC""RET\n"; printf "\e[?1049hSEC""RET"');
    await until('it is there', () => ana.ownText.contains('SECRET'));
    // Someone comes, one opens it again, and one goes, so the keys change each time.
    await watching(dan, ana);
    ben.terminals.close(ben.terminals.watched.single);
    await until('ben is out', () => !ana.viewers.contains(ben.me));
    ben.watch(ana);
    await until('both are in', () => ana.viewers.length == 3);
    await cleo.leave();
    await until('cleo is out', () => ana.viewers.length == 2);
    await until(
      'both see the pause',
      () => [
        ben,
        dan,
      ].every((one) => one.terminals.watched.single.terminal.isPaused),
    );
    await Future<void>.delayed(const Duration(seconds: 6));

    // It goes on with an empty screen, and the program that had the screen ends.
    ana.own.ask();
    await until('the question is there', () => ana.own.question != null);
    ana.own.showEmpty();
    await until('it is live', () => ana.own.phase == OwnTerminalPhase.live);
    ana.run(r'printf "\e[?1049l"');
    await until(
      'it hides what came back',
      () => ana.own.phase == OwnTerminalPhase.paused && ana.own.isOldTextBack,
    );
    ana.run('clear; echo tidy');
    await until('it is gone', () => ana.ownText.startsWith('tidy'));
    await ana.show();
    ana.run('echo af""ter');
    await until(
      'both see it again',
      () => [ben, dan].every((one) => one.sees.contains('after')),
    );
    for (final one in people) {
      expect('${one.read}', isNot(contains('SECRET')));
    }
  });

  test('6: someone taken out reads nothing that follows', () async {
    final ana = await person();
    final ben = await person();
    final cleo = await person();
    await ana.open();
    await ana.show();
    for (final one in [ben, cleo]) {
      await watching(one, ana);
      await until('they see it', () => one.sees.contains('ready>'));
    }
    ana.own.share!.takeOut(cleo.server.id);
    ana.run('echo SEC""RET');
    await until('ben sees it', () => ben.sees.contains('SECRET'));
    await until('cleo is told', () => cleo.terminals.watched.single.isEnded);
    expect(
      cleo.terminals.watched.single.terminal.watch!.end,
      WatchEnd.takenOut,
    );
    expect('${cleo.read}', isNot(contains('SECRET')));
  });

  test('9: the share ends when the program is killed, not the call', () async {
    final ana = await person();
    final ben = await person();
    await ana.open();
    await ana.show();
    await watching(ben, ana);
    await until('ben sees it', () => ben.sees.contains('ready>'));
    // The shell's parent is the program.
    ana.run(r'kill -9 $PPID');
    await until('ana is told', () => ana.own.phase == OwnTerminalPhase.ended);
    await until('ben is told', () => ben.terminals.watched.single.isEnded);
    expect(ana.call!.phase, KeyPhase.ready);
    expect(ben.call!.phase, KeyPhase.ready);
  });

  test('14: a viewer without a connection is back within 10 seconds', () async {
    final ana = await person();
    final ben = await person();
    final cleo = await person();
    await ana.open();
    await ana.show();
    await watching(ben, ana);
    await until('ben sees it', () => ben.sees.contains('ready>'));
    await ben.cutOff();
    ana.run('echo miss""ed');
    // The group changes meanwhile.
    await watching(cleo, ana);
    await until('cleo sees it', () => cleo.sees.contains('missed'));
    await Future<void>.delayed(_away);
    await ben.comeBack();
    ana.run('echo ba""ck');
    final took = await until('ben sees it', () => ben.sees.contains('back'));
    // ignore: avoid_print
    print('Back after ${took.inMilliseconds} ms, $_away without a connection');
    expect(took, lessThan(const Duration(seconds: 10)));
  });

  test('1: a program that prints without end', () async {
    final ana = await person();
    final viewers = [for (var i = 0; i < 4; i++) await person()];
    await ana.open();
    await ana.show();
    for (final one in viewers) {
      await watching(one, ana);
      await until('they see it', () => one.sees.contains('ready>'));
    }

    final guest = await person();

    /// How long the others need for new keys when someone leaves the call, in milliseconds.
    Future<List<int>> changes(int count) async {
      final took = <int>[];
      for (var i = 0; i < count; i++) {
        bool areThere(int number) => people
            .where((one) => one != guest)
            .every(
              (one) =>
                  one.call!.phase == KeyPhase.ready &&
                  one.call!.members.length == number,
            );
        await until('all are there', () => areThere(people.length));
        final watch = Stopwatch()..start();
        guest.call!.leave();
        await until('all have new keys', () => areThere(people.length - 1));
        took.add(watch.elapsedMilliseconds);
        guest.call!.join();
      }
      return took..sort();
    }

    final before = await changes(9);
    ana.run('while :; do seq 1 100000; done');
    await until('it runs', () => viewers.first.sees.contains('99'));
    for (final one in viewers) {
      one
        ..keepsAll = false
        ..count = 0
        ..bytes = 0;
    }
    final clock = Stopwatch()..start();
    final memory = <int>[];
    final looks = Timer.periodic(
      _flood * 0.1,
      (_) => memory.add(ProcessInfo.currentRss >> 20),
    );
    final during = await changes(9);
    await Future<void>.delayed(_flood - clock.elapsed);
    looks.cancel();
    final seconds = clock.elapsedMilliseconds / 1000;
    for (final one in viewers) {
      final perSecond = one.count / seconds;
      // ignore: avoid_print
      print(
        '${perSecond.toStringAsFixed(1)} pictures and '
        '${(one.bytes / seconds / 1024).toStringAsFixed(1)} KB a second',
      );
      expect(perSecond, inInclusiveRange(1, 11));
      expect(one.bytes / seconds, lessThan(50 * 1024));
      expect(one.terminals.watched.single.isEnded, isFalse);
    }
    // ignore: avoid_print
    print('Changes of the keys: $before ms, and $during ms meanwhile');
    // ignore: avoid_print
    print('Memory of the app: $memory MB');

    // Ctrl+C still gets through.
    ana.own.press(const TerminalKey.char('c', ctrl: true));
    ana.run('clear; echo do""ne');
    final took = await until(
      'everyone sees the end',
      () => viewers.every((one) => one.sees.contains('done')),
    );
    expect(took, lessThan(const Duration(seconds: 5)));
  });
}
