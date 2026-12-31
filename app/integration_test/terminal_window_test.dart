// Shares and watches a terminal on the app's own screens, with a real window, shell, server and
// keyboard, on X11. The README says how to run it.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/stream_windows/window_system.dart';
import 'package:null9/terminal/own_terminal.dart';
import 'package:null9/updates/update_checks.dart';

import '../test/fake_releases.dart';
import '../test/fake_session_store.dart';
import '../test/fake_settings_store.dart';
import '../test/fake_voice.dart';
import 'terminal_person.dart';
import 'test_server.dart';

Future<void> _xdotool(List<String> arguments) async {
  final result = await Process.run('xdotool', arguments);
  expect(result.exitCode, 0, reason: '${result.stderr}');
}

void main() {
  // Left to itself, the test stops when the real mouse is over a window that is just opening.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized()
          .shouldPropagateDevicePointerEvents =
      true;

  testWidgets('a terminal is shown and watched on the screens', (tester) async {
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

    /// NULL9_TEST_HOLD keeps what is on screen for that many seconds.
    Future<void> hold() async {
      final seconds = int.parse(Platform.environment['NULL9_TEST_HOLD'] ?? '0');
      for (var i = 0; i < seconds * 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> tap(Finder finder) async {
      await until('$finder is there', () => finder.evaluate().isNotEmpty);
      await tester.tap(finder.last);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> type(String command) async {
      await _xdotool(['type', '--delay', '20', command]);
      await _xdotool(['key', 'Return']);
    }

    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    final calls = LiveKitCallService();
    final call = await TestCall.create();
    final me = await call.person();
    // Only the app's own connection may speak for them.
    await me.disconnect();
    final address = ServerAddress.parse('http://$testServer');
    final api = HttpNull9Api(address)..token = me.token;
    final app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(address, me.token, await api.me()),
      voice: voiceFor(calls),
      makeApi: HttpNull9Api.new,
      connectLive: connectLive,
      settings: settings,
    );
    final other = await TerminalPerson.of(call);
    addTearDown(() async {
      await calls.leave();
      await other.goAway();
      api.close();
      app.dispose();
    });
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        notifications: AppNotifications(app: app, device: settings),
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
        streamWindows: StreamWindows(DesktopWindows.forThisSystem()),
      ),
    );
    await app.start();
    await until(
      'the app connects',
      () => app.session?.liveStatus.value.isConnected ?? false,
    );
    await tap(find.text('talk').first);
    await until('the call is private', () => calls.watching.serverKey != null);
    await other.join();

    // Our own, in a window that has the keyboard at once.
    final terminals = calls.watching.terminals;
    await tap(find.text('Share'));
    await tap(find.text('Terminal'));
    await tap(find.text('Open a terminal'));
    final own = terminals.own!;
    String ours() => TerminalPerson.textOf(own.screen);
    await until('the shell is there', () => !own.screen.isEmpty);
    await until('it has the keyboard', () => own.hasKeyboard);
    await type(r'PS1="ready> "; clear');
    await until('it is ready', () => ours().startsWith('ready>'));
    await type('echo HID""DEN; clear');
    await type('echo hel""lo');
    await until('it is printed', () => ours().contains('hello'));
    await hold();
    expect(other.sharesOf(call.channel, me.id), isEmpty);

    await tap(find.text('Show it to the call'));
    await tap(find.text('Show this'));
    await until('it is live', () => own.phase == OwnTerminalPhase.live);
    await until(
      'the other hears of it',
      () => other.sharesOf(call.channel, me.id).isNotEmpty,
    );
    other.terminals.watch(call.channel, me.id);
    await until('the other sees it', () => other.sees.contains('hello'));
    await type('echo it still ty""pes');
    await until('and more', () => other.sees.contains('it still types'));
    await hold();

    await tap(find.text('Pause'));
    await type('echo SEC""RET; clear');
    await until(
      'the other sees the pause',
      () => other.terminals.watched.single.terminal.isPaused,
    );
    await until('it is over', () => ours().startsWith('ready>'));
    await hold();
    await tap(find.text('Stop'));
    await until(
      'the other is told',
      () => other.terminals.watched.single.isEnded,
    );
    expect('${other.read}', isNot(contains('SECRET')));
    expect('${other.read}', isNot(contains('HIDDEN')));
    await type('exit');
    await until('it has ended', () => own.phase == OwnTerminalPhase.ended);

    // Now the other's.
    await other.open();
    await other.show();
    other.run('echo from the oth""er');
    await tap(find.byTooltip(RegExp(r"^Watch .* terminal$")));
    await until(
      'we see it',
      () =>
          terminals.watched.isNotEmpty &&
          TerminalPerson.textOf(terminals.watched.single.terminal.screen)
              .contains('from the other'),
    );
    await hold();
  });
}
