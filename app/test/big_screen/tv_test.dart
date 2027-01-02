import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/big_screen/big_start.dart';
import 'package:null9/big_screen/pads.dart';
import 'package:null9/big_screen/big_screen.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_access.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/permissions/navigation.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/ui/tv.dart';

import '../fake_call_service.dart';
import '../fake_null9_api.dart';
import '../fake_settings_store.dart';
import 'couch.dart';
import 'couch_test.dart' show screenOfMako, stream;

/// What a TV of 1080p tells its apps.
const _size = Size(960, 540);

void _testTv(String about, Future<void> Function(WidgetTester, _Tv) body) =>
    testWidgets(
      about,
      (tester) => body(tester, _Tv(tester)),
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

/// Null9 on a TV, with someone who has nothing but its remote.
class _Tv extends Couch {
  _Tv(this.tester) : super(hasPad: false) {
    it
      ..pads = null
      ..settings.isTv = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_device, (
      call,
    ) async {
      if (call.method == 'keepScreenOn') screenOn.add(call.arguments as bool);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _device,
        null,
      ),
    );
  }

  static const _device = MethodChannel('null9/device');
  final WidgetTester tester;

  /// What the app told the TV about its screen.
  final screenOn = <bool>[];

  Future<void> start() => open(tester, size: _size);
  Future<void> key(PadButton button) => press(tester, button);

  /// What Android does where a key for "Back" never arrives. Answers whether Null9 stays.
  Future<bool> androidBack() async {
    final stays = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    return stays;
  }

  void onlyListens() {
    final old = it.calls.state.value;
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      code: '1',
      notPrivate: null,
      isMuted: true,
      microphoneProblem: MicrophoneProblem.listens,
      people: old.people,
    );
  }
}

/// How often the app marks something in the way of the normal view.
Finder get _frame => find.descendant(
  of: find.byType(RemoteKeys),
  matching: find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.foregroundPainter != null,
  ),
);

PaintPattern get _paintsFrame => paints
  ..something(
    (method, arguments) =>
        method == #drawRRect && (arguments[1] as Paint).strokeWidth == 3,
  );

