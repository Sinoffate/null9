import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/finding/find_box.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/screens/window_page.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/ui/tray.dart';

import '../fake_settings_store.dart';
import '../help/no_help.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('null9/window');

  /// What the runner was told.
  final told = <Object?>[];
  var support = {'canClose': true, 'canMinimize': true};

  setUp(() {
    told.clear();
    support = {'canClose': true, 'canMinimize': true};
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'traySupport') return support;
      told.add(call.arguments);
      return null;
    });
  });
  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  Future<Settings> open(WidgetTester tester) async {
    final settings = Settings(FakeSettingsStore());
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(body: WindowPage(settings: settings)),
      ),
    );
    await tester.pumpAndSettle();
    return settings;
  }

  List<bool> usable(WidgetTester tester) => [
    for (final one in tester.widgetList<Switch>(find.byType(Switch)))
      one.onChanged != null,
  ];

  final onLinux = TargetPlatformVariant.only(TargetPlatform.linux);

  testWidgets('the window hears of the choices, and only of changes to them', (
    _,
  ) async {
    final settings = Settings(FakeSettingsStore());
    Tray.here!.follow(settings);
    settings.sharesTyping = false;
    Tray.setCloses(settings, true);
    Tray.setMinimizes(settings, true);
    Tray.setCloses(settings, false);
    await null;
    expect(told, [
      {'minimizes': false, 'closes': false},
      {'minimizes': false, 'closes': true},
      {'minimizes': true, 'closes': true},
      {'minimizes': true, 'closes': false},
    ]);
  }, variant: onLinux);

  testWidgets('its menu says that a camera is on, and stops it', (_) async {
    var stopped = 0;
    final tray = Tray.here!;
    Future<void> choose() async {
      await binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('stopCamera')),
        (_) {},
      );
    }

    tray.showCamera(isOn: true, onStop: () => stopped++);
    tray.showCamera(isOn: true, onStop: () => stopped++);
    await choose();
    expect(told, [true]);
    expect(stopped, 1);
    // A menu that was still open may ask too late.
    tray.showCamera(isOn: false);
    await choose();
    expect(told, [true, false]);
    expect(stopped, 1);
  }, variant: onLinux);

  testWidgets('each switch changes its own choice', (tester) async {
    final settings = await open(tester);
    await tester.tap(find.text('Minimize to tray'));
    await tester.pumpAndSettle();
    expect((Tray.minimizes(settings), Tray.closes(settings)), (true, false));
    await tester.tap(find.text('Close to tray'));
    await tester.tap(find.text('Minimize to tray'));
    await tester.pumpAndSettle();
    expect((Tray.minimizes(settings), Tray.closes(settings)), (false, true));
  }, variant: onLinux);

  testWidgets('without a tray, neither works and the page says why', (
    tester,
  ) async {
    support = {'canClose': false, 'canMinimize': false};
    await open(tester);
    expect(usable(tester), [false, false, true]);
    expect(find.textContaining('shows no tray icons'), findsNWidgets(2));
  }, variant: onLinux);

  testWidgets('under Wayland, closing to the tray still works', (tester) async {
    support = {'canClose': true, 'canMinimize': false};
    await open(tester);
    expect(usable(tester), [false, true, true]);
    expect(find.textContaining('X11 session'), findsOneWidget);
  }, variant: onLinux);

  testWidgets('a phone has no tray', (_) async {
    expect(Tray.here, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the settings list the page only where there is a tray', (
    tester,
  ) async {
    // Every page fits.
    tester.view
      ..physicalSize = const Size(400, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final has in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: SettingsList(
              onSelected: (_, [_]) {},
              onClose: () {},
              finding: Finding(),
              help: noHelp,
              settings: Settings(FakeSettingsStore()),
              serverName: null,
              hasHotkeys: false,
              hasSoundboard: false,
              hasWhispers: false,
              hasGames: false,
              hasCardDecoding: false,
              hasTray: has,
              hasStart: false,
              hasDirect: false,
              hasStatuses: false,
              hasControl: false,
              hasShortCommands: false,
            ),
          ),
        ),
      );
      expect(find.text('Window'), has ? findsOneWidget : findsNothing);
    }
  });
}
