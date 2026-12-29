import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/notifications/phone.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  test('says how long the screen has been off, or nothing', () async {
    const channel = MethodChannel('null9/screen');
    int? millis = 90500;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'offTime' ? millis : throw call.method,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final phone = AndroidPhone();
    expect(await phone.screenOffTime(), const Duration(milliseconds: 90500));
    millis = null;
    expect(await phone.screenOffTime(), isNull);
  });
}
