// Uses the app's own screens with a real server, call, key and microphone, on X11. The
// README says how to run it.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/saved_hotkeys.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/state/voice_choices.dart';
import 'package:null9/ui/share_dialog.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';

import '../test/fake_releases.dart';
import '../test/fake_session_store.dart';
import '../test/fake_settings_store.dart';
import 'test_server.dart';

Future<void> _xdotool(List<String> arguments) async {
  final result = await Process.run('xdotool', arguments);
  expect(result.exitCode, 0, reason: '${result.stderr}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('push to talk and hotkeys are set up and used on the screens', (
    tester,
  ) async {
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
    final keys = KeySystem.current.createWatchers(
      appId: 'test',
      nameOf: (action) => action,
    )!;
    final calls = LiveKitCallService();
    final voice = VoiceInput(
      calls: calls,
      watcher: keys.talk,
      test: LoopbackMicrophoneTest(),
      recorder: MicrophoneRecorder(calls),
      save: (choices) async => saveVoiceChoices(settings, choices),
      settings: loadVoiceChoices(settings),
    );
    final hotkeys = Hotkeys(
      voice: voice,
      watchers: keys,
      save: (choices) => saveHotkeys(settings, choices),
      choices: loadHotkeys(settings),
    );
    final call = await TestCall.create();
    final me = await call.person();
    // Only the app's own connection may speak for them.
    await me.disconnect();
    final address = ServerAddress.parse('http://$testServer');
    final api = HttpNull9Api(address)..token = me.token;
    final app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(address, me.token, await api.me()),
      voice: voice,
      makeApi: HttpNull9Api.new,
      connectLive: connectLive,
      settings: settings,
      hotkeys: hotkeys,
    );
    final otherPerson = await call.person();
    final other = LiveKitCallService();
    addTearDown(() async {
      await voice.calls.leave();
      await other.leave();
      await otherPerson.disconnect();
      api.close();
      app.dispose();
      hotkeys.dispose();
    });
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        notifications: AppNotifications(app: app, device: settings),
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
      ),
    );
    await app.start();
    await until(
      'the app connects',
      () => app.session?.liveStatus.value.isConnected ?? false,
    );

    // The microphone test, then push to talk with F9, all in the settings.
    await tap(find.byTooltip('Null9 settings'));
    await tap(find.text('Voice and sound'));
    await tap(find.text('Test my microphone'));
    var loudest = 0.0;
    await until('the test hears the microphone', () {
      voice.test.level().then((level) => loudest = level);
      return loudest > 0.01;
    });
    await tap(find.text('While I hold a key'));
    expect(shows('Stop the test'), isTrue);
    await tap(find.text('Hotkeys'));
    // The rows are in the order of [HotkeyAction]: push to talk, mute, deafen, leave, share.
    for (final (keys, label) in [
      ('F9', 'F9'),
      ('ctrl+shift+m', 'Ctrl + Shift + M'),
      ('ctrl+shift+d', 'Ctrl + Shift + D'),
      ('ctrl+alt+l', 'Ctrl + Alt + L'),
      ('ctrl+shift+s', 'Ctrl + Shift + S'),
    ]) {
      await tap(find.text('Set'));
      await _xdotool(['key', keys]);
      await until('$label is chosen', () => shows(label));
    }
    expect(
      loadHotkeys(settings)[HotkeyAction.leave],
      const Hotkey(HoldKey.l, ctrl: true, alt: true),
    );
    expect(loadVoiceChoices(settings).talkKey, HoldKey.f9);
    expect(loadVoiceChoices(settings).mode, VoiceMode.pushToTalk);
    await tap(find.byTooltip('Close settings'));

    // The call.
    await other.join(await otherPerson.access());
    await tap(find.text('talk'));
    CallPerson? heard() =>
        other.state.value.people.where((person) => !person.isMe).firstOrNull;
    await until('the other sees them', () => heard()?.isEncrypted ?? false);
    await until('the call is private', () => shows('Encrypted'));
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

    // One press is one change, although the window and the system both see it. The key
    // stays down until then, because the app can miss a short press while it draws.
    Future<void> press(String keys, String what, bool Function() isSo) async {
      await _xdotool(['keydown', keys]);
      await until(what, isSo);
      await _xdotool(['keyup', keys]);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(isSo(), isTrue, reason: '$what, and it stays so');
      }
    }

    CallState state() => voice.calls.state.value;
    await press('ctrl+shift+m', 'the hotkey mutes', () => state().isMuted);
    await until('the other sees it', () => heard()!.isMuted);
    await press('ctrl+shift+m', 'it unmutes', () => !state().isMuted);
    await press('ctrl+shift+d', 'the hotkey deafens', () => state().isDeafened);
    await press('ctrl+shift+m', 'both end', () {
      return !state().isDeafened && !state().isMuted;
    });
    expect(state().isMicrophoneOpen, isFalse, reason: 'no key is held');

    // Sharing only asks what to share.
    await press('ctrl+shift+s', 'the hotkey opens the picker', () {
      return find.byType(ShareDialog).evaluate().length == 1;
    });
    expect(state().shares, isEmpty);
    await tap(find.text('Cancel'));

    // Voice activation.
    await voice.change(voice.settings.withMode(VoiceMode.voiceActivation));
    await until('speech opens it', () => shows('Others hear you'));
    await until('the other hears speech', () => heard()!.isTalking);
    await _xdotool(['keydown', 'ctrl+alt+l']);
    await until('the other sees them leave', () => heard() == null);
    await _xdotool(['keyup', 'ctrl+alt+l']);
    // The microphone closes first, and the app says so once everything has ended.
    await until('the call ended', () => state().phase == CallPhase.idle);
    expect(voice.calls.state.value.isMicrophoneOpen, isFalse);
  });
}
