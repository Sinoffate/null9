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

  test('Windows tells a button from a click', () async {
    messenger.setMockMethodCallHandler(window, (_) async => null);
    final heard = <String>[];
    for (final payload in ['7', '-4 stay', '', 'x stay']) {
      answerNotice(
        payload,
        onOpened: (id) => heard.add('open $id'),
        onAction: (id, action) => heard.add('$action $id'),
      );
    }
    expect(heard, ['open 7', 'stay -4']);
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
