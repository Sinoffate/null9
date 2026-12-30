import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/notifications/desktop_notices.dart';

void main() {
  const window = MethodChannel('null9/window');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(window, null));

  test('a click brings the window to the front', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(window, (call) async {
      calls.add(call.method);
      return null;
    });
    final ids = <int>[];
    pressNotice(7, null, ids.add, (_, _) => fail('No button.'));
    pressNotice(null, null, ids.add, (_, _) => fail('No button.'));
    await pumpEventQueue();
    expect(ids, [7]);
    expect(calls, ['raise']);
  });

  test('the message opens even if the window can not be raised', () async {
    messenger.setMockMethodCallHandler(
      window,
      (_) async => throw PlatformException(code: 'no'),
    );
    final ids = <int>[];
    pressNotice(7, null, ids.add, (_, _) => fail('No button.'));
    await pumpEventQueue();
    expect(ids, [7]);
  });

  test('only the button to open brings the window to the front', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(window, (call) async {
      calls.add(call.method);
      return null;
    });
    final opened = <int>[];
    final pressed = <(int, String)>[];
    void press(String key) =>
        pressNotice(7, key, opened.add, (id, key) => pressed.add((id, key)));
    press('no-reminder');
    await pumpEventQueue();
    expect((opened.length, calls.length), (0, 0));
    expect(pressed, [(7, 'no-reminder')]);
    press('open');
    await pumpEventQueue();
    expect(opened, [7]);
    expect(calls, ['raise']);
    expect(pressed, hasLength(1));
  });
}
