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
    openNotice(7, ids.add);
    openNotice(null, ids.add);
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
    openNotice(7, ids.add);
    await pumpEventQueue();
    expect(ids, [7]);
  });
}
