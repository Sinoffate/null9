import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/interfaces/app_interface.dart';
import 'package:null9/interfaces/page_look.dart';
import 'package:null9/interfaces/scene_fonts.dart';
import 'package:null9/screens/title_bar.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/ui/edge_window.dart';
import 'package:null9/ui/window_frame.dart';

import '../fake_settings_store.dart';
import '../interfaces/fake_edge.dart';
import '../permissions/open_app.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('null9/frame');
  setUpAll(
    () => Future.wait([for (final font in SceneFont.values) font.load()]),
  );

  /// What the runner was asked.
  final asked = <(String, Object?)>[];
  late Settings settings;

  void answer(Future<Object?> Function(MethodCall)? handler) =>
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, handler);

  setUp(() {
    asked.clear();
    settings = Settings(FakeSettingsStore());
    answer((call) async {
      asked.add((call.method, call.arguments));
      return null;
    });
  });
  tearDown(() => answer(null));

  /// What the runner says.
  Future<void> tell(WidgetTester tester, String method, Object? about) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method, about)),
      (_) {},
    );
    await tester.pump();
  }

  Future<WindowFrame> open(WidgetTester tester) async {
    final frame = WindowFrame.forThisSystem()!;
    await frame.follow(settings, borderOf: () => const Color(0xFF123456));
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: settings,
        builder: (_, _) => MaterialApp(
          theme: appPalette(settings).theme,
          builder: (_, child) => FramedWindow(
            frame: frame,
            interface: chosenInterface(settings),
            child: child!,
          ),
          home: Builder(
            builder: (context) =>
                Text('${MediaQuery.sizeOf(context).height.round()}'),
          ),
        ),
      ),
    );
    asked.clear();
    return frame;
  }

  final onLinux = TargetPlatformVariant.only(TargetPlatform.linux);
  final onWindows = TargetPlatformVariant.only(TargetPlatform.windows);
  final onBoth = TargetPlatformVariant({
    TargetPlatform.linux,
    TargetPlatform.windows,
  });

  testWidgets('its buttons do what they say', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    for (final (label, method) in [
      ('Minimize', 'minimize'),
      ('Maximize', 'maximize'),
      ('Close', 'close'),
    ]) {
      await tester.tap(find.bySemanticsLabel(label));
      expect(asked, [(method, null)]);
      asked.clear();
    }
    await tell(tester, 'state', {'isMaximized': true, 'isActive': false});
    expect(find.bySemanticsLabel('Restore'), findsOne);
    semantics.dispose();
  }, variant: onBoth);

  testWidgets('leaves the rest of the window to the app', (tester) async {
    await open(tester);
    expect(find.text('568'), findsOne);
    expect(tester.getTopLeft(find.text('568')), const Offset(0, 32));

    WindowFrame.setUsesSystemFrame(settings, true);
    await tester.pumpAndSettle();
    expect(asked.single.$1, 'set');
    expect((asked.single.$2! as Map)['isOn'], isFalse);
    expect(find.byType(TitleBar), findsNothing);
    expect(find.text('600'), findsOne);
  }, variant: onBoth);

  testWidgets('draws a line around the window without filling all of it', (
    tester,
  ) async {
    await open(tester);
    final colour = frameColour(appPalette(settings)).toARGB32();
    final drawn = <Rect>[];
    expect(
      tester.renderObject(find.byType(FramedWindow)),
      paints..everything((method, arguments) {
        if (method == #drawRect &&
            (arguments[1] as Paint).color.toARGB32() == colour) {
          final Paint(:style) = arguments[1] as Paint;
          expect(style, PaintingStyle.fill, reason: 'A stroke costs the area.');
          drawn.add(arguments[0] as Rect);
        }
        return true;
      }),
    );
    expect(drawn, const [
      Rect.fromLTRB(0, 0, 800, 1),
      Rect.fromLTRB(0, 599, 800, 600),
      Rect.fromLTRB(0, 1, 1, 599),
      Rect.fromLTRB(799, 1, 800, 599),
    ]);

    await tell(tester, 'state', {'isMaximized': true, 'isActive': true});
    drawn.clear();
    expect(
      tester.renderObject(find.byType(FramedWindow)),
      paints..everything((method, arguments) {
        if (method == #drawRect) drawn.add(arguments[0] as Rect);
        return true;
      }),
    );
    expect(drawn, isNot(contains(const Rect.fromLTRB(0, 0, 800, 1))));
  }, variant: onLinux);

  testWidgets('leaves the frame to a system that refuses', (tester) async {
    answer((_) => throw MissingPluginException());
    await open(tester);
    expect(find.byType(TitleBar), findsNothing);
  }, variant: onBoth);

  testWidgets('goes away while the window is a bar at the edge', (
    tester,
  ) async {
    FakeEdge();
    await open(tester);
    await EdgeWindow.place((
      isLeft: true,
      width: 104,
      takesKeys: true,
      barWidth: 104,
      panelHeight: null,
    ));
    await tester.pump();
    expect(find.byType(TitleBar), findsNothing);
    await EdgeWindow.end();
    await tester.pump();
    expect(find.byType(TitleBar), findsOne);
  }, variant: onLinux);

  testWidgets('tells the desktop when someone grabs it or an edge', (
    tester,
  ) async {
    await open(tester);
    const bar = Offset(300, 16);
    await tester.dragFrom(bar, const Offset(40, 0), kind: .mouse);
    expect(asked, [('move', null)]);
    asked.clear();

    await tester.tapAt(bar);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(bar);
    await tester.pumpAndSettle();
    expect(asked, [('maximize', null)]);
    asked.clear();

    await tester.tapAt(bar, buttons: kSecondaryButton);
    expect(asked, [('menu', null)]);
    asked.clear();

    for (final (place, edge) in const [
      (Offset(1, 1), 0),
      (Offset(400, 1), 1),
      (Offset(799, 1), 2),
      (Offset(1, 300), 3),
      (Offset(799, 300), 4),
      (Offset(1, 599), 5),
      (Offset(400, 599), 6),
      (Offset(799, 599), 7),
    ]) {
      await tester.tapAt(place);
      expect(asked, [('resize', edge)]);
      asked.clear();
    }
    await tester.pumpAndSettle();

    // Nothing to resize then, and the button for closing reaches the corner.
    await tell(tester, 'state', {'isMaximized': true, 'isActive': true});
    await tester.tapAt(const Offset(799, 1));
    expect(asked, [('close', null)]);
  }, variant: onLinux);

  testWidgets('Windows handles its title bar itself', (tester) async {
    await open(tester);
    await tester.dragFrom(
      const Offset(300, 16),
      const Offset(40, 0),
      kind: .mouse,
    );
    await tester.tapAt(const Offset(1, 300));
    expect(asked, isEmpty);
  }, variant: onWindows);

  testWidgets('has the look of every interface', (tester) async {
    settings
      ..isTestVersion = true
      ..triesLater = true;
    await open(tester);
    for (final one in interfaces) {
      settings.interface = one.id;
      await tester.pump();
      expect(tester.takeException(), isNull, reason: one.name);
      expect(
        tester.widget<TitleBar>(find.byType(TitleBar)).interface,
        same(one),
      );
    }
  }, variant: onLinux);

  testDesktop('menus still open at the mouse below it', (tester) async {
    final it = OpenApp()..frame = WindowFrame();
    await it.frame!.follow(
      it.settings,
      borderOf: () => const Color(0xFF000000),
    );
    await it.open(tester);
    expect(find.byType(TitleBar), findsOne);
    final channel = tester.getCenter(find.text('roadmap').first);
    await tester.tapAt(channel, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final menu = tester.getTopLeft(
      find.byWidgetPredicate((one) => one is PopupMenuEntry).first,
    );
    expect((menu - channel).distance, lessThan(80));
  });

  testDesktop('can be grabbed at its very top and bottom', (tester) async {
    final it = OpenApp()..frame = WindowFrame();
    await it.frame!.follow(
      it.settings,
      borderOf: () => const Color(0xFF000000),
    );
    await it.open(tester);
    final bar = tester.getRect(find.byType(TitleBar));
    final grab = tester.getRect(
      find
          .ancestor(
            of: find.descendant(
              of: find.byType(TitleBar),
              matching: find.text('Null9'),
            ),
            matching: find.byType(GestureDetector),
          )
          .first,
    );
    expect(grab.height, bar.height);
  });
}
