// Holds a real key in a real call, on X11. See ../README.md.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

CallAccess _access(String person) => CallAccess.parse(
  server: Platform.environment['NULL9_TEST_SERVER'] ?? '',
  token: Platform.environment['NULL9_TEST_TOKEN_$person'] ?? '',
  testKey: 'integration test key',
);

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<void> _key(String action) async {
  final result = await Process.run('xdotool', [action, 'F9']);
  expect(result.exitCode, 0, reason: '${result.stderr}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('others hear someone only while they hold the key', (_) async {
    final a = LiveKitCallService();
    final b = LiveKitCallService();
    final input = VoiceInput(
      calls: a,
      watcher: KeySystem.current
          .createWatchers(appId: 'test', nameOf: (action) => action)
          ?.talk,
      test: LoopbackMicrophoneTest(),
      recorder: MicrophoneRecorder(a),
      save: (_) async {},
      settings: const VoiceSettings(
        mode: VoiceMode.pushToTalk,
        talkKey: HoldKey.f9,
      ),
    );
    addTearDown(() async {
      input.dispose();
      await a.leave();
      await b.leave();
    });
    CallPerson? heard() =>
        b.state.value.people.where((person) => !person.isMe).firstOrNull;

    await b.join(_access('B'));
    await input.join(_access('A'));
    await _until('b sees a', () => heard()?.isEncrypted ?? false);
    await _until('the key is watched', () => input.keyResult is Watching);
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(heard()!.isTalking, isFalse, reason: 'no key is held');
    }
    await _key('keydown');
    await _until('b hears a', () => heard()!.isTalking);
    expect(heard()!.isMuted, isFalse);
    await _key('keyup');
    await _until('b hears a no more', () => !heard()!.isTalking);
  });
}
