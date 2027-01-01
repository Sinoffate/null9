import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/phone_call/making_way.dart';
import 'package:null9/screens/settings_view.dart';

import '../permissions/open_app.dart';
import 'fake_phone.dart';

/// A phone call, with the app's real screens.
void main() {
  late OpenApp app;
  late FakePhone phone;

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    app = OpenApp();
    app.settings
      ..isTestVersion = true
      ..triesLater = true;
    phone = FakePhone();
    final way = app.makingWay = MakingWay(
      calls: app.calls,
      system: phone,
      settings: app.settings,
      signOpen: () async {},
    );
    addTearDown(way.dispose);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await app.open(tester, size: size);
    final voice = app.session.server!.channels.firstWhere(
      (channel) => channel.kind == ChannelKind.voice,
    );
    await app.session.joinCall(voice);
    await tester.pumpAndSettle();
  }

  const closed = 'You are muted since your phone rang';
  final inUse = find.textContaining('Your phone is in use.');

  for (final (size, scale) in const [
    (Size(390, 844), 1.0),
    (Size(360, 640), 2.0),
    (Size(844, 390), 1.0),
  ]) {
    testWidgets('mute and deafen rest meanwhile, and leave works, at $size, '
        '$scale', (tester) async {
      await open(tester, size: size, textScale: scale);
      phone.ring();
      await tester.pumpAndSettle();
      expect(inUse, findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Muted while your phone is in use')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('Deafened while your phone is in use')),
        findsOneWidget,
      );
      phone.hangUp();
      await tester.pumpAndSettle();
      expect(inUse, findsNothing);
      expect(find.text(closed), findsOneWidget);
      expect(app.calls.state.value.isMuted, isTrue);
      await tester.ensureVisible(find.text(closed));
      expect(tester.takeException(), isNull);
      await app.session.leaveCall();
      await tester.pumpAndSettle();
      expect(find.text(closed), findsNothing);
    });
  }

  testWidgets('"Unmute" beside the sentence opens the microphone', (
    tester,
  ) async {
    await open(tester);
    phone
      ..ring()
      ..hangUp();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Unmute').first);
    await tester.pumpAndSettle();
    expect(app.calls.state.value.isMuted, isFalse);
  });

  testWidgets('one thing at a time: microphone, screen, camera', (
    tester,
  ) async {
    await open(tester);
    app.calls.cameras.ended = CameraEnd.phoneRang;
    app.calls.showPhone(
      const PhoneBreak(microphone: PhoneMicrophone.closed, isShareHeld: true),
    );
    await tester.pumpAndSettle();
    expect(find.text(closed), findsOneWidget);
    expect(find.text('Your screen is covered'), findsNothing);
    app.calls.showPhone(const PhoneBreak(isShareHeld: true));
    await tester.pumpAndSettle();
    expect(find.text('Your screen is covered'), findsOneWidget);
    expect(find.textContaining('Your camera is off'), findsNothing);
    await tester.tap(find.text('Go on'));
    await tester.pumpAndSettle();
    expect(app.calls.phoneLog, ['go on']);
    expect(find.text('Your screen is covered'), findsNothing);
  });

  testWidgets('the settings are two switches, and the second starts off', (
    tester,
  ) async {
    await open(tester);
    final way = app.makingWay!;
    expect(way.isOn, isTrue);
    expect(way.unmutes, isFalse);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text(soundPage.title).first);
    await tester.scrollUntilVisible(
      find.text('Unmute me afterwards'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.textContaining('not you or a moderator'), findsOneWidget);
    await tapOn(tester, find.text('Make way for a phone call'));
    expect(way.isOn, isFalse);
    expect(find.text('Unmute me afterwards'), findsNothing);
  });
}
