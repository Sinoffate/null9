// Plugs microphones in and out on the settings page and in a real call. See ../README.md.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/call/system_microphone.dart';
import 'package:null9/voice_input/sound_settings.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import 'two_microphones.dart';

const _name = 'Null9TestHeadset';

CallAccess _access(String person) => CallAccess.parse(
  server: Platform.environment['NULL9_TEST_SERVER'] ?? '',
  token: Platform.environment['NULL9_TEST_TOKEN_$person'] ?? '',
  testKey: 'integration test key',
);

Future<void> _until(String what, bool Function() isSo) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!isSo()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the settings page follows, and its test ends', (tester) async {
    final calls = LiveKitCallService();
    final test = LoopbackMicrophoneTest();
    var settings = const VoiceSettings();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => SoundSettings(
                settings: settings,
                onChanged: (changed) => setState(() => settings = changed),
                microphones: calls.microphones,
                speakers: calls.speakers,
                test: test,
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> look() async {
      await Future<void>.delayed(const Duration(seconds: 3));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> openMenu() async {
      await tester.tap(find.byType(DropdownMenu<String?>).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await look();
    final unplug = await plugIn(_name);
    await look();
    await openMenu();
    await tester.tap(find.text(_name).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(settings.microphoneId, isNotNull);

    await tester.tap(find.text('Test my microphone'));
    await look();
    expect(await microphonesInUse(), {_name});
    await unplug();
    await look();
    expect(find.textContaining('$_name was unplugged'), findsOneWidget);
    expect(find.text('Not connected now'), findsWidgets);
    expect(find.text('Test my microphone'), findsOneWidget);
    await plugIn(_name);
    await look();
    expect(find.text('Not connected now'), findsNothing);
  });

  for (final isChosen in [true, false]) {
    final whose = isChosen ? 'their own' : "the system's";
    testWidgets('unplugging $whose choice mutes in a call', (_) async {
      final unplug = await plugIn(_name);
      if (!isChosen) await chooseForSystem(_name);
      final a = LiveKitCallService();
      final b = LiveKitCallService();
      final id = (await a.microphones())
          .firstWhere((device) => device.name == _name)
          .id;
      final input = VoiceInput(
        calls: a,
        watcher: null,
        test: LoopbackMicrophoneTest(),
        recorder: MicrophoneRecorder(a),
        save: (_) async {},
        settings: VoiceSettings(
          microphoneId: isChosen ? id : null,
          threshold: 0,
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
      await _until('b hears a', () => heard()?.isTalking ?? false);
      expect(input.notice, isNull);
      expect(await microphonesInUse(), {_name});

      final watch = Stopwatch()..start();
      await unplug();
      await _until('a is muted', () => a.state.value.isMuted);
      expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
      // Muting comes first, then the other microphone.
      await _until('a is told', () => input.notice != null);
      expect(input.notice, contains('$_name was unplugged, so you are muted'));
      await _until('b hears a no more', () => !heard()!.isTalking);
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(heard()!.isTalking, isFalse);
      }

      await plugIn(_name);
      if (isChosen) {
        await _until('it is back', () => input.notice!.contains('again'));
      }
      expect(a.state.value.isMuted, isTrue, reason: 'only a unmutes');
      await a.setMuted(false);
      await _until('b hears a again', () => heard()!.isTalking);
    });
  }

  // Stands in for Windows, where the library lists another one first than the system
  // uses. See SystemMicrophone.
  testWidgets('the system decides, not the order of the list', (_) async {
    final [first, second] = await addTwoMicrophones();
    var own = second;
    final system = SystemMicrophone(find: () async => own, mustBeChosen: true);
    final test = LoopbackMicrophoneTest(systemMicrophone: system);
    addTearDown(test.stop);
    await test.start();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await microphonesInUse(), {second.name});
    await test.stop();

    for (final device in [first, second]) {
      own = device;
      final a = LiveKitCallService(systemMicrophone: system);
      addTearDown(a.leave);
      expect((await a.microphones()).first, device);
      await a.join(_access('A'), microphoneOpen: false);
      await _until('a sends', () => a.state.value.phase == CallPhase.inCall);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await microphonesInUse(), {device.name});
      await a.leave();
      await _until('a left', () => a.state.value.phase == CallPhase.idle);
    }
  });
}
