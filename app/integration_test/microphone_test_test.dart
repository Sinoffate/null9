// Plays the machine's real microphone back. See ../README.md.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/microphone_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('hears the microphone, and nothing after it stops', (_) async {
    final test = LoopbackMicrophoneTest();
    addTearDown(test.stop);
    expect(await test.level(), 0);
    await test.start();
    var loudest = 0.0;
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final level = await test.level();
      if (level > loudest) loudest = level;
    }
    expect(loudest, greaterThan(0.01));
    await test.stop();
    expect(await test.level(), 0);
  });

  testWidgets('stopping while it starts leaves nothing running', (_) async {
    final test = LoopbackMicrophoneTest();
    final starting = test.start();
    await test.stop();
    await starting;
    expect(await test.level(), 0);
  });
}
