// Uses the app's own screens with a real call, key and microphone, on X11. Only the Null9
// server is a stand-in. See ../README.md.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_access.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/state/voice_choices.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_live.dart';
import '../test/fake_null9_api.dart';
import '../test/fake_releases.dart';
import '../test/fake_session_store.dart';
import '../test/fake_settings_store.dart';

const _testKey = 'integration test key';
final _server = Platform.environment['NULL9_TEST_SERVER'] ?? '';
String _token(String person) =>
    Platform.environment['NULL9_TEST_TOKEN_$person'] ?? '';

Future<void> _xdotool(List<String> arguments) async {
  final result = await Process.run('xdotool', arguments);
  expect(result.exitCode, 0, reason: '${result.stderr}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('push to talk is set up and used on the screens', (tester) async {
    Future<void> until(String what, bool Function() isTrue) async {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (!isTrue()) {
        if (DateTime.now().isAfter(deadline)) {
          final texts = find
              .byType(Text)
              .evaluate()
              .map((e) => (e.widget as Text).data);
          fail('Timed out waiting until $what. On screen: $texts');
        }
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    bool shows(String text) => find.text(text).evaluate().isNotEmpty;
    Future<void> tap(Finder finder) async {
      await until('$finder is there', () => finder.evaluate().isNotEmpty);
      await tester.ensureVisible(finder.first);
      await tester.tap(finder.first);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    final settings = Settings(FakeSettingsStore());
    final voice = VoiceInput(
      calls: LiveKitCallService(),
      watcher: KeySystem.current.createWatcher(appId: 'test'),
      test: LoopbackMicrophoneTest(),
      save: (choices) async => saveVoiceChoices(settings, choices),
      settings: loadVoiceChoices(settings),
    );
    final api = FakeNull9Api()
      ..grant = CallGrant(url: _server, token: _token('A'));
    final live = FakeLive();
    final app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse('voice.example.org'),
          'token',
          api.account,
        ),
      voice: voice,
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
    );
    final other = LiveKitCallService();
    addTearDown(() async {
      await voice.calls.leave();
      await other.leave();
      app.dispose();
    });
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
      ),
    );
    await app.start();
    await until('the app connects', () => live.sockets.isNotEmpty);
    live.ready({'s1': 100});

    // The microphone test, then push to talk with F9, all in the settings.
    await tap(find.byTooltip('You'));
    await tap(find.text('Settings'));
    await tap(find.text('Voice and sound'));
    await tap(find.text('Test my microphone'));
    var loudest = 0.0;
    await until('the test hears the microphone', () {
      voice.test.level().then((level) => loudest = level);
      return loudest > 0.01;
    });
    await tap(find.text('While I hold a key'));
    expect(shows('Stop the test'), isTrue);
    await tap(find.text('Shortcuts'));
    await tap(find.text('Choose a key'));
    await _xdotool(['key', 'F9']);
    await until('the key is chosen', () => shows('Hold to talk: F9'));
    expect(loadVoiceChoices(settings).talkKey, HoldKey.f9);
    expect(loadVoiceChoices(settings).mode, VoiceMode.pushToTalk);
    await tap(find.byTooltip('Close settings'));

    // The call.
    await other.join(
      CallAccess.parse(server: _server, token: _token('B'), testKey: _testKey),
    );
    await tap(find.text('Workshop'));
    await tester.enterText(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is LabelledField && w.label.startsWith('Test key'),
        ),
        matching: find.byType(EditableText),
      ),
      _testKey,
    );
    await tap(find.text('Join call'));
    CallPerson? heard() =>
        other.state.value.people.where((person) => !person.isMe).firstOrNull;
    await until('the other sees them', () => heard()?.isEncrypted ?? false);
    await until('the bar names the key', () => shows('Hold F9 to talk'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(heard()!.isTalking, isFalse, reason: 'no key is held');
      expect(shows('Others hear you'), isFalse);
    }
    await _xdotool(['keydown', 'F9']);
    await until('the bar says so', () => shows('Others hear you'));
    await until('the other hears them', () => heard()!.isTalking);
    await _xdotool(['keyup', 'F9']);
    await until('the bar says it closed', () => shows('Hold F9 to talk'));
    await until('the other hears nothing', () => !heard()!.isTalking);

    // Muted, the key opens nothing.
    await tap(find.text('Mute'));
    await _xdotool(['keydown', 'F9']);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(heard()!.isTalking, isFalse, reason: 'they are muted');
      expect(shows('Others hear you'), isFalse);
    }
    await _xdotool(['keyup', 'F9']);
    await tap(find.text('Unmute'));

    // Voice activation.
    await voice.change(voice.settings.withMode(VoiceMode.voiceActivation));
    await until('speech opens it', () => shows('Others hear you'));
    await until('the other hears speech', () => heard()!.isTalking);
    await tap(find.text('Leave'));
    await until('the call ended', () => heard() == null);
    expect(voice.calls.state.value.isMicrophoneOpen, isFalse);
  });
}
