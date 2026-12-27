import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/ui/device_picker.dart';

void main() {
  testWidgets('appears once a device is plugged in', (tester) async {
    var devices = const <AudioDevice>[];
    var fails = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DevicePicker(
            label: 'Microphone',
            load: () async {
              if (fails) throw Exception('busy');
              return devices;
            },
            onPicked: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Microphone'), findsNothing);
    devices = const [AudioDevice(id: 'usb', name: 'USB microphone')];
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('Microphone'), findsOneWidget);
    fails = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(
      find.text('Microphone'),
      findsOneWidget,
      reason: 'it keeps the list',
    );
  });
}
