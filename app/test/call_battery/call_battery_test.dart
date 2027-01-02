import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call_battery/battery_line.dart';
import 'package:null9/call_battery/battery_system.dart';
import 'package:null9/stream_details/call_details_button.dart';

import '../permissions/open_app.dart';
import 'fake_battery.dart';

/// What a call takes from the battery, with the app's real screens.
void main() {
  late OpenApp app;
  late FakeBattery battery;
  late Channel voice;

  const meaning = 'The whole phone, with other apps and the screen';
  final line = find.textContaining('Battery');

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
    bool triesLater = true,
  }) async {
    app = OpenApp();
    app.settings
      ..isTestVersion = true
      ..triesLater = triesLater;
    app.batterySystem = battery = FakeBattery();
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await app.open(tester, size: size);
    voice = app.session.server!.channels.firstWhere(
      (channel) => channel.kind == ChannelKind.voice,
    );
    await tapOn(tester, find.text(voice.name).first);
  }

  Future<void> join(WidgetTester tester) async {
    await app.session.joinCall(voice);
    await tester.pumpAndSettle();
  }

  Future<void> leave(WidgetTester tester) async {
    await app.session.leaveCall();
    await tester.pumpAndSettle();
  }

  Future<void> openDetails(WidgetTester tester) async {
    final button = find.byType(CallDetailsButton).first;
    await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
    await tapOn(tester, button);
  }

  for (final (size, scale) in const [
    (Size(390, 844), 1.0),
    (Size(360, 640), 2.0),
    (Size(844, 390), 1.0),
  ]) {
    testWidgets('in the details meanwhile, and on the page after it, at $size, '
        '$scale', (tester) async {
      await open(tester, size: size, textScale: scale);
      await join(tester);
      battery.pass(const Duration(hours: 1), to: 77);
      expect(line, findsNothing);
      await openDetails(tester);
      expect(find.text('Battery so far: 81 to 77 % in 1 hour'), findsOneWidget);
      expect(find.text(meaning), findsOneWidget);
      // It goes on while the details are open.
      battery.pass(const Duration(minutes: 30), to: 75);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('81 to 75 %'), findsOneWidget);
      await openDetails(tester);
      expect(line, findsNothing);

      battery.pass(const Duration(minutes: 30), to: 74);
      await leave(tester);
      expect(find.text('Battery: 81 to 74 % in 2 hours'), findsOneWidget);
      expect(find.text(meaning), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(battery.asked.last, 'stop');
      // The button to join comes first.
      expect(
        tester.getTopLeft(line).dy,
        greaterThan(tester.getBottomLeft(find.text('Join call')).dy),
      );
    });
  }

  testWidgets('a screen reader reads the numbers with what they hold', (
    tester,
  ) async {
    await open(tester);
    await join(tester);
    battery.pass(const Duration(hours: 2), to: 74);
    await leave(tester);
    expect(
      find.bySemanticsLabel('Battery: 81 to 74 % in 2 hours\n$meaning'),
      findsOneWidget,
    );
  });

  testWidgets('it stays until the next call, and only in its channel', (
    tester,
  ) async {
    await open(tester);
    await join(tester);
    battery.pass(const Duration(hours: 2), to: 74);
    await leave(tester);
    final model = app.app.battery!;
    expect(model.lastIn(voice.id), isNotNull);
    expect(model.lastIn('another'), isNull);

    battery.pass(const Duration(hours: 1), to: 70);
    await join(tester);
    expect(model.soFar, isNull);
    battery.pass(const Duration(minutes: 2));
    await leave(tester);
    expect(line, findsNothing);
  });

  testWidgets('coming back at once is still the same call', (tester) async {
    await open(tester);
    await join(tester);
    battery.pass(const Duration(hours: 1), to: 77);
    await leave(tester);
    battery.pass(const Duration(seconds: 20));
    await join(tester);
    battery.pass(const Duration(hours: 1), to: 74);
    await leave(tester);
    expect(find.text('Battery: 81 to 74 % in 2 hours'), findsOneWidget);
  });

  testWidgets('the time on a charger does not count', (tester) async {
    await open(tester);
    await join(tester);
    battery
      ..pass(const Duration(minutes: 80), to: 75)
      ..plug(true)
      ..pass(const Duration(hours: 1), to: 99);
    await leave(tester);
    expect(
      find.text('Battery: 81 to 75 % in 1 hour 20 minutes'),
      findsOneWidget,
    );
    expect(
      find.text('$meaning. Without the time when it was charging.'),
      findsOneWidget,
    );
  });

  testWidgets('a device without a battery has no line', (tester) async {
    await open(tester);
    battery.percent = null;
    await join(tester);
    battery.pass(const Duration(hours: 2));
    await leave(tester);
    expect(line, findsNothing);
  });

  testWidgets('without what comes after 0.5.0, nobody asks the phone', (
    tester,
  ) async {
    await open(tester, triesLater: false);
    await join(tester);
    battery.pass(const Duration(hours: 2), to: 74);
    await leave(tester);
    expect(battery.asked, isEmpty);
    expect(find.byType(BatteryLine), findsOneWidget);
    expect(line, findsNothing);
  });

  testWidgets('Android answers in numbers', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('null9/battery');
    final messenger = tester.binding.defaultBinaryMessenger;
    Object? answer = {'percent': 81, 'isPluggedIn': false, 'at': 5000};
    messenger.setMockMethodCallHandler(channel, (call) async => answer);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final system = BatterySystem.forThisSystem()!;
    debugDefaultTargetPlatformOverride = null;
    final reading = (await system.read())!;
    expect(reading.percent, 81);
    expect(reading.isPluggedIn, isFalse);
    expect(reading.at, const Duration(seconds: 5));
    answer = null;
    expect(await system.read(), isNull);

    final heard = <int>[];
    system.onPlug = (reading) => heard.add(reading.percent);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('plug', {
          'percent': 60,
          'isPluggedIn': true,
          'at': 9000,
        }),
      ),
      (_) {},
    );
    expect(heard, [60]);
  });
}
