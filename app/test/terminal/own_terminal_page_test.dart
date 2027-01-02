import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/command_line.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/terminal/own_terminal.dart';
import 'package:null9/terminal/terminal_part.dart';
import 'package:null9/terminal/terminal_text.dart';

import 'fake_terminal.dart';
import 'terminal_app.dart';

const _tess = WatchDevice('tess:1', 'key', WatchTrust.notCompared);

/// The window of the person's own terminal, opened as people do it, in the whole app.
void main() {
  late TerminalApp app;

  FakeTerminalProgram program() => app.program;
  FakeSharedWatch? shared() => app.calls.watching.terminalAgreement?.shared;
  OwnTerminal own() => app.terminals.own!;
  final showIt = find.text('Show it to the call');
  final question = find.text('The others are about to see this');

  void window(int number, String text) =>
      program().say(1, pictureBytes(number, text, whole: true));

  Future<void> openTerminal(WidgetTester tester) async {
    await app.open();
    await app.press('Share');
    await app.press('Terminal');
    expect(find.text('Nobody sees it yet'), findsOneWidget);
    await app.press('Open a terminal');
    program().say(0);
    window(1, r'ann@desk:~$ ');
    await app.settle();
  }

  List<Object?> typed() => [
    for (final one in program().heard)
      if (one case {'text': final text}) text,
  ];

  Future<void> goLive(WidgetTester tester, {bool isWatched = true}) async {
    await tester.tap(showIt);
    program().say(6, pictureBytes(1, 'cargo test', whole: true));
    await app.settle();
    await tester.tap(find.text('Show this'));
    program().say(2, pictureBytes(1, 'cargo test', whole: true));
    if (isWatched) {
      app.calls.watching.terminalAgreement!
        ..shared!.viewers = const [_tess]
        ..onChanged();
    }
    await app.settle();
  }

  void testPage(String about, WidgetTesterCallback body) =>
      testWidgets(about, (tester) async {
        app = TerminalApp(tester);
        await body(tester);
        await app.close();
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testPage('is only there for those who want to try it', (tester) async {
    await app.open(isOn: false);
    await app.press('Share');
    expect(find.text('Terminal'), findsNothing);
    expect(find.text('Share your screen'), findsWidgets);
  });

  testPage('the command is only there for them too', (tester) async {
    await app.open(isOn: false, interface: commandLineInterface.id);
    final line = find.descendant(
      of: find.byType(CommandLine),
      matching: find.byType(EditableText),
    );
    await tester.enterText(line, '/term');
    await app.settle();
    expect(find.textContaining('Open a terminal'), findsNothing);
    await tester.enterText(line, '/terminal');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(app.system.log, isEmpty);
    expect(app.terminals.own, isNull);
  });

  testPage('opens with a command', (tester) async {
    await app.open(interface: commandLineInterface.id);
    final line = find.descendant(
      of: find.byType(CommandLine),
      matching: find.byType(EditableText),
    );
    await tester.enterText(line, '/terminal');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(app.system.log, ['open Terminal, Null9']);
    expect(shared(), isNull);
  });

  testPage('opens for the person alone, in a window of its own', (
    tester,
  ) async {
    await openTerminal(tester);
    expect(app.system.log, ['open Terminal, Null9']);
    expect(find.text('Only you see this'), findsOneWidget);
    expect(tester.viewOf(showIt).viewId, app.system.opened.keys.single);
    expect(shared(), isNull);
    // The size of the window, at once.
    expect(
      program().heard.whereType<Map<Object?, Object?>>().where(
        (one) => one.containsKey('size'),
      ),
      isNotEmpty,
    );
    // Nothing in the call panel, as it is nobody's business yet.
    expect(find.text('You show a terminal'), findsNothing);
  });

  testPage('everything typed goes to the shell, also Tab and Escape', (
    tester,
  ) async {
    await openTerminal(tester);
    program().takeHeard();
    await app.change('', (0, 0), 'ls -l');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await app.settle();
    expect(
      program().heard.where((one) => !jsonEncode(one).contains('picture')),
      [
        {'text': 'ls -l'},
        for (final name in ['enter', 'tab', 'escape'])
          {
            'key': {'name': name},
          },
        {
          'key': {
            'name': {'char': 'c'},
            'ctrl': true,
          },
        },
        {
          'key': {
            'name': {'char': 'b'},
            'alt': true,
          },
        },
        {
          'key': {
            'name': {'f': 5},
            'shift': true,
          },
        },
      ],
    );
    expect(own().phase, OwnTerminalPhase.private);
  });

  testPage('text of an input method comes once it is done', (tester) async {
    await openTerminal(tester);
    program().takeHeard();
    await app.change('', (0, 0), 'ni', composing: (0, 2));
    await tester.pump();
    expect(find.text('ni'), findsOneWidget);
    expect(jsonEncode(program().heard), isNot(contains('text')));
    // It chooses with Enter.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(jsonEncode(program().heard), isNot(contains('enter')));
    await app.change('ni', (0, 2), '你');
    await app.settle();
    expect(program().heard, contains(equals({'text': '你'})));
    expect(find.text('ni'), findsNothing);

    // Windows says only at the end that what it showed was right.
    program().takeHeard();
    await app.change('', (0, 0), '你好', composing: (0, 2));
    await app.change('你好', (-1, -1), '');
    // Korean goes on with the next sign at once.
    await app.change('', (0, 0), '한', composing: (0, 1));
    await app.change('한', (1, 1), 'ㄱ', composing: (1, 2));
    await app.change('한ㄱ', (1, 2), '글', composing: (1, 2));
    await app.change('한글', (-1, -1), '');
    // One that was given up.
    await app.change('', (0, 0), 'x', composing: (0, 1));
    await app.change('x', (0, 1), '');
    // A word that only got longer, and one that is right as it is.
    await app.change('', (0, 0), 'ka', composing: (0, 2));
    await app.change('ka', (0, 2), 'kana');
    await app.change('', (0, 0), 'ok', composing: (0, 2));
    await app.change('ok', (0, 2), 'ok');
    await app.settle();
    expect(typed(), ['你好', '한', '글', 'kana', 'ok']);
  });

  testPage('fast typing comes once and in order', (tester) async {
    await openTerminal(tester);
    program().takeHeard();
    // The system had not heard yet that we took the first ones.
    await app.change('', (0, 0), 'l');
    await app.change('l', (1, 1), 's');
    await app.change('ls', (2, 2), 's');
    // Keys come before the text of the keys before them.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyX, character: 'x');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyY, character: 'y');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.change('', (0, 0), 'x');
    expect(jsonEncode(program().heard), isNot(contains('enter')));
    await app.change('', (0, 0), 'y');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyX);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyY);
    await app.settle();
    expect(
      program().heard.where((one) => !jsonEncode(one).contains('picture')),
      [
        for (final text in ['l', 's', 's', 'x', 'y']) {'text': text},
        {
          'key': {'name': 'enter'},
        },
      ],
    );

    // An input method can keep a key, and then nothing comes.
    program().takeHeard();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, character: 'z');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(jsonEncode(program().heard), contains('enter'));
  });

  testPage('shows what the call would see, and Enter agrees to nothing', (
    tester,
  ) async {
    await openTerminal(tester);
    await tester.tap(showIt);
    program().say(6, pictureBytes(1, 'cargo test', whole: true));
    await app.settle();
    expect(question, findsOneWidget);
    expect(find.textContaining('Everyone in Workshop sees all'), findsOne);
    expect(find.textContaining('2 people are in the call'), findsOneWidget);
    expect(find.text('cargo test\n', findRichText: true), findsOneWidget);

    // Someone who still types does not agree with it, and the shell gets nothing either.
    program().takeHeard();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await app.settle();
    expect(question, findsOneWidget);
    expect(jsonEncode(program().heard), isNot(contains('show')));
    expect(jsonEncode(program().heard), isNot(contains('key')));

    window(2, 'more');
    await app.settle();
    expect(find.textContaining('Something still prints here'), findsOne);
    await tester.tap(find.text('Show this'));
    program().say(3, [WhyHidden.changed.index]);
    program().say(6, pictureBytes(2, 'more', whole: true));
    await app.settle();
    expect(find.textContaining('so nothing was shown'), findsOneWidget);
    expect(shared(), isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(question, findsNothing);
    expect(find.text('Only you see this'), findsOneWidget);
  });

  testPage('says who reads it, and pauses and stops with one press', (
    tester,
  ) async {
    await openTerminal(tester);
    await goLive(tester, isWatched: false);
    expect(find.text('Live: nobody watches yet'), findsOneWidget);
    expect(
      find.text('Everyone in the call can read all of this'),
      findsOneWidget,
    );
    expect(find.text('You show a terminal'), findsOneWidget);
    app.calls.watching.terminalAgreement!
      ..shared!.viewers = const [_tess]
      ..onChanged();
    await app.settle();
    expect(find.text('Live: 1 person watches'), findsOneWidget);

    await tester.tap(find.text('Live: 1 person watches'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Who watches your terminal'), findsOneWidget);
    await tester.tap(find.text('Take out'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Take out').last);
    await tester.pump(const Duration(seconds: 1));
    expect(shared()!.takenOut, {'tess'});
    await tester.tap(find.text('Close'));
    await tester.pump(const Duration(seconds: 1));

    final inWindow = app.system.opened.keys.single;
    Finder button(String text) => find.byElementPredicate(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data == text &&
          View.of(element).viewId == inWindow,
    );
    await tester.tap(button('Pause'));
    await app.settle();
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Your terminal is paused'), findsOneWidget);
    expect(own().phase, OwnTerminalPhase.paused);

    await tester.tap(button('Stop'));
    await app.settle();
    expect(find.text('Only you see this'), findsOneWidget);
    expect(shared()!.isStopped, isTrue);
    expect(find.text('You show a terminal'), findsNothing);
  });

  testPage('a note and a question leave the size as it is', (tester) async {
    await openTerminal(tester);
    await goLive(tester);
    program().say(2, pictureBytes(2, 'token', whole: true));
    await app.settle();
    await tester.tap(find.bySemanticsLabel('Pause your terminal'));
    program().say(3, [WhyHidden.asked.index]);
    await app.settle();
    // It was live a moment ago, so a secret must be changed now.
    final note = find.textContaining('change it now', findRichText: true);
    expect(note, findsOneWidget);
    await tester.tap(find.text('Go on…'));
    program().say(6, pictureBytes(2, 'token', whole: true));
    await app.settle();
    expect(note, findsNothing);
    await tester.tap(find.text('Start with an empty screen'));
    program().say(2, pictureBytes(3, '', whole: true));
    await app.settle();
    expect(own().phase, OwnTerminalPhase.live);
    // Windows would draw old text again with each new one.
    expect(
      program().heard.whereType<Map<Object?, Object?>>().where(
        (one) => one.containsKey('size'),
      ),
      hasLength(1),
    );
  });

  testPage('the question goes when a moderator moves the person', (
    tester,
  ) async {
    await openTerminal(tester);
    await tester.tap(showIt);
    program().say(6, pictureBytes(1, 'cargo test', whole: true));
    await app.settle();
    expect(question, findsOneWidget);
    program().takeHeard();
    app.calls.watching.terminalHost.callChannelId = 'lounge';
    app.terminals.callChanged();
    await app.settle();
    expect(question, findsNothing);
    expect(find.text('Show this'), findsNothing);
    expect(
      find.textContaining('Nothing was shown', findRichText: true),
      findsOneWidget,
    );
    program().say(2, pictureBytes(1, 'cargo test', whole: true));
    await app.settle();
    expect(jsonEncode(program().heard), isNot(contains('show')));
    expect(own().phase, OwnTerminalPhase.private);
    expect(shared(), isNull);
  });

  testPage('the question shows every row, smaller if it has to be', (
    tester,
  ) async {
    await openTerminal(tester);
    await tester.tap(showIt);
    final rows = [for (var i = 0; i < 45; i++) 'row $i'].join('\n');
    program().say(6, pictureBytes(1, rows, whole: true));
    await app.settle();
    final top = tester.getRect(find.text('row 0\n', findRichText: true));
    final end = tester.getRect(find.text('row 44\n', findRichText: true));
    expect(
      top.top,
      greaterThanOrEqualTo(tester.getRect(question).bottom.floor()),
    );
    expect(
      end.bottom,
      lessThanOrEqualTo(
        tester.getRect(find.textContaining('Everyone in Workshop sees')).top,
      ),
    );
    FilledButton button() => tester.widget(
      find.ancestor(
        of: find.text('Show this'),
        matching: find.bySubtype<FilledButton>(),
      ),
    );
    expect(button().onPressed, isNotNull);

    // Nobody can read this, so nobody can agree to it.
    tester.view.physicalSize = const Size(1440, 400);
    await app.settle();
    expect(find.textContaining('Make the window larger'), findsOneWidget);
    expect(button().onPressed, isNull);
    tester.view.physicalSize = const Size(1440, 900);
    await app.settle();
    expect(button().onPressed, isNotNull);
  });

  testPage('rows that are missing in the question are not agreed to', (
    tester,
  ) async {
    await openTerminal(tester);
    await tester.tap(showIt);
    program().say(6, pictureBytes(1, '!much', whole: true));
    await app.settle();
    expect(find.textContaining('rows are missing here'), findsOneWidget);
    program().takeHeard();
    await tester.tap(find.text('Show this'), warnIfMissed: false);
    own().show();
    await app.settle();
    expect(jsonEncode(program().heard), isNot(contains('show')));
    expect(question, findsOneWidget);
    await tester.tap(find.text('Start with an empty screen'));
    await app.settle();
    expect(program().heard, contains(equals({'show': 'empty'})));
  });

  testPage('no new shell without a window', (tester) async {
    await openTerminal(tester);
    app.terminals
      ..closeOwn()
      ..openAnew();
    expect(app.terminals.own, isNull);
  });

  testPage('the call panel pauses it too', (tester) async {
    await openTerminal(tester);
    await goLive(tester);
    await tester.tap(find.bySemanticsLabel('Pause your terminal'));
    await app.settle();
    expect(own().phase, OwnTerminalPhase.paused);
  });

  testPage('asks before several lines are pasted', (tester) async {
    await openTerminal(tester);
    Future<void> paste(String text) async {
      app.pasted = text;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(seconds: 1));
    }

    program().takeHeard();
    await paste('ls');
    await app.settle();
    expect(program().heard, contains(equals({'paste': 'ls'})));
    program().takeHeard();
    await paste('git fetch\ngit\u202e merge\n');
    expect(find.text('Paste 2 lines?'), findsOneWidget);
    // What can't be seen could hide what the line does.
    expect(find.text('git fetch\ngit\ufffd merge\n'), findsOneWidget);
    // Enter does not agree.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Paste 2 lines?'), findsNothing);
    expect(jsonEncode(program().heard), isNot(contains('paste')));
    await paste('rm x\n');
    expect(find.text('Paste and run it?'), findsOneWidget);
    await tester.tap(find.text('Paste'));
    await tester.pump(const Duration(seconds: 1));
    await app.settle();
    expect(program().heard, contains(equals({'paste': 'rm x\n'})));
  });

  testPage('Ctrl+Shift+F6 leads to the buttons', (tester) async {
    await openTerminal(tester);
    await goLive(tester);
    await tester.tap(find.byType(TerminalText));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f6);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await app.settle();
    expect(own().hasKeyboard, isFalse);
  });

  testPage('closing asks only while something runs in it', (tester) async {
    await openTerminal(tester);
    final view = app.system.opened.keys.single;
    app.system.askToClose(view);
    program().say(4, [1]);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Close the terminal?'), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await tester.pump(const Duration(seconds: 1));
    expect(app.system.opened, hasLength(1));

    app.system.askToClose(view);
    program().say(4, [0]);
    await tester.pumpAndSettle();
    expect(app.system.opened, isEmpty);
    expect(app.terminals.own, isNull);
    expect(program().isClosed, isTrue);
  });

  testPage('says when the shell has ended, and can open another', (
    tester,
  ) async {
    await openTerminal(tester);
    program().say(5, [0]);
    await app.settle();
    expect(find.text('The terminal has ended'), findsOneWidget);
    final next = FakeTerminalProgram();
    app.calls.watching.terminalProgram = next;
    await tester.tap(find.text('Open a new one'));
    await app.settle();
    next.say(0);
    await app.settle();
    expect(find.text('Only you see this'), findsOneWidget);
    expect(app.system.opened, hasLength(1));
    next.end();
  });

  testPage('closes without a window', (tester) async {
    await app.open();
    app.system.failure = PlatformException(code: 'no');
    await app.press('Share');
    await app.press('Terminal');
    await app.press('Open a terminal');
    expect(find.text("The window couldn't be opened"), findsOneWidget);
    expect(app.terminals.own, isNull);
  });
}
