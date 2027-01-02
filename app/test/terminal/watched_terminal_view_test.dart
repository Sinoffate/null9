import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/watch_agreement.dart';
import 'package:null9/terminal/terminal_text.dart';

import 'fake_terminal.dart';
import 'terminal_app.dart';

const _tess = WatchDevice('tess:1', 'key', WatchTrust.notCompared);
const _me = WatchDevice('ann:1', 'mine', WatchTrust.notCompared);

/// Watching the terminal of someone else, in the whole app.
void main() {
  late TerminalApp app;

  FakeTerminalAgreement agreement() => app.calls.watching.terminalAgreement!;
  FakeWatch watch() => agreement().watches.last;
  void hear(String message) => app
      .calls
      .watching
      .terminalHost
      .sockets['g']!
      .last
      .incoming
      .add(utf8.encode(message));
  Finder row(String text) => find.text('$text\n', findRichText: true);

  /// Nobody may take what a program draws for something of Null9.
  void expectFrame({bool isNarrow = false}) {
    expect(find.text('Terminal of Tess'), findsOneWidget);
    expect(
      find.text(
        isNarrow
            ? 'You can only watch'
            : 'Everyone in the call can read this. You can only watch',
      ),
      findsOneWidget,
    );
  }

  Future<void> openIt({bool isPhone = false}) async {
    await app.open(
      hasProgram: !isPhone,
      size: isPhone ? const Size(390, 844) : const Size(1440, 900),
    );
    await app.present(terminals: ['g']);
    if (isPhone) {
      await app.tester.tap(find.byTooltip('Back'));
      await app.settle();
    }
    await app.tester.tap(find.byTooltip("Watch Tess's terminal").first);
    await app.settle();
    watch()
      ..sharer = _tess
      ..viewers = const [_me];
    agreement().onChanged();
    await app.settle();
  }

  void testView(
    String about,
    WidgetTesterCallback body, {
    TargetPlatform platform = TargetPlatform.linux,
  }) => testWidgets(about, (tester) async {
    app = TerminalApp(tester);
    await body(tester);
    await app.close();
  }, variant: TargetPlatformVariant.only(platform));

  testView('is only there for those who want to try it', (tester) async {
    await app.open(isOn: false);
    await app.present(terminals: ['g']);
    expect(find.byTooltip("Watch Tess's terminal"), findsNothing);
    expect(find.byIcon(Icons.terminal), findsNothing);
  });

  testView('stands in a frame with the name, whatever its state', (
    tester,
  ) async {
    await openIt();
    expectFrame();
    expect(find.text('Waiting for the picture'), findsOneWidget);

    hear('1 cargo');
    await app.settle();
    expectFrame();
    expect(row('cargo'), findsOneWidget);
    expect(find.text('Waiting for the picture'), findsNothing);
    expect(find.text('1 viewer'), findsOneWidget);

    hear('1 paused');
    await app.settle();
    expectFrame();
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Tess goes on when they are ready'), findsOneWidget);
    expect(row('cargo'), findsOneWidget);

    hear('1 more');
    await app.settle();
    expect(find.text('Paused'), findsNothing);
    expect(row('more'), findsOneWidget);
  });

  testView('has the name from the server of the call', (tester) async {
    await openIt();
    hear('1 cargo');
    await app.settle();
    await tester.tap(find.byTooltip('Open in its own window'));
    await app.settle();
    app.model.session!.selectServer(TerminalApp.otherServer);
    await app.settle();
    expect(app.model.session!.nameOf('tess'), 'Raid lead');
    expect(find.text('Terminal of Tess'), findsOneWidget);
    expect(find.bySemanticsLabel("Watching Tess's terminal"), findsOneWidget);
    expect(find.text('Terminal of Raid lead'), findsNothing);
  });

  testView('keys change nothing but the view', (tester) async {
    await openIt();
    hear('1 cargo');
    await app.settle();
    final before = tester.widget<TerminalText>(find.byType(TerminalText));
    await tester.sendKeyEvent(LogicalKeyboardKey.equal, character: '+');
    await app.settle();
    final after = tester.widget<TerminalText>(find.byType(TerminalText));
    expect(after.font.size, greaterThan(before.font.size));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    // There is no text field for it, and nothing goes out.
    expect(tester.testTextInput.hasAnyClients, isFalse);
    expect(app.calls.watching.terminalHost.sockets['g']!.last.sent, isEmpty);
    for (var i = 0; i < 30; i++) {
      await tester.tap(find.byTooltip('Larger text'));
      await tester.pump();
    }
    expect(
      tester.widget<TerminalText>(find.byType(TerminalText)).font.size,
      40,
    );
  });

  testView('the text goes as soon as it is over', (tester) async {
    await openIt();
    hear('1 cargo');
    await app.settle();
    watch()
      ..phase = WatchPhase.ended
      ..end = WatchEnd.over;
    agreement().onChanged();
    await app.settle();
    expect(row('cargo'), findsNothing);
    expect(find.text('Tess stopped sharing the terminal'), findsOneWidget);
    await app.press('Close');
    expect(app.terminals.watched, isEmpty);
    expect(find.text('Tess stopped sharing the terminal'), findsNothing);
  });

  testView('one that sends nonsense is closed, and can be opened again', (
    tester,
  ) async {
    await openIt();
    for (var i = 0; i < 3; i++) {
      hear('1 wrong');
    }
    await app.settle();
    expect(find.text('This terminal was closed'), findsOneWidget);
    await tester.tap(find.text('Open it again'));
    await app.settle();
    expect(agreement().watches, hasLength(2));
    expect(find.text('Waiting for the picture'), findsOneWidget);
  });

  testView('a device with a warning is asked about first', (tester) async {
    await openIt();
    watch().phase = WatchPhase.asking;
    agreement().onChanged();
    await app.settle();
    expect(find.text('Is this Tess?'), findsOneWidget);
    expect(find.byType(TerminalText), findsNothing);
    await tester.tap(find.text('Watch anyway'));
    expect(watch().isAccepted, isTrue);
  });

  testView('has the frame in a window of its own and in full screen too', (
    tester,
  ) async {
    await openIt();
    hear('1 cargo');
    await app.settle();
    await tester.tap(find.byTooltip('Full screen'));
    await app.settle();
    expect(app.system.log, ['open Terminal of Tess in full screen']);
    expectFrame();
    expect(tester.viewOf(row('cargo')), app.system.opened.values.single);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(app.system.opened, isEmpty);
    expectFrame();

    await tester.tap(find.byTooltip('Open in its own window'));
    await app.settle();
    expect(find.text('It is open in its own window'), findsOneWidget);
    app.system.askToClose(app.system.opened.keys.single);
    await app.settle();
    expect(app.system.opened, isEmpty);
    expect(row('cargo'), findsOneWidget);
  });

  testView('works on a phone, where two fingers change the size', (
    tester,
  ) async {
    await openIt(isPhone: true);
    hear('1 cargo');
    await app.settle();
    expectFrame(isNarrow: true);
    expect(find.byTooltip('Open in its own window'), findsNothing);
    double size() =>
        tester.widget<TerminalText>(find.byType(TerminalText)).font.size;
    final before = size();
    final middle = tester.getCenter(find.byType(TerminalText));
    final one = await tester.startGesture(middle - const Offset(30, 0));
    final other = await tester.startGesture(middle + const Offset(30, 0));
    await one.moveBy(const Offset(-30, 0));
    await other.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(size(), closeTo(before * 2, 0.6));
    await one.up();
    await other.up();
    await app.settle();
  }, platform: TargetPlatform.android);
}
