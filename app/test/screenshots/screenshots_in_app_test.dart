import 'dart:math' show Rectangle;
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/screenshots/drawing.dart' as drawing;
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/call_places.dart';
import 'package:null9/screens/encryption_sign.dart';
import 'package:null9/screenshots/mark_up.dart';
import 'package:null9/screenshots/mark_up_page.dart';
import 'package:null9/screenshots/part_picker.dart';
import 'package:null9/screenshots/screen_camera.dart';
import 'package:null9/screenshots/screenshot_window.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:screenshot/screenshot.dart';

import '../direct/fake_direct.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../permissions/open_app.dart';
import '../stream_windows/fake_windows.dart';
import '../voice_input/fake_watcher.dart';
import 'pictures.dart';

/// Screenshots from the key to the message, on the app's real screens.
void main() {
  late OpenApp app;
  late FakeHotkeyWatcher watcher;
  late FakeWindows windows;
  late FakeCamera camera;

  Future<void> open(
    WidgetTester tester, {
    ServerDetails? server,
    bool tries = true,
    FakeDirect? direct,
  }) async {
    app = OpenApp()
      ..api.serverList = [server ?? serverWith(maxFileBytes: 25000000)]
      ..screenCamera = camera = FakeCamera()
      ..streamWindows = StreamWindows(windows = FakeWindows(tester))
      ..settings.isTestVersion = true
      ..settings.triesLater = tries;
    if (direct != null) {
      app.direct = direct;
      app.settings.triesNext = true;
    }
    watcher = FakeHotkeyWatcher();
    final hotkeys = app.hotkeys = Hotkeys(
      voice: app.voice,
      watchers: KeyWatchers(
        talk: FakeWatcher(),
        held: FakeHeldKeysWatcher(),
        hotkeys: watcher,
      ),
      save: (_) {},
      choices: const HotkeyChoices().having(
        HotkeyAction.screenshot,
        const Hotkey(HoldKey.m, ctrl: true),
      ),
    );
    addTearDown(hotkeys.dispose);
    await app.open(tester);
    app.api.log.clear();
  }

  Future<void> press(WidgetTester tester) async {
    watcher.press(HotkeyAction.screenshot.name);
    await settle(tester);
  }

  /// Takes the whole screen.
  Future<void> shoot(WidgetTester tester) async {
    await press(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  /// Everything that goes to the server with a message.
  Iterable<String> sent() => app.api.log.where(
    (asked) =>
        asked.startsWith('send') ||
        asked.startsWith('announce') ||
        asked.startsWith('upload'),
  );

  testDesktop('the key does nothing while the switch is off', (tester) async {
    await open(tester, tries: false);
    expect(watcher.watching, isNull);
    await press(tester);
    expect(camera.taken, isEmpty);

    app.settings.triesLater = true;
    await tester.pumpAndSettle();
    expect(watcher.watching, contains('screenshot'));
    app.settings.triesLater = false;
    await tester.pumpAndSettle();
    expect(watcher.watching, isNull);
  });

  testDesktop('a part is picked, and sent only with a press', (tester) async {
    await open(tester);
    await press(tester);
    expect(windows.log, [
      'open Pick a part of the screen over everything, out of captures',
    ]);
    final box = tester.getRect(find.byType(PartPicker));
    final scale = box.height / 300;
    final drag = await tester.startGesture(
      box.topLeft + const Offset(50, 40) * scale,
      kind: PointerDeviceKind.mouse,
      view: tester.viewOf(find.byType(PartPicker)),
    );
    await drag.moveBy(const Offset(60, 30) * scale);
    await tester.pump();
    expect(find.text('60 × 30'), findsOneWidget);
    await drag.up();
    await settle(tester);
    expect(find.byType(PartPicker), findsNothing);
    expect(windows.opened, hasLength(1));
    expect(find.text('To #netcode on nullHybrid'), findsOneWidget);
    expect(sent(), isEmpty);

    await tester.enterText(
      find.widgetWithText(TextField, 'Message'),
      'the new map',
    );
    await tester.pump();
    await tap(tester, 'Send');
    expect(sent(), [
      'announce screenshot.png',
      startsWith('upload'),
      'send the new map',
    ]);
    expect(windows.opened, isEmpty);
    final file = app.api.contents.values.single;
    final pixels = await tester.runAsync(() => readPng(file));
    expect(
      pixels!.bytes,
      picture(400, 300).cutOut(const Rectangle(50, 40, 60, 30))!.bytes,
    );
  });

  testDesktop('nothing of what was covered is sent', (tester) async {
    await open(tester);
    await shoot(tester);
    final content = tester.widget<MarkUp>(find.byType(MarkUp));
    content.drawing.add(
      const drawing.Mark(drawing.MarkKind.cover, [
        Offset(10, 10),
        Offset(110, 60),
      ], color: Color(0xFF000000)),
    );
    await tester.pump();
    await tap(tester, 'Send');
    final pixels = (await tester.runAsync(
      () => readPng(app.api.contents.values.single),
    ))!;
    final covered = pixels.cutOut(const Rectangle(10, 10, 100, 50))!;
    expect(covered.bytes, Pixels.black(100, 50).bytes);
    expect(pixels.bytes, isNot(Pixels.black(400, 300).bytes));
  });

  testDesktop('another channel can get it', (tester) async {
    await open(tester);
    await shoot(tester);
    await tap(tester, 'To #netcode on nullHybrid');
    await tester.tap(find.text('#roadmap').last);
    await settle(tester);
    expect(find.text('To #roadmap on nullHybrid'), findsOneWidget);
    await tap(tester, 'Send');
    expect(app.api.posted.last.channelId, 'roadmap');
  });

  testDesktop('Escape closes it, and leaves nothing', (tester) async {
    await open(tester);
    await press(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(windows.opened, isEmpty);
    await press(tester);
    expect(windows.opened, hasLength(1), reason: 'the next one works');
    expect(sent(), isEmpty);
  });

  testDesktop('the key also closes what it opened', (tester) async {
    await open(tester);
    await press(tester);
    expect(find.byType(PartPicker), findsOneWidget);
    await press(tester);
    expect(windows.opened, isEmpty);
    expect(camera.taken, hasLength(1), reason: 'it took no other one');
    await press(tester);
    expect(find.byType(PartPicker), findsOneWidget);
  });

  testDesktop('it closes when a game keeps the mouse, and says so', (
    tester,
  ) async {
    await open(tester);
    await press(tester);
    windows.refuseInput(windows.opened.keys.single);
    await settle(tester);
    expect(find.byType(PartPicker), findsNothing);
    expect(find.textContaining('kept the mouse'), findsOneWidget);
    await tap(tester, 'Try again');
    expect(find.byType(PartPicker), findsOneWidget);
    expect(windows.opened, hasLength(1));
  });

  testDesktop('it needs no key', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Add something'));
    await settle(tester);
    expect(find.text('Add files'), findsOneWidget);
    await tap(tester, 'Take a screenshot');
    await settle(tester);
    expect(find.text('Add files'), findsNothing);
    expect(find.byType(PartPicker), findsOneWidget);
  });

  testDesktop('the menu has it only while the switch is on', (tester) async {
    await open(tester, tries: false);
    expect(find.byTooltip('Add something'), findsNothing);
    expect(find.byTooltip('Add files'), findsOneWidget);
  });

  testDesktop('in a private conversation no channel is chosen beforehand', (
    tester,
  ) async {
    final direct = FakeDirect();
    direct.chats = [
      FakeChat(others: [mako], direct: direct),
    ];
    await open(tester, direct: direct);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('direct')),
        matching: find.text('Mako'),
      ),
    );
    await settle(tester);
    expect(find.widgetWithText(TextField, 'Message Mako'), findsOneWidget);
    await tester.tap(find.byTooltip('Add something'));
    await settle(tester);
    expect(find.text('Add a time'), findsOneWidget);
    expect(find.text('Take a screenshot'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);

    await shoot(tester);
    expect(find.textContaining('No text channel is open'), findsOneWidget);
    await tester.tap(find.text('Send'), warnIfMissed: false);
    await settle(tester);
    expect(sent(), isEmpty);
  });

  testDesktop('a black picture goes where the person was', (tester) async {
    await open(tester);
    camera.shot = ScreensShot([screen(Pixels.black(400, 300))]);
    await shoot(tester);
    await tester.tap(find.text('roadmap').first);
    await settle(tester);
    await tap(tester, 'Use it anyway');
    expect(find.text('To #netcode on nullHybrid'), findsOneWidget);
  });

  for (final (name, size) in const [('phone', phone), ('computer', desktop)]) {
    testWidgets('marking up keeps the call in reach on a $name', (
      tester,
    ) async {
      app = OpenApp()
        ..api.serverList = [serverWith(maxFileBytes: 25000000)]
        ..settings.isTestVersion = true
        ..settings.triesLater = true;
      await app.open(tester, size: size);
      final channels = app.session.server!.channels;
      await app.session.joinCall(channels[1]);
      app.calls.state.value = const CallState(phase: CallPhase.inCall);
      await settle(tester);
      await tester.tap(find.text('netcode').first);
      await settle(tester);
      final some = drawing.Drawing(picture(400, 300));
      final bytes = (await tester.runAsync(some.render))!;
      some.dispose();
      app.session.timeline!.draftFiles.value = [
        OutgoingFile(
          name: 'a.png',
          size: bytes.length,
          open: () => Stream.value(bytes),
        ),
      ];
      await settle(tester);
      await tap(tester, 'Mark up');
      final page = find.byType(MarkUpPage);
      Finder inPage(Finder what) => find.descendant(of: page, matching: what);
      for (final part in [
        for (final word in ['Mute', 'Deafen', 'Leave call'])
          find.byWidgetPredicate(
            (one) =>
                one is CallButton &&
                (one.control.text == word || one.control.label == word),
          ),
        find.byType(EncryptionSign),
      ]) {
        expect(inPage(part).hitTestable(), findsOneWidget);
      }
      expect(tester.getSize(find.byType(MarkUp)).height, greaterThan(300));

      // Going to the call asks about what was drawn.
      tester
          .widget<MarkUp>(find.byType(MarkUp))
          .drawing
          .add(
            const drawing.Mark(drawing.MarkKind.box, [
              Offset(10, 10),
              Offset(110, 60),
            ], color: Color(0xFF000000)),
          );
      final places = tester.widget<CallPlaces>(inPage(find.byType(CallPlaces)));
      places.openCall();
      await settle(tester);
      await tap(tester, 'Keep drawing');
      expect(page, findsOneWidget);
      places.openCall();
      await settle(tester);
      await tap(tester, 'Throw it away');
      expect(page, findsNothing);
      expect(app.session.channel!.id, 'room');
    });
  }

  testDesktop('closing asks only if something was drawn', (tester) async {
    await open(tester);
    await shoot(tester);
    windows.askToClose(windows.opened.keys.single);
    await settle(tester);
    expect(windows.opened, isEmpty);

    await shoot(tester);
    tester
        .widget<MarkUp>(find.byType(MarkUp))
        .drawing
        .add(
          const drawing.Mark(drawing.MarkKind.box, [
            Offset(10, 10),
            Offset(110, 60),
          ], color: Color(0xFF000000)),
        );
    windows.askToClose(windows.opened.keys.single);
    await settle(tester);
    expect(find.text('Throw this picture away?'), findsOneWidget);
    await tap(tester, 'Keep drawing');
    expect(windows.opened, hasLength(1));
    await tap(tester, 'Cancel');
    await tap(tester, 'Throw it away');
    expect(windows.opened, isEmpty);
    expect(sent(), isEmpty);
  });

  testDesktop('a refused message keeps the picture', (tester) async {
    await open(tester);
    await shoot(tester);
    app.api.failure = const ApiException(ApiProblem.forbidden, 'Slow down.');
    await tap(tester, 'Send');
    expect(find.text('The picture was not sent. Slow down.'), findsOneWidget);
    expect(app.session.timeline!.pending, isEmpty);
    app.api.failure = null;
    await tap(tester, 'Send');
    expect(windows.opened, isEmpty);
    expect(app.api.posted.last.files.single.name, 'screenshot.png');
  });

  testDesktop('a picture that is too large is not sent', (tester) async {
    await open(tester, server: serverWith(maxFileBytes: 100));
    await shoot(tester);
    await tap(tester, 'Send');
    expect(find.textContaining('up to 100 bytes'), findsOneWidget);
    expect(sent(), isEmpty);
  });

  testDesktop('it says why it can not be sent', (tester) async {
    await open(
      tester,
      server: serverWith(
        ownerId: 'mako',
        held: {'view_channel', 'send_messages'},
        maxFileBytes: 25000000,
      ),
    );
    await shoot(tester);
    expect(
      find.textContaining('You may not send files in #netcode'),
      findsOneWidget,
    );
    expect(isEnabled(tester, 'Send'), isFalse);
    expect(isEnabled(tester, 'Save as a file'), isTrue);
  });

  test('each reason names what is missing', () {
    final server = serverWith(maxFileBytes: 1);
    expect(whyNotSend(null, null), contains('No server'));
    expect(
      whyNotSend(serverWith(), serverWith().channels.first),
      contains('takes no files'),
    );
    expect(whyNotSend(server, null), contains('Pick one'));
    expect(whyNotSend(server, server.channels[1]), contains('Pick one'));
    expect(whyNotSend(server, server.channels.first), isNull);
    final reading = serverWith(held: {'view_channel'}, maxFileBytes: 1);
    expect(
      whyNotSend(reading, reading.channels.first),
      contains('may not write in #netcode'),
    );
  });

  testDesktop('a black picture is no surprise', (tester) async {
    await open(tester);
    camera.shot = ScreensShot([screen(Pixels.black(400, 300))]);
    await shoot(tester);
    expect(find.textContaining('hides itself'), findsOneWidget);
    expect(find.text('Send'), findsNothing);
    await tap(tester, 'Try again');
    expect(camera.taken, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    await tap(tester, 'Use it anyway');
    expect(find.text('Send'), findsOneWidget);
  });

  testDesktop('it says why there is none', (tester) async {
    await open(tester);
    for (final (failure, text) in [
      (NoScreenshot.failed, 'gave Null9 no picture'),
      (NoScreenshot.noService, 'has no way'),
      (const OwnWindowsStay(), "can't be left out"),
    ]) {
      camera.failure = failure;
      await press(tester);
      expect(find.textContaining(text), findsOneWidget);
      await tap(tester, 'Close');
      expect(windows.opened, isEmpty);
    }
    camera.failure = NoScreenshot.canceled;
    await press(tester);
    expect(windows.opened, isEmpty);
  });

  testDesktop('a picture from the desktop goes straight to drawing', (
    tester,
  ) async {
    await open(tester);
    final png = (await tester.runAsync(
      () => drawing.Drawing(picture(60, 40)).render(),
    ))!;
    camera
      ..leavesWindowsOut = false
      ..shot = PickedShot(png);
    app.settings.setChoice('screenshots.withoutOwnWindows', true);
    await press(tester);
    expect(find.byType(PartPicker), findsNothing);
    expect(find.byType(MarkUp), findsOneWidget);
    expect(camera.taken, [false]);

    camera.shot = PickedShot(Uint8List.fromList([1, 2, 3]));
    await press(tester);
    expect(find.textContaining('gave Null9 no picture'), findsOneWidget);
  });

  testDesktop('own windows are left out if the person wants that', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, find.text('Settings').first);
    await tapOn(tester, find.text('Hotkeys'));
    await tapOn(tester, find.text("Leave Null9's own windows out"));
    await press(tester);
    expect(camera.taken, [true]);
  });

  testDesktop('signing out closes the windows', (tester) async {
    await open(tester);
    await shoot(tester);
    await press(tester);
    expect(windows.opened, hasLength(2));
    await app.app.signOut();
    await settle(tester);
    expect(windows.opened, isEmpty);
  });
}
