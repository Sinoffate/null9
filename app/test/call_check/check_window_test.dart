import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/check_room.dart';
import 'package:null9/call_check/check_window.dart';
import 'package:null9/call_check/sound_check.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/stream_details/call_details_button.dart';

import '../interfaces/command_line_test.dart' show run;
import '../permissions/open_app.dart';
import 'fake_check_room.dart';

const _find = 'Find out why it sounds bad';

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    TestWidgetsFlutterBinding.ensureInitialized();
    const connection = MethodChannel('dev.fluttercommunity.plus/connectivity');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connection, (_) async => ['ethernet']);
  });

  FakeCheckRoom room() => it.calls.check.room;
  CallState call() => it.calls.state.value;

  Future<void> join(WidgetTester tester) => tapOn(
    tester,
    find.descendant(
      of: find.byType(ChannelList),
      matching: find.text('Staff room'),
    ),
  );

  Future<void> openFromCall(WidgetTester tester) async {
    await it.open(tester);
    await join(tester);
    await tapOn(tester, find.byType(CallDetailsButton).first);
    await tapOn(tester, button(_find));
    expect(find.byType(CheckWindow), findsOneWidget);
  }

  Future<void> settle(WidgetTester tester, [Duration? more]) async {
    await tester.pump(more);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// Presses "Start" and says the sentence, up to the question.
  Future<void> sayIt(WidgetTester tester, {String start = 'Start'}) async {
    await tester.tap(button(start));
    await settle(tester);
    expect(find.text('Say a sentence'), findsOneWidget);
    await settle(tester, SoundCheck.sentence);
    await settle(tester, const Duration(seconds: 2));
    expect(find.text('Listen'), findsOneWidget);
    it.calls.check.player.playing.last.finish();
    await settle(tester);
    expect(find.text('Did you hear yourself?'), findsOneWidget);
  }

  Future<void> answer(WidgetTester tester, String words) async {
    await tester.tap(button(words));
    await settle(tester);
  }

  testDesktop('Opens behind the ping, and leads to a result', (tester) async {
    await openFromCall(tester);
    expect(find.textContaining("don't hear you during"), findsOneWidget);
    // Nothing happens before the person starts it.
    expect(call().isMuted, isFalse);
    await sayIt(tester);
    expect(find.text('Measured'), findsOneWidget);
    expect(find.text('Muted during the check'), findsWidgets);
    expect(call().isMuted, isTrue);
    await answer(tester, 'Yes');
    expect(find.text('All is well on your side'), findsOneWidget);
    expect(find.text('Fine'), findsNWidgets(3));
    expect(call().isMuted, isFalse);
    await tapOn(tester, button('Close'));
    expect(find.byType(CheckWindow), findsNothing);
  });

  testDesktop('Says what is wrong, and what is next', (tester) async {
    await openFromCall(tester);
    room()
      ..levels = List.filled(20, 0.02)
      ..way = const CallDetails(
        ping: Duration(milliseconds: 20),
        sent: VoiceWay(kbps: 90, lost: 0.05),
        received: VoiceWay(kbps: 90, lost: 0),
      );
    await sayIt(tester);
    await answer(tester, 'Yes');
    expect(find.text('You are very quiet'), findsOneWidget);
    expect(find.text('Very quiet'), findsOneWidget);
    expect(find.text('5 of 100 lost'), findsOneWidget);
    expect(
      find.textContaining('Then: your connection loses 5 of 100 packets.'),
      findsOneWidget,
    );
  });

  testDesktop('The buttons of the call stay in reach', (tester) async {
    await openFromCall(tester);
    await tester.tap(button('Start'));
    await settle(tester);
    // The rest of the app does not.
    await tester.tap(
      find.descendant(
        of: find.byType(ChannelList),
        matching: find.text('netcode'),
      ),
      warnIfMissed: false,
    );
    await settle(tester);
    expect(it.session.channel?.id, isNot('netcode'));
    expect(find.byType(CheckWindow), findsOneWidget);
    expect(find.text('Say a sentence'), findsOneWidget);

    await tester.tap(button('Unmute'));
    await settle(tester);
    expect(call().isMuted, isFalse);
    expect(call().isChecking, isFalse);
    expect(room().isClosed, isTrue);
    expect(button('Start'), findsOneWidget);

    // The press took the keyboard along.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(CheckWindow), findsNothing);
    await settle(tester, SoundCheck.sentence);
  });

  testDesktop('Stop, the cross and Escape end it at once', (tester) async {
    await openFromCall(tester);
    for (final end in [
      () => tester.tap(button('Stop')),
      () => tester.tap(find.byTooltip('Close')),
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
    ]) {
      if (find.byType(CheckWindow).evaluate().isEmpty) {
        await tapOn(tester, find.byType(CallDetailsButton).first);
        await tapOn(tester, button(_find));
      }
      it.calls.check.room = FakeCheckRoom();
      await tester.tap(button('Start'));
      await settle(tester);
      expect(room().isOpen, isTrue);
      expect(call().isMuted, isTrue);
      await end();
      await tester.pump();
      expect(room().isClosed, isTrue);
      await settle(tester, const Duration(seconds: 7));
      expect(call().isMuted, isFalse);
    }
    expect(find.byType(CheckWindow), findsNothing);
  });

  testDesktop('Someone who was muted can unmute from the result', (
    tester,
  ) async {
    await openFromCall(tester);
    await tester.tap(button('Mute'));
    await settle(tester);
    await sayIt(tester);
    await answer(tester, 'Yes');
    expect(find.text('You are muted in the call'), findsOneWidget);
    expect(call().isMuted, isTrue);
    await tester.tap(
      find.descendant(of: find.byType(CheckWindow), matching: button('Unmute')),
    );
    await settle(tester);
    expect(call().isMuted, isFalse);
  });

  testDesktop('Someone deafened undeafens first', (tester) async {
    await openFromCall(tester);
    await tester.tap(button('Deafen'));
    await settle(tester);
    expect(button('Start'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byType(CheckWindow),
        matching: button('Undeafen'),
      ),
    );
    await settle(tester);
    expect(call().isDeafened, isFalse);
    expect(button('Start'), findsOneWidget);
  });

  testDesktop('A test that was not private shows nothing else', (tester) async {
    await openFromCall(tester);
    await tester.tap(button('Start'));
    await settle(tester);
    room().failure.complete(CheckFailure.notPrivate);
    await settle(tester);
    expect(
      find.text('The check stopped, because it was not private'),
      findsOneWidget,
    );
    expect(find.text('What you hear'), findsNothing);
    expect(call().isMuted, isTrue);
    await settle(tester, SoundCheck.sentence);
  });

  testDesktop('Another microphone is one press away', (tester) async {
    await openFromCall(tester);
    it.calls.microphoneList = const [
      AudioDevice(id: 'usb', name: 'USB microphone'),
    ];
    room().levels = List.filled(20, 0.02);
    await sayIt(tester);
    await answer(tester, 'Yes');
    await tester.tap(button('Choose another microphone'));
    await settle(tester);
    await tester.tap(find.text('USB microphone').last);
    await settle(tester);
    expect(it.voice.settings.microphoneId, 'usb');
    expect(
      find.textContaining('Null9 uses USB microphone now'),
      findsOneWidget,
    );
  });

  testDesktop('Copies the result without names', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await openFromCall(tester);
    await sayIt(tester);
    await answer(tester, 'Yes');
    await tester.runAsync(() async {
      await tester.tap(button('Copy the result'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await settle(tester);
    expect(find.text('Copied'), findsOneWidget);
    expect(copied, contains('All is well on your side.'));
    expect(copied, contains('Linux, Null9 0.'));
    for (final secret in ['Ann', 'nullHybrid', 'example.org', 'Staff room']) {
      expect(copied, isNot(contains(secret)));
    }
  });

  testDesktop('An old server only leaves out the way back', (tester) async {
    it.api.checkPlace = null;
    await openFromCall(tester);
    await sayIt(tester);
    expect(
      find.text("You can't hear yourself back from this server"),
      findsOneWidget,
    );
    expect(find.text('This is what the others get from you.'), findsNothing);
    await answer(tester, 'Yes');
    expect(find.text('Partly checked'), findsOneWidget);
  });

  testDesktop('Without a call it is in the settings', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.text('Settings'));
    await tapOn(tester, find.text('Voice and sound').first);
    expect(find.textContaining('the way to nullHybrid too'), findsOneWidget);
    await tapOn(tester, button(_find));
    expect(find.textContaining('the way to nullHybrid'), findsWidgets);
    expect(find.textContaining("don't hear you"), findsNothing);
    await sayIt(tester);
    await answer(tester, 'Yes, but badly');
    expect(find.text('Your speakers may be the reason'), findsOneWidget);
  });

  testDesktop('The command line has a command for it', (tester) async {
    it.settings.interface = commandLineInterface.id;
    await it.open(tester);
    await run(tester, '/check');
    expect(find.byType(CheckWindow), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('On a phone it is a page above the call, at size $scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: const Size(360, 640));
      await tapOn(tester, find.text('Staff room').first);
      if (find.byType(CallDetailsButton).evaluate().isEmpty) {
        await tapOn(tester, find.text('In Staff room').first);
      }
      await tapOn(tester, find.byType(CallDetailsButton).first);
      await tapOn(tester, button(_find));
      expect(find.text('Why it sounds bad'), findsOneWidget);
      if (scale > 1) {
        await tester.drag(
          find.descendant(
            of: find.byType(CheckWindow),
            matching: find.byType(ListView),
          ),
          const Offset(0, -3000),
        );
        await tester.pumpAndSettle();
      }
      await tapOn(tester, button('Start'));
      await settle(tester);
      expect(find.text('Say a sentence').hitTestable(), findsOneWidget);
      expect(find.text('Muted during the check'), findsWidgets);
      await tapOn(tester, find.byTooltip('Back').last);
      expect(find.byType(CheckWindow), findsNothing);
      expect(call().isMuted, isFalse);
      await settle(tester, SoundCheck.sentence);
    });
  }
}
