import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/terminal/own_terminal.dart';
import 'package:null9/terminal/terminal_part.dart';
import 'package:null9/terminal/terminal_text.dart';
import 'package:null9/updates/update_checks.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import '../stream_windows/fake_windows.dart';
import 'fake_terminal.dart';

const _tess = WatchDevice('tess:1', 'key', WatchTrust.notCompared);

/// The window of the person's own terminal, opened as people do it, in the whole app.
void main() {
  late FakeLive live;
  late FakeCallService calls;
  late FakeWindows system;
  late FakeTerminalProgram program;
  late List<MethodCall> clipboard;
  String? pasted;

  OwnTerminal own() => calls.watching.terminals.own!;
  final showIt = find.text('Show it to the call');
  final question = find.text('The others are about to see this');

  Future<void> press(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  Future<void> openApp(WidgetTester tester, {bool isOn = true}) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view
      ..physicalSize = const Size(1440, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    clipboard = [];
    pasted = null;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method.startsWith('Clipboard')) clipboard.add(call);
        return call.method == 'Clipboard.getData' ? {'text': pasted} : null;
      },
    );
    live = FakeLive();
    program = FakeTerminalProgram();
    calls = FakeCallService()..watching.terminalProgram = program;
    system = FakeWindows(tester);
    final api = FakeNull9Api()
      ..memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'tess', username: 'tess.l', displayName: 'Tess'),
      ];
    final server = ServerAddress.parse('voice.example.org');
    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = isOn;
    final app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(server, 'token', api.account),
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
    );
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: FakeNotices(),
    );
    addTearDown(notifications.dispose);
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
        notifications: notifications,
        streamWindows: StreamWindows(system),
      ),
    );
    await app.start();
    await tester.pumpAndSettle();
    live.ready({'s1': 100});
    await tester.pumpAndSettle();
    addTearDown(app.dispose);
    await tester.tap(find.text('Workshop').first);
    await tester.pumpAndSettle();
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      people: [FakeCallService.me],
    );
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess'],
      'calls': {
        'workshop': {'ann': <String, Object?>{}, 'tess': <String, Object?>{}},
      },
    });
    await tester.pumpAndSettle();
  }

  /// Frames that stay the same, without waiting for the clock of the pictures.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  void window(int number, String text) =>
      program.say(1, pictureBytes(number, text, whole: true));

  Future<void> openTerminal(WidgetTester tester) async {
    await openApp(tester);
    await press(tester, 'Share');
    await press(tester, 'Terminal');
    expect(find.text('Nobody sees it yet'), findsOneWidget);
    await press(tester, 'Open a terminal');
    program.say(0);
    window(1, r'ann@desk:~$ ');
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    calls.watching.terminals.reset();
    program.end();
    await tester.pumpAndSettle(const Duration(seconds: 1));
  }

  Future<void> goLive(WidgetTester tester, {bool isWatched = true}) async {
    await tester.tap(showIt);
    program.say(6, pictureBytes(1, 'cargo test', whole: true));
    await settle(tester);
    await tester.tap(find.text('Show this'));
    program.say(2, pictureBytes(1, 'cargo test', whole: true));
    if (isWatched) {
      calls.watching.terminalAgreement!
        ..shared!.viewers = const [_tess]
        ..onChanged();
    }
    await settle(tester);
  }

  void testPage(String about, WidgetTesterCallback body) =>
      testWidgets(about, (tester) async {
        await body(tester);
        await close(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testPage('is only there for those who want to try it', (tester) async {
    await openApp(tester, isOn: false);
    await press(tester, 'Share');
    expect(find.text('Terminal'), findsNothing);
    expect(find.text('Share your screen'), findsWidgets);
  });

  testPage('opens for the person alone, in a window of its own', (
    tester,
  ) async {
    await openTerminal(tester);
    expect(system.log, ['open Terminal, Null9']);
    expect(find.text('Only you see this'), findsOneWidget);
    expect(tester.viewOf(showIt).viewId, system.opened.keys.single);
    expect(calls.watching.terminalAgreement?.shared, isNull);
    // The size of the window, at once.
    expect(
      program.heard.whereType<Map<Object?, Object?>>().where(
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
    program.takeHeard();
    tester.testTextInput.enterText('ls -l');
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
    await settle(tester);
    expect(program.heard.where((one) => !jsonEncode(one).contains('picture')), [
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
    ]);
    expect(own().phase, OwnTerminalPhase.private);
  });

  testPage('text of an input method comes once it is done', (tester) async {
    await openTerminal(tester);
    program.takeHeard();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'ni',
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump();
    expect(find.text('ni'), findsOneWidget);
    expect(jsonEncode(program.heard), isNot(contains('text')));
    // It chooses with Enter.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(jsonEncode(program.heard), isNot(contains('enter')));
    tester.testTextInput.updateEditingValue(const TextEditingValue(text: '你'));
    await settle(tester);
    expect(program.heard, contains(equals({'text': '你'})));
    expect(find.text('ni'), findsNothing);
  });

  testPage('shows what the call would see, and Enter agrees to nothing', (
    tester,
  ) async {
    await openTerminal(tester);
    await tester.tap(showIt);
    program.say(6, pictureBytes(1, 'cargo test', whole: true));
    await settle(tester);
    expect(question, findsOneWidget);
    expect(find.textContaining('Everyone in Workshop sees all'), findsOne);
    expect(find.textContaining('2 people are in the call'), findsOneWidget);
    expect(find.text('cargo test\n', findRichText: true), findsOneWidget);

    // Someone who still types does not agree with it, and the shell gets nothing either.
    program.takeHeard();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester);
    expect(question, findsOneWidget);
    expect(jsonEncode(program.heard), isNot(contains('show')));
    expect(jsonEncode(program.heard), isNot(contains('key')));

    window(2, 'more');
    await settle(tester);
    expect(find.textContaining('Something still prints here'), findsOne);
    await tester.tap(find.text('Show this'));
    program.say(3, [WhyHidden.changed.index]);
    program.say(6, pictureBytes(2, 'more', whole: true));
    await settle(tester);
    expect(find.textContaining('so nothing was shown'), findsOneWidget);
    expect(calls.watching.terminalAgreement?.shared, isNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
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
    calls.watching.terminalAgreement!
      ..shared!.viewers = const [_tess]
      ..onChanged();
    await settle(tester);
    expect(find.text('Live: 1 person watches'), findsOneWidget);

    await tester.tap(find.text('Live: 1 person watches'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Who watches your terminal'), findsOneWidget);
    await tester.tap(find.text('Take out'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Take out').last);
    await tester.pump(const Duration(seconds: 1));
    expect(calls.watching.terminalAgreement!.shared!.takenOut, {'tess'});
    await tester.tap(find.text('Close'));
    await tester.pump(const Duration(seconds: 1));

    final inWindow = system.opened.keys.single;
    Finder button(String text) => find.byElementPredicate(
      (element) =>
          element.widget is Text &&
          (element.widget as Text).data == text &&
          View.of(element).viewId == inWindow,
    );
    await tester.tap(button('Pause'));
    await settle(tester);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Your terminal is paused'), findsOneWidget);
    expect(own().phase, OwnTerminalPhase.paused);

    await tester.tap(button('Stop'));
    await settle(tester);
    expect(find.text('Only you see this'), findsOneWidget);
    expect(calls.watching.terminalAgreement!.shared!.isStopped, isTrue);
    expect(find.text('You show a terminal'), findsNothing);
  });

  testPage('the call panel pauses it too', (tester) async {
    await openTerminal(tester);
    await goLive(tester);
    await tester.tap(find.bySemanticsLabel('Pause your terminal'));
    await settle(tester);
    expect(own().phase, OwnTerminalPhase.paused);
  });

  testPage('asks before several lines are pasted', (tester) async {
    await openTerminal(tester);
    Future<void> paste(String text) async {
      pasted = text;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(seconds: 1));
    }

    program.takeHeard();
    await paste('ls');
    await settle(tester);
    expect(program.heard, contains(equals({'paste': 'ls'})));
    program.takeHeard();
    await paste('git fetch\ngit\u202e merge\n');
    expect(find.text('Paste 2 lines?'), findsOneWidget);
    // What can't be seen could hide what the line does.
    expect(find.text('git fetch\ngit\ufffd merge\n'), findsOneWidget);
    // Enter does not agree.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Paste 2 lines?'), findsNothing);
    expect(jsonEncode(program.heard), isNot(contains('paste')));
    await paste('rm x\n');
    expect(find.text('Paste and run it?'), findsOneWidget);
    await tester.tap(find.text('Paste'));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(program.heard, contains(equals({'paste': 'rm x\n'})));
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
    await settle(tester);
    expect(own().hasKeyboard, isFalse);
  });

  testPage('closing asks only while something runs in it', (tester) async {
    await openTerminal(tester);
    final view = system.opened.keys.single;
    system.askToClose(view);
    program.say(4, [1]);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Close the terminal?'), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await tester.pump(const Duration(seconds: 1));
    expect(system.opened, hasLength(1));

    system.askToClose(view);
    program.say(4, [0]);
    await tester.pumpAndSettle();
    expect(system.opened, isEmpty);
    expect(calls.watching.terminals.own, isNull);
    expect(program.isClosed, isTrue);
  });

  testPage('says when the shell has ended, and can open another', (
    tester,
  ) async {
    await openTerminal(tester);
    program.say(5, [0]);
    await settle(tester);
    expect(find.text('The terminal has ended'), findsOneWidget);
    final next = FakeTerminalProgram();
    calls.watching.terminalProgram = next;
    await tester.tap(find.text('Open a new one'));
    await settle(tester);
    next.say(0);
    await settle(tester);
    expect(find.text('Only you see this'), findsOneWidget);
    expect(system.opened, hasLength(1));
    next.end();
  });

  testPage('closes without a window', (tester) async {
    await openApp(tester);
    system.failure = PlatformException(code: 'no');
    await press(tester, 'Share');
    await press(tester, 'Terminal');
    await press(tester, 'Open a terminal');
    expect(find.text("The window couldn't be opened"), findsOneWidget);
    expect(calls.watching.terminals.own, isNull);
  });
}
