import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/ui/tv.dart';
import 'package:null9/updates/update_checks.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import '../permissions/open_app.dart' show field;

/// What a TV of 1080p tells its apps.
const _tv = Size(960, 540);

Future<void> _open(WidgetTester tester, {bool isTv = true}) async {
  tester.view
    ..physicalSize = _tv
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final settings = Settings(FakeSettingsStore());
  final app = AppModel(
    store: FakeSessionStore(),
    voice: voiceFor(FakeCallService()),
    makeApi: (_) => FakeNull9Api(),
    connectLive: (_, _) => FakeLive().connect(),
    settings: settings,
  );
  final notifications = AppNotifications(
    app: app,
    device: settings,
    system: FakeNotices(),
  );
  addTearDown(notifications.dispose);
  addTearDown(app.dispose);
  await tester.pumpWidget(
    Null9(
      app: app,
      settings: settings,
      notifications: notifications,
      updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
      isTv: isTv,
    ),
  );
  await app.start();
  await tester.pumpAndSettle();
}

bool _isIn(WidgetTester tester, String label) =>
    tester.widget<EditableText>(field(label)).focusNode.hasPrimaryFocus;

/// What draws the frame around the thing with the focus.
final _frame = find
    .descendant(
      of: find.byType(RemoteKeys),
      matching: find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.foregroundPainter != null,
      ),
    )
    .first;

RRect _around(Rect place) =>
    RRect.fromRectAndRadius(place.inflate(3), const Radius.circular(10));

/// Paints the frame at [place], or anywhere.
PaintPattern _paints([RRect? place]) => paints
  ..something(
    (method, arguments) =>
        method == #drawRRect &&
        (arguments[1] as Paint).strokeWidth == 3 &&
        (place == null || arguments[0] == place),
  );

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a remote gets through the whole sign-in form', (tester) async {
    await _open(tester);
    const down = LogicalKeyboardKey.arrowDown;
    for (final label in ['Server address', 'Username', 'Password']) {
      await _press(tester, down);
      expect(_isIn(tester, label), isTrue, reason: label);
    }
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_isIn(tester, 'Username'), isTrue);
    await _press(tester, down);
    await _press(tester, down);
    // The letters of tests are so wide that this button stands below the first one.
    await _press(tester, down);
    final button = find.widgetWithText(OutlinedButton, 'I have an invite');
    expect(_frame, _paints(_around(tester.getRect(button))));
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.text('Use an invite'), findsOneWidget);
  });

  testWidgets('the middle button opens the keyboard again', (tester) async {
    await _open(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(tester.testTextInput.isVisible, isTrue);
    tester.testTextInput.hide();
    await _press(tester, LogicalKeyboardKey.select);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('a text field has no second frame', (tester) async {
    await _open(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_frame, isNot(_paints()));
  });

  testWidgets('shows the focus before any key', (tester) async {
    await _open(tester);
    expect(FocusManager.instance.highlightMode, FocusHighlightMode.traditional);
  });

  testWidgets('elsewhere, the arrows stay in a text field', (tester) async {
    await _open(tester, isTv: false);
    await tester.tap(field('Server address'));
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_isIn(tester, 'Server address'), isTrue);
  });

  testWidgets('up and down leave a slider alone', (tester) async {
    var value = 0.5;
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        builder: (_, child) => RemoteKeys(child: child!),
        home: StatefulBuilder(
          builder: (_, setState) => Material(
            child: Column(
              children: [
                Slider(
                  autofocus: true,
                  value: value,
                  onChanged: (to) => setState(() => value = to),
                ),
                TextButton(onPressed: () {}, child: const Text('Below')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowRight);
    final moved = value;
    expect(moved, greaterThan(0.5));
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(value, moved);
    expect(Focus.of(tester.element(find.text('Below'))).hasFocus, isTrue);
  });

  testWidgets('asks Android whether this is a TV', (tester) async {
    const device = MethodChannel('null9/device');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      device,
      (call) async => call.method == 'isTv',
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        device,
        null,
      ),
    );
    expect(await isTv(), isTrue);
  });
}
