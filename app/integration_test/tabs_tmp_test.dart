import 'dart:ffi' hide Size;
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
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/livekit_call_service.dart';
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

Future<void> _f9(bool down) async {
  if (!Platform.isWindows) return _xdotool([down ? 'keydown' : 'keyup', 'F9']);
  DynamicLibrary.open('user32.dll').lookupFunction<Void Function(Uint8, Uint8, Uint32, UintPtr), void Function(int, int, int, int)>('keybd_event')(0x78, 0, down ? 0 : 2, 0);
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
    final voice = VoiceInput(
      calls: LiveKitCallService(),
      watcher: keys.talk,
      test: LoopbackMicrophoneTest(),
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
    await call.secondServer(me.token);
    await call.textChannel('words');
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


    await other.join(await otherPerson.access());
    await tap(find.text('talk'));
    if (shows('Join call')) await tap(find.text('Join call'));
    CallPerson? heard() =>
        other.state.value.people.where((p) => !p.isMe).firstOrNull;
    await until('the other sees them', () => heard()?.isEncrypted ?? false);
    var bad = 0;
    final svc = voice.calls as LiveKitCallService;
    var loudest = 0.0, levels = 0;
    final hearing = svc.microphoneLevel.listen((l) { levels++; if (l > loudest) loudest = l; });
    addTearDown(hearing.cancel);
    Future<Object?> sent() async {
      for (final p in svc.room!.localParticipant!.audioTrackPublications) {
        for (final r in await p.track?.sender?.getStats() ?? const []) {
          if (r.type == 'outbound-rtp') return r.values['packetsSent'];
        }
      }
      return null;
    }
    print('LOOK microphones ${(await svc.microphones()).map((d) => d.name)} speakers ${(await svc.speakers()).map((d) => d.name)}');
    await other.setMuted(true);
    Future<void> check(String where, {bool key = false}) async {
      if (key) await _f9(true);
      var talk = 0, open = 0, sign = 0;
      const n = 30;
      loudest = 0; levels = 0;
      final before = await sent();
      for (var i = 0; i < n; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (heard()?.isTalking ?? false) talk++;
        if (voice.calls.state.value.isMicrophoneOpen) open++;
        if (shows('Others hear you')) sign++;
      }
      if (key) await _f9(false);
      await tester.pump(const Duration(milliseconds: 500));
      if (talk < 10) bad++;
      // ignore: avoid_print
      final after = await sent();
      print('LOOK $where: heard $talk open $open sign $sign of $n  phase ${voice.calls.state.value.phase} muted ${voice.calls.state.value.isMuted} notice ${voice.notice} problem ${svc.state.value.microphoneProblem} level ${loudest.toStringAsFixed(3)} x$levels sent $before-$after cleaner ${svc.noiseRemoval.cleaner.status.name} encrypted ${heard()?.isEncrypted}');
    }

    for (final (name, s) in [
      ('speak', const VoiceSettings()),
      ('always', const VoiceSettings(threshold: 0)),
      ('key', const VoiceSettings(mode: VoiceMode.pushToTalk, talkKey: HoldKey.f9)),
    ]) {
      await voice.change(s);
      final key = name == 'key';
      await check('$name start', key: key);
      for (final server in ['Second', 'Test']) {
        await tap(find.text(server));
        await check('$name server $server', key: key);
      }
      for (final channel in ['words', 'talk']) {
        await tap(find.text(channel));
        await check('$name channel $channel', key: key);
      }
      await tap(find.byTooltip('You'));
      await tap(find.text('Settings'));
      final pages = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList();
      // ignore: avoid_print
      print('LOOK texts $pages');
      for (final page in ['Voice and sound', 'Hotkeys', 'Look', 'Account', 'Voice and sound']) {
        if (find.text(page).evaluate().isEmpty) continue;
        await tap(find.text(page));
        await check('$name page $page', key: key);
      }
      await tap(find.byTooltip('Close settings'));
      await check('$name closed settings', key: key);
    }
    await voice.change(const VoiceSettings());
    for (final noise in [NoiseSuppression.builtIn, NoiseSuppression.off, NoiseSuppression.strong]) {
      await voice.change(voice.settings.withNoise(noise));
      await check('noise ${noise.name}');
    }
    for (var i = 0; i < 2; i++) {
      await other.leave();
      await until('the other left', () => heard() == null);
      await tester.pump(const Duration(seconds: 5));
      await check('alone');
      await other.join(await otherPerson.access());
      await other.setMuted(true);
      await until('they are back', () => heard() != null);
      await check('the other came back');
    }
    await svc.setDeafened(true);
    await tester.pump(const Duration(seconds: 3));
    await svc.setDeafened(false);
    await check('deafened and back');
    expect(bad, 0);
  });
}
