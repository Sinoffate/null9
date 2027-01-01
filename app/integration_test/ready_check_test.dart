// Asks whether everyone is ready on the app's own screens, with a real server and call, on
// X11. The README says how to run it.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/sounds/call_sounds.dart';
import 'package:null9/sounds/tone_player.dart';
import 'package:null9/sounds/tones.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/saved_hotkeys.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/state/voice_choices.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/voice_input/voice_input.dart';

import '../test/fake_releases.dart';
import '../test/fake_session_store.dart';
import '../test/fake_settings_store.dart';
import 'test_server.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a ready check in a real call', (tester) async {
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

    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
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
      choices: HotkeyChoices.fromJson({
        HotkeyAction.ready.id: const Hotkey(
          HoldKey.r,
          ctrl: true,
          alt: true,
        ).id,
      }),
    );
    final sounds = CallSounds(voice: voice, player: TonePlayer.forThisSystem());
    final played = <Tone>[];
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
      playRoundSound: (tone) {
        played.add(tone);
        sounds.playForRound(tone);
      },
    );
    final friend = await call.person();
    final friendsCall = LiveKitCallService();
    Map<String, Object?>? heard;
    final listening = friend.others.listen((message) {
      if (message['type'] == 'round_changed') {
        heard = message['round'] as Map<String, Object?>?;
      }
    });
    addTearDown(() async {
      await listening.cancel();
      await voice.calls.leave();
      await friendsCall.leave();
      await friend.disconnect();
      api.close();
      app.dispose();
      sounds.dispose();
      hotkeys.dispose();
    });
    final path = '/channels/${call.channel}';
    Future<void> friendIsReady() =>
        ask('PUT', '$path/rounds/${heard!['id']}/ready', token: friend.token);
    bool isReady(String id) => (heard!['people']! as List).any(
      (person) => (person as Map)['user_id'] == id && person['ready'] == true,
    );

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
    await friendsCall.join(await friend.access());
    await tap(find.text('talk'));
    await until('the call is private', () => shows('Encrypted'));

    // The app asks. Whoever asks is ready.
    await tap(find.text('Activities'));
    await tap(find.text('Ready check'));
    await until('the friend is asked', () => heard != null);
    expect(heard!['kind'], 'ready_check');
    expect(isReady(me.id), isTrue);
    expect(isReady(friend.id), isFalse);
    await until('the card counts', () => shows('You asked. 1 of 2 is ready'));
    await friendIsReady();
    await until('everyone is ready', () => shows('Everyone is ready'));
    await until('the card goes', () => !shows('Everyone is ready'));

    // The friend asks, and the key answers.
    heard = null;
    await ask('POST', '$path/round/ready-check', token: friend.token);
    await until('the app asks', () => shows('Are you ready?'));
    expect(shows("I'm ready"), isTrue);
    expect(played.last, Tone.readyCheck);
    // Long enough to hear that the question stays out of the call.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // It stays down until then, because the app can miss a short press while it draws.
    Future<void> xdotool(List<String> arguments) async {
      final result = await Process.run('xdotool', arguments);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    await xdotool(['keydown', 'ctrl+alt+r']);
    await until('the key answers', () => isReady(me.id));
    await xdotool(['keyup', 'ctrl+alt+r']);
    await until('everyone is ready again', () => shows('Everyone is ready'));
    await until('the card goes again', () => !shows('Everyone is ready'));

    // One more, which the friend ends. Then the app says who did.
    heard = null;
    await ask('POST', '$path/round/ready-check', token: friend.token);
    await until('the app asks again', () => shows('Are you ready?'));
    await ask('DELETE', '$path/rounds/${heard!['id']}', token: friend.token);
    await until('the question goes', () => !shows('Are you ready?'));

    // Leaving takes someone out of a check, and one person alone ends it.
    heard = null;
    await ask('POST', '$path/round/ready-check', token: friend.token);
    await until('the app asks a last time', () => shows('Are you ready?'));
    await friendsCall.leave();
    await until('the check ends', () => !shows('Are you ready?'));
  });
}
