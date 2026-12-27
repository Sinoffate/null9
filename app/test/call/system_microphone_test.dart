import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/system_microphone.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const desk = AudioDevice(id: 'desk', name: 'Desk microphone');
  const headset = AudioDevice(id: 'headset', name: 'Headset');

  test("the system's own one comes first, by the name in the list", () {
    const own = AudioDevice(id: 'headset', name: '');
    expect(putFirst(own, [desk, headset]), [headset, desk]);
    expect(putFirst(own, [headset, desk]), [headset, desk]);
  });

  test('one that is not listed is added, if it has a name', () {
    const usb = AudioDevice(id: '12', name: 'USB headset');
    expect(putFirst(usb, [desk]), [usb, desk]);
    const unknown = AudioDevice(id: '12', name: '');
    expect(putFirst(unknown, [desk, headset]), [desk, headset]);
  });

  test('Android says which one it records from, or nothing', () async {
    Object? answer = {'id': '12', 'name': 'USB headset'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('null9/microphone'),
          (call) async => call.method == 'inUse' ? answer : fail(call.method),
        );
    expect(
      await findOnAndroid(),
      const AudioDevice(id: '12', name: 'USB headset'),
    );
    answer = null;
    expect(await findOnAndroid(), isNull);
  });

  test('only Windows has to be told which one to open', () async {
    const system = SystemMicrophone(find: _never);
    expect(await system.toOpen(), isNull);
  });
}

Future<AudioDevice?> _never() => fail('asked');
