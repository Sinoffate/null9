import 'dart:typed_data';
import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/terminal/own_terminal.dart';
import 'package:null9/terminal/terminal_part.dart';
import 'package:null9/terminal/terminal_sender.dart';

import 'fake_terminal.dart';

const _window = {
  'picture': {'for': 'window'},
};
const _wholeForCall = {
  'picture': {'for': 'call', 'whole': true},
};

void main() {
  late FakeTerminalProgram program;
  late FakeTerminalHost host;
  late FakeSharedWatch? share;
  late OwnTerminal terminal;
  late int shares;

  List<String> sent() => host.sockets['g']?.last.sent ?? const [];

  void window(int number, String text, {bool whole = false}) =>
      program.say(1, pictureBytes(number, text, whole: whole));
  void call(int number, String text, {bool whole = false}) =>
      program.say(2, pictureBytes(number, text, whole: whole));
  void look(int number, String text) =>
      program.say(6, pictureBytes(number, text, whole: true));
  void hidden(WhyHidden why) => program.say(3, [why.index]);

  /// Runs a test on a clock that only moves when told to.
  void testTerminal(
    String name,
    Future<void> Function(WidgetTester) body, {
    Object? problem,
  }) => testWidgets(name, (tester) async {
    program = FakeTerminalProgram();
    host = FakeTerminalHost();
    share = FakeSharedWatch();
    shares = 0;
    terminal = OwnTerminal(
      start: (onAnswer) async =>
          problem == null ? TerminalPart(program, onAnswer) : throw problem,
      callChannelId: () => host.callChannelId,
      startSharing: () {
        shares++;
        return share;
      },
      makeSender: (share, askForPicture, onChanged) => TerminalSender(
        share: share,
        connect: host.connect,
        askForPicture: askForPicture,
        onChanged: onChanged,
        now: tester.binding.clock.now,
      ),
      read: readFake,
    );
    await tester.pump();
    await body(tester);
    terminal.close();
    program.end();
    await tester.pump(const Duration(seconds: 5));
  });

  /// Has the person look and agree, and the program show it.
  Future<void> goLive(WidgetTester tester, [String text = 'a']) async {
    if (terminal.phase == OwnTerminalPhase.starting) program.say(0);
    terminal.ask();
    look(1, text);
    terminal.show();
    call(1, text, whole: true);
    await tester.pump();
  }

  testTerminal('starts for the person alone', (tester) async {
    expect(terminal.phase, OwnTerminalPhase.starting);
    expect(program.takeHeard(), [
      {
        'start': {'columns': 80, 'rows': 24},
      },
      {
        'picture': {'for': 'window', 'whole': true},
      },
    ]);
    program.say(0);
    window(1, 'a', whole: true);
    expect(terminal.phase, OwnTerminalPhase.private);
    expect(terminal.screen.rows.first.single.text, 'a');
    // Not faster than a screen can show it.
    await tester.pump(const Duration(milliseconds: 10));
    expect(program.takeHeard(), isEmpty);
    await tester.pump(const Duration(milliseconds: 10));
    expect(program.takeHeard(), [_window]);
    expect(shares, 0);
  });

  testTerminal('shows the call only what the person agreed to', (tester) async {
    program.say(0);
    // Nobody asked for these.
    call(1, 'secret', whole: true);
    terminal
      ..show()
      ..showEmpty();
    program.heard.clear();
    terminal.ask();
    look(7, 'a');
    expect(terminal.question!.picture.number, 7);
    expect(terminal.question!.hasChanged, isFalse);
    await tester.pump();
    expect(program.takeHeard(), ['look']);
    expect(shares, 0);

    terminal.show();
    expect(terminal.question, isNull);
    await tester.pump();
    expect(program.takeHeard(), [
      {
        'show': {'looked_at': 7},
      },
      _wholeForCall,
    ]);
    // Nobody watches before the program has agreed.
    expect(shares, 0);
    expect(terminal.phase, OwnTerminalPhase.private);
    call(1, 'a', whole: true);
    expect(terminal.phase, OwnTerminalPhase.live);
    expect(shares, 1);
    await tester.pump();
    expect(program.takeHeard(), [_wholeForCall]);
    call(2, 'a', whole: true);
    expect(sent(), ['whole a']);
  });

  testTerminal('asks again if the screen has changed meanwhile', (
    tester,
  ) async {
    program.say(0);
    terminal.ask();
    look(1, 'a');
    terminal.show();
    program.heard.clear();
    hidden(WhyHidden.changed);
    expect(terminal.phase, OwnTerminalPhase.private);
    await tester.pump();
    expect(program.takeHeard(), contains('look'));
    look(2, 'b');
    expect(terminal.question!.hasChanged, isTrue);
    expect(shares, 0);
    terminal.showEmpty();
    call(1, '', whole: true);
    expect(terminal.phase, OwnTerminalPhase.live);
  });

  testTerminal('never sends the picture that the person looks at', (
    tester,
  ) async {
    program.say(0);
    await goLive(tester);
    look(9, 'secret');
    expect(terminal.question, isNull);
    terminal.pause();
    hidden(WhyHidden.asked);
    terminal.ask();
    look(10, 'secret');
    expect(terminal.question, isNotNull);
    await tester.pump(const Duration(seconds: 20));
    expect(sent().join(), isNot(contains('secret')));
    terminal.decline();
    expect(terminal.question, isNull);
    expect(terminal.phase, OwnTerminalPhase.paused);
  });

  testTerminal('drops everything that was on its way when a pause began', (
    tester,
  ) async {
    program.say(0);
    await goLive(tester);
    call(2, 'a', whole: true);
    await tester.pump(const Duration(seconds: 1));
    program.heard.clear();
    terminal.pause();
    expect(terminal.phase, OwnTerminalPhase.paused);
    call(3, 'secret');
    // The person is quick, and the program is slow.
    terminal.ask();
    look(2, 'b');
    terminal.show();
    expect(terminal.question, isNotNull);
    call(4, 'secret', whole: true);
    await tester.pump(const Duration(seconds: 1));
    expect(program.takeHeard(), ['hide', 'look']);
    expect(sent(), ['whole a', 'pause']);

    hidden(WhyHidden.asked);
    terminal.show();
    call(5, 'b', whole: true);
    await tester.pump();
    expect(terminal.phase, OwnTerminalPhase.live);
    expect(sent(), ['whole a', 'pause', 'whole b']);
    // It is still the same group.
    expect(shares, 1);
  });

  testTerminal('a pause before the program has agreed counts too', (
    tester,
  ) async {
    program.say(0);
    terminal.ask();
    look(1, 'a');
    terminal
      ..show()
      ..pause();
    call(1, 'a', whole: true);
    hidden(WhyHidden.asked);
    call(2, 'a', whole: true);
    expect(terminal.phase, OwnTerminalPhase.private);
    expect(shares, 0);
  });

  testTerminal('pauses by itself when old text is back', (tester) async {
    program.say(0);
    await goLive(tester);
    hidden(WhyHidden.oldText);
    expect(terminal.phase, OwnTerminalPhase.paused);
    expect(terminal.isOldTextBack, isTrue);
    call(3, 'secret', whole: true);
    await tester.pump(const Duration(seconds: 1));
    expect(sent(), ['pause']);
    await goLive(tester, 'b');
    expect(terminal.phase, OwnTerminalPhase.live);
    expect(terminal.isOldTextBack, isFalse);
  });

  testTerminal('stopping ends it for the others only', (tester) async {
    program.say(0);
    await goLive(tester);
    terminal.stopSharing();
    expect(terminal.phase, OwnTerminalPhase.private);
    expect(share!.isStopped, isTrue);
    expect(terminal.isShared, isFalse);
    expect(terminal.shareEnd, isNull);
    call(3, 'secret', whole: true);
    await tester.pump(const Duration(seconds: 10));
    expect(sent(), ['pause']);
    expect(program.isClosed, isFalse);
    hidden(WhyHidden.asked);
    share = FakeSharedWatch();
    await goLive(tester);
    expect(shares, 2);
  });

  testTerminal('says why others do not see it any more', (tester) async {
    program.say(0);
    await goLive(tester);
    share!.end = OwnShareEnd.notInCall;
    terminal.shareChanged();
    expect(terminal.phase, OwnTerminalPhase.private);
    expect(terminal.shareEnd, OwnShareEnd.notInCall);
    program.heard.clear();
    await tester.pump();
    expect(program.takeHeard(), contains('hide'));
  });

  testTerminal('says so if there is nobody to show it to', (tester) async {
    share = null;
    program.say(0);
    await goLive(tester);
    expect(terminal.phase, OwnTerminalPhase.private);
    expect(terminal.shareEnd, OwnShareEnd.failed);
    await tester.pump();
    expect(program.heard.last, 'hide');
  });

  testTerminal('sends the last words of the shell, and then ends', (
    tester,
  ) async {
    program.say(0);
    await goLive(tester);
    call(2, 'a', whole: true);
    call(3, 'bye');
    program.say(5, [PartEnd.shell.index]);
    expect(terminal.phase, OwnTerminalPhase.ended);
    expect(terminal.end, PartEnd.shell);
    expect(share!.isStopped, isFalse);
    await tester.pump();
    expect(sent(), ['whole a', 'part bye']);
    await tester.pump(const Duration(seconds: 2));
    expect(share!.isStopped, isTrue);
    expect(terminal.isShared, isFalse);
  });

  testTerminal('ends when the program says something wrong', (tester) async {
    program.say(0);
    await goLive(tester);
    program.say(2, [1]);
    expect(terminal.phase, OwnTerminalPhase.ended);
    expect(terminal.end, PartEnd.crashed);
    await tester.pump(const Duration(seconds: 5));
    expect(program.isClosed, isTrue);
    expect(share!.isStopped, isTrue);
    expect(sent(), isEmpty);
  });

  testTerminal('says so when the program can not start', (tester) async {
    expect(terminal.phase, OwnTerminalPhase.ended);
    expect(terminal.end, PartEnd.noShell);
    terminal
      ..type('a')
      ..ask()
      ..pause()
      ..stopSharing();
    expect(await terminal.isBusy(), isFalse);
  }, problem: const ProcessException('null9-terminal', []));

  testTerminal('types, pastes and changes its size', (tester) async {
    program
      ..say(0)
      ..heard.clear();
    terminal
      ..type('a\x1b[0m\u{9b}\r')
      ..type('\x03')
      ..paste('b\nc')
      ..resize(10, 500)
      ..resize(20, 100);
    expect(terminal.paste('x' * (OwnTerminal.mostPasted + 1)), isFalse);
    await tester.pump();
    expect(program.takeHeard(), [
      {'text': 'a[0m'},
      {'paste': 'b\nc'},
      {
        'size': {'columns': 20, 'rows': 100},
      },
    ]);
  });

  testTerminal('says whether something still runs', (tester) async {
    program
      ..say(0)
      ..heard.clear();
    final answers = [terminal.isBusy(), terminal.isBusy()];
    await tester.pump();
    expect(program.takeHeard(), ['busy']);
    program.say(4, [1]);
    expect(await Future.wait(answers), [true, true]);
    var late = true;
    unawaited(terminal.isBusy().then((isBusy) => late = isBusy));
    await tester.pump(const Duration(seconds: 1));
    expect(late, isFalse);
  });

  testTerminal('forgets everything when it is closed', (tester) async {
    program.say(0);
    window(1, 'a', whole: true);
    await goLive(tester);
    terminal.close();
    expect(terminal.screen.isEmpty, isTrue);
    expect(share!.isStopped, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(program.isClosed, isTrue);
  });

  for (final when in ['before the question', 'before the answer', 'after it']) {
    testTerminal('shows nothing to another call, $when', (tester) async {
      program.say(0);
      terminal.ask();
      if (when != 'before the question') look(1, 'a');
      if (when == 'after it') terminal.show();
      await tester.pump();
      program.takeHeard();
      host.callChannelId = 'there';
      terminal.callChanged();
      expect(terminal.question, isNull);
      expect(terminal.isWithdrawn, isTrue);
      await tester.pump();
      expect(program.takeHeard(), when == 'after it' ? ['hide'] : isEmpty);

      // Not even back in the first one.
      host.callChannelId = 'here';
      look(1, 'a');
      terminal.show();
      call(1, 'a', whole: true);
      await tester.pump();
      expect(program.takeHeard(), isEmpty);
      expect(terminal.phase, OwnTerminalPhase.private);
      expect(shares, 0);

      if (when == 'after it') hidden(WhyHidden.asked);
      await goLive(tester);
      expect(terminal.phase, OwnTerminalPhase.live);
      expect(terminal.isWithdrawn, isFalse);
    });
  }

  testTerminal('looks at the call itself before it shows anything', (
    tester,
  ) async {
    program.say(0);
    for (final show in [terminal.show, terminal.showEmpty]) {
      terminal.ask();
      look(1, 'a');
      await tester.pump();
      program.takeHeard();
      // Nobody said so yet.
      host.callChannelId = 'there';
      show();
      await tester.pump();
      expect(program.takeHeard(), isEmpty);
      expect(terminal.question, isNull);
      host.callChannelId = 'here';
    }
    terminal
      ..ask()
      ..pause();
    look(1, 'a');
    terminal.show();
    host.callChannelId = 'there';
    call(1, 'a', whole: true);
    expect(terminal.phase, OwnTerminalPhase.private);
    expect(shares, 0);
  });

  testTerminal('says whether others just saw something new', (tester) async {
    await goLive(tester);
    call(2, 'a', whole: true);
    await tester.pump();
    expect(sent(), ['whole a']);
    expect(terminal.wasJustSeen, isFalse);
    terminal.stopSharing();
    expect(terminal.wasJustSeen, isTrue);

    // The same after a pause, also if the person stops much later.
    hidden(WhyHidden.asked);
    share = FakeSharedWatch();
    await goLive(tester);
    call(2, 'a', whole: true);
    await tester.pump();
    terminal.pause();
    expect(terminal.wasJustSeen, isTrue);
    await tester.pump(const Duration(seconds: 11));
    terminal.stopSharing();
    expect(terminal.wasJustSeen, isTrue);

    // A new share is a new question.
    hidden(WhyHidden.asked);
    share = FakeSharedWatch();
    await goLive(tester);
    call(2, 'a', whole: true);
    await tester.pump();
    expect(terminal.wasJustSeen, isFalse);
    await tester.pump(const Duration(seconds: 11));
    terminal.stopSharing();
    expect(terminal.wasJustSeen, isFalse);
  });

  testTerminal('what goes out after a pause was seen too', (tester) async {
    await goLive(tester);
    call(2, 'a', whole: true);
    await tester.pump();
    terminal.pause();
    hidden(WhyHidden.asked);
    await tester.pump(const Duration(seconds: 11));
    await goLive(tester, 'b');
    await tester.pump(const Duration(seconds: 1));
    call(3, 'b', whole: true);
    await tester.pump();
    expect(sent().last, 'whole b');
    terminal.pause();
    expect(terminal.wasJustSeen, isTrue);
  });

  testTerminal('says that the connection is lost, until there is a new one', (
    tester,
  ) async {
    await goLive(tester);
    var changes = 0;
    terminal.addListener(() => changes++);
    expect(terminal.isReconnecting, isFalse);
    unawaited(host.sockets['g']!.last.incoming.close());
    await tester.pump();
    expect((terminal.isReconnecting, changes), (true, 1));
    await tester.pump(const Duration(seconds: 1));
    expect((terminal.isReconnecting, changes), (false, 2));
  });

  testTerminal('4: nothing that comes from others reaches the shell', (
    tester,
  ) async {
    program.say(0);
    await goLive(tester);
    program.takeHeard();
    for (final message in ['{"text":"ls"}', '{"key":{"name":"enter"}}', '']) {
      host.sockets['g']!.last.incoming.add(
        Uint8List.fromList(utf8.encode(message)),
      );
    }
    await tester.pump(const Duration(seconds: 1));
    expect(
      program.takeHeard().where((one) => !jsonEncode(one).contains('picture')),
      isEmpty,
    );
    expect(terminal.phase, OwnTerminalPhase.live);
  });
}