void main() {
  test('a TV starts in the big screen mode, unless the person says no', () {
    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..isTv = true;
    startBigScreen(settings, isGamingMode: false);
    expect(settings.interface, isNull);
    settings.triesLater = true;
    expect(startBigScreen(settings, isGamingMode: false), isFalse);
    expect(settings.interface, BigScreen.id);
    settings.startsInBigScreen = false;
    startBigScreen(settings, isGamingMode: false);
    expect(settings.interface, isNull);
  });

  group('in the app', () {
    _testTv('the big screen is there, with one mark around the selection', (
      tester,
      tv,
    ) async {
      await tv.start();
      expect(tv.it.settings.isTv, isTrue);
      expect(find.text('Workshop'), findsWidgets);
      expect(find.text('More'), findsOneWidget);
      await tv.key(PadButton.down);
      expect(_frame.evaluate(), isNotEmpty);
      expect(_frame.first, isNot(_paintsFrame));
      expect(
        FocusManager.instance.highlightMode,
        FocusHighlightMode.traditional,
      );
    });

    _testTv('a phone has no big screen', (tester, tv) async {
      tv.it.settings.isTv = false;
      await tv.start();
      expect(find.text('More'), findsNothing);
    });

    _testTv('a TV without the switch has the normal view', (tester, tv) async {
      tv.it.settings.triesLater = false;
      await tv.start();
      expect(find.text('More'), findsNothing);
      await tv.key(PadButton.down);
      expect(_frame.first, _paintsFrame);
    });

    _testTv('"Back" goes back a page, and from the first one to the TV', (
      tester,
      tv,
    ) async {
      await tv.start();
      await tv.go(tester, PadButton.right, 'More');
      await tv.key(PadButton.select);
      expect(find.text('Sign out'), findsOneWidget);
      expect(await tv.androidBack(), isTrue);
      expect(find.text('Sign out'), findsNothing);
      // The key itself is left to Android there.
      expect(
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.goBack,
          platform: 'android',
          physicalKey: PhysicalKeyboardKey.escape,
        ),
        isFalse,
      );
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.goBack,
        platform: 'android',
        physicalKey: PhysicalKeyboardKey.escape,
      );
      await tester.pumpAndSettle();
      expect(find.text('Sign out'), findsNothing);
      await tv.join(tester, 'Workshop');
      expect(await tv.androidBack(), isTrue);
      expect(tv.it.session.callChannel?.name, 'Workshop');
      expect(await tv.androidBack(), isFalse);
      expect(tv.it.session.callChannel?.name, 'Workshop');
    });

    _testTv('"Back" closes a question', (tester, tv) async {
      await tv.start();
      await tv.go(tester, PadButton.right, 'More');
      await tv.key(PadButton.select);
      await tv.go(tester, PadButton.down, 'Sign out');
      await tv.key(PadButton.select);
      await Couch.settle(tester);
      expect(find.text('Sign out here?'), findsOneWidget);
      expect(Couch.selected, 'Cancel');
      expect(await tv.androidBack(), isTrue);
      expect(find.text('Sign out here?'), findsNothing);
      expect(tv.it.app.session, isNotNull);
    });

    _testTv('"More" signs out, and says which Null9 this is', (
      tester,
      tv,
    ) async {
      await tv.start();
      await tv.go(tester, PadButton.right, 'More');
      await tv.key(PadButton.select);
      expect(find.textContaining('Null9 0.'), findsOneWidget);
      expect(find.text('Close Null9'), findsNothing);
      await tv.go(tester, PadButton.down, 'Sign out');
      await tv.key(PadButton.select);
      await Couch.settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      await tester.pumpAndSettle();
      expect(tv.it.app.session, isNull);
      expect(find.text('Address of your server'), findsOneWidget);
      expect(Couch.selected, startsWith('Address'));
    });

    _testTv('"More" leads to the normal view', (tester, tv) async {
      await tv.start();
      await tv.go(tester, PadButton.right, 'More');
      await tv.key(PadButton.select);
      await tv.key(PadButton.select);
      expect(tv.it.settings.interface, isNull);
      expect(_frame.first, _paintsFrame);
    });

    _testTv('"Back" leads from a page of the normal view to the big screen', (
      tester,
      tv,
    ) async {
      await tv.start();
      tester
          .widget<ServerNavigation>(find.byType(ServerNavigation))
          .openShortCommands!();
      await Couch.settle(tester);
      expect(find.textContaining('"Back" leads here again'), findsOneWidget);
      await tester.tap(find.text('Open it there'));
      await tester.pumpAndSettle();
      expect(find.text('Workshop'), findsNothing);
      expect(await tv.androidBack(), isTrue);
      expect(find.text('Workshop'), findsWidgets);
      expect(find.text('More'), findsOneWidget);
    });

    _testTv('a call only listens, and offers no "Mute"', (tester, tv) async {
      await tv.start();
      await tv.go(tester, PadButton.down, 'Workshop');
      expect(find.text('On a TV you only listen.'), findsOneWidget);
      await tv.join(tester, 'Workshop');
      tv
        ..setPeople([Couch.person('ann', 'Ann'), Couch.person('tess', 'Tess')])
        ..onlyListens();
      await tester.pumpAndSettle();
      expect(find.text('You only listen'), findsWidgets);
      expect(find.text('Mute'), findsNothing);
      expect(find.text('Unmute'), findsNothing);
      expect(find.text('Deafen'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonX);
      await tester.pumpAndSettle();
      expect(tv.it.calls.state.value.isMuted, isTrue);
    });

    _testTv('the screen stays on for a picture, and not for a call alone', (
      tester,
      tv,
    ) async {
      await tv.start();
      await stream(tester, tv);
      await tv.join(tester, 'Workshop');
      expect(tv.screenOn, isEmpty);
      tv.it.calls.watching.state.value = WatchState(watched: [screenOfMako()]);
      await tester.pumpAndSettle();
      expect(tv.screenOn, [true]);
      // Also for whoever goes on watching in the normal view.
      tv.it.settings.interface = null;
      await tester.pumpAndSettle();
      expect(tv.screenOn, [true]);
      tv.it.calls.watching.state.value = const WatchState();
      await tester.pumpAndSettle();
      expect(tv.screenOn, [true, false]);
    });

    _testTv('"Write" opens the keyboard and sends to the chat', (
      tester,
      tv,
    ) async {
      await tv.start();
      await stream(tester, tv);
      await tv.go(tester, PadButton.up, 'Racing');
      await tv.key(PadButton.select);
      tv.it.calls.watching.state.value = WatchState(watched: [screenOfMako()]);
      await tester.pumpAndSettle();
      await tv.key(PadButton.down);
      await tv.go(tester, PadButton.right, 'Say');
      await tv.key(PadButton.select);
      await tv.go(tester, PadButton.down, 'Write');
      await tv.key(PadButton.select);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.getRect(find.byType(TextField)).bottom, lessThan(270));
      tester.testTextInput.enterText('Mind the bridge');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tv.it.api.posted.last.body, 'Mind the bridge');
      expect(find.text('Write'), findsNothing);
      expect(find.text('You wrote "Mind the bridge"'), findsOneWidget);
    });
  });

  group('signing in', () {
    Future<void> type(WidgetTester tester, _Tv tv, String text) async {
      await tv.key(PadButton.select);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText(text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    Future<void> fill(WidgetTester tester, _Tv tv) async {
      for (final (label, text) in [
        ('Address', 'voice.example.org'),
        ('Username', 'Ann'),
        ('Password', 'correct horse'),
      ]) {
        expect(Couch.selected, startsWith(label));
        await type(tester, tv, text);
      }
    }

    _testTv('takes one field after the other, and then "Sign in"', (
      tester,
      tv,
    ) async {
      tv.it.isSignedIn = false;
      await tv.start();
      // No keyboard before someone asks for it.
      expect(tester.testTextInput.isVisible, isFalse);
      await fill(tester, tv);
      expect(find.textContaining('correct horse'), findsNothing);
      expect(Couch.selected, 'Sign in');
      await tv.key(PadButton.select);
      expect(tv.it.app.session, isNotNull);
    });

    _testTv('up and down follow the order of the page', (tester, tv) async {
      tv.it.isSignedIn = false;
      await tv.start();
      final seen = [Couch.selected];
      for (var n = 0; n < 5; n++) {
        await tv.key(PadButton.down);
        seen.add(Couch.selected);
      }
      expect(seen, [
        'Address of your server, Empty',
        'Username, Empty',
        'Password, Empty',
        'Sign in',
        'Normal view',
        'Normal view',
      ]);
      await tv.key(PadButton.left);
      expect(Couch.selected, 'Password, Empty');
      await tv.key(PadButton.right);
      expect(Couch.selected, 'Sign in');
    });

    _testTv('the field that is typed in goes above the keyboard', (
      tester,
      tv,
    ) async {
      tv.it.isSignedIn = false;
      await tv.start();
      await tv.key(PadButton.down);
      await tv.key(PadButton.down);
      await tv.key(PadButton.select);
      tester.view.viewInsets = const FakeViewPadding(bottom: 270);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(TextField)).bottom, lessThan(270));
      expect(find.text('Password'), findsOneWidget);
      // "Back" only closes the keyboard, and Android tells Null9 nothing else.
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(Couch.selected, 'Password, Empty');
      expect(find.text('Username'), findsOneWidget);
    });

    _testTv('a second step is a page like it', (tester, tv) async {
      tv.it
        ..isSignedIn = false
        ..api.twoFactorOn = true;
      await tv.start();
      await fill(tester, tv);
      await tv.key(PadButton.select);
      expect(find.text('Enter your code'), findsOneWidget);
      expect(Couch.selected, 'Code, Empty');
      await type(tester, tv, '999999');
      await tv.key(PadButton.select);
      expect(find.textContaining('That code is not right'), findsOneWidget);
      expect(await tv.androidBack(), isTrue);
      expect(Couch.selected, 'Password, Filled in');
      // Also from the field itself.
      await tv.key(PadButton.down);
      await tv.key(PadButton.select);
      expect(Couch.selected, 'Code, Empty');
      expect(await tv.androidBack(), isTrue);
      expect(Couch.selected, 'Password, Filled in');
      await tv.key(PadButton.down);
      await tv.key(PadButton.select);
      await type(tester, tv, FakeNull9Api.rightCode);
      await tv.key(PadButton.select);
      expect(tv.it.app.session, isNotNull);
    });

    _testTv('the keyboard learns and corrects nothing', (tester, tv) async {
      tv.it
        ..isSignedIn = false
        ..api.twoFactorOn = true;
      await tv.start();
      Future<void> look({required bool isCovered}) async {
        await tv.key(PadButton.select);
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.autocorrect, isFalse);
        expect(field.enableSuggestions, isFalse);
        expect(field.enableIMEPersonalizedLearning, isFalse);
        expect(field.obscureText, isCovered);
        tester.testTextInput.enterText('voice.example.org');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      await look(isCovered: false);
      await look(isCovered: false);
      await look(isCovered: true);
      await tv.key(PadButton.select);
      await look(isCovered: false);
    });

    _testTv('says what went wrong', (tester, tv) async {
      tv.it
        ..isSignedIn = false
        ..api.signInFailure = const ApiException(
          ApiProblem.signedOut,
          'Wrong name or password.',
        );
      await tv.start();
      await fill(tester, tv);
      await tv.key(PadButton.select);
      expect(find.text('Wrong name or password.'), findsOneWidget);
      expect(Couch.selected, 'Sign in');
      expect(await tv.androidBack(), isFalse);
    });

    _testTv('the normal view is one press away', (tester, tv) async {
      tv.it.isSignedIn = false;
      await tv.start();
      for (var n = 0; n < 4; n++) {
        await tv.key(PadButton.down);
      }
      await tv.key(PadButton.select);
      expect(find.text('Join a server'), findsOneWidget);
    });
  });

  group('the microphone of a TV', () {
    test('a voice message and the test of a microphone keep to it', () async {
      final usual = _Asked();
      final access = TvMicrophoneAccess(onlyListens: () => true, usual: usual);
      var opened = 0;
      final recorder = MicrophoneRecorder(
        FakeCallService(),
        access: access,
        open: (_, {required builtInNoiseRemoval, deviceId}) async {
          opened++;
          throw StateError('opened');
        },
      );
      final says = throwsA(
        isA<CallException>().having(
          (error) => error.message,
          'message',
          MicrophoneProblem.listens.message,
        ),
      );
      await expectLater(recorder.start(onSound: (_) {}, onEnded: () {}), says);
      await expectLater(LoopbackMicrophoneTest(access: access).start(), says);
      expect(opened, 0);
      expect(usual.questions, 0);
    });

    test('nobody is asked while the big screen is chosen', () async {
      final usual = _Asked();
      var isBig = true;
      final access = TvMicrophoneAccess(onlyListens: () => isBig, usual: usual);
      expect(await access.ask(), MicrophoneProblem.listens);
      expect(await access.look(), MicrophoneProblem.listens);
      expect(usual.questions, 0);
      isBig = false;
      expect(await access.ask(), isNull);
      expect(usual.questions, 1);
    });
  });
}

class _Asked implements MicrophoneAccess {
  int questions = 0;

  @override
  Future<MicrophoneProblem?> ask() async {
    questions++;
    return null;
  }

  @override
  Future<MicrophoneProblem?> look() => ask();

  @override
  Future<bool> openSettings() async => true;
}
