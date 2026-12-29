// The preview of one's own share, on the app's own screens, with a real server and real
// pictures. The README says how to run it.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show VideoTrackRenderer;
import 'package:null9/api/http_null9_api.dart';
import 'package:null9/api/live_updates.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/share_preview.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/stream_windows/window_system.dart';
import 'package:null9/updates/update_checks.dart';

import '../test/fake_releases.dart';
import '../test/fake_session_store.dart';
import '../test/fake_settings_store.dart';
import '../test/fake_voice.dart';
import 'test_server.dart';
import 'watch_person.dart' show cardFor, sharePart;

void main() {
  // As in stream_windows_test.dart: the real mouse can be over a window that just opens.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized()
          .shouldPropagateDevicePointerEvents =
      true;

  for (final onCard in [false, true]) {
    final from = onCard ? 'the share part' : 'the app';
    testWidgets('people see what they share, from $from', (tester) async {
      Future<void> until(String what, bool Function() isTrue) async {
        final deadline = DateTime.now().add(const Duration(seconds: 25));
        while (!isTrue()) {
          if (DateTime.now().isAfter(deadline)) {
            fail('Timed out waiting until $what.');
          }
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      /// Time to look, or to take a picture of the screen.
      Future<void> hold() async {
        final seconds = int.parse(
          Platform.environment['NULL9_TEST_HOLD'] ?? '0',
        );
        final end = DateTime.now().add(Duration(seconds: seconds));
        await until('it is seen', () => DateTime.now().isAfter(end));
      }

      Future<void> tap(Finder finder) async {
        await until('$finder is there', () => finder.evaluate().isNotEmpty);
        await tester.tap(finder.first);
        await tester.pump(const Duration(milliseconds: 300));
      }

      final settings = Settings(FakeSettingsStore());
      final calls = onCard
          ? LiveKitCallService(
              sharePart: cardFor(600),
              shareSupport: const ShareSupport(
                screens: true,
                windows: true,
                encodesOnCard: true,
              ),
            )
          : LiveKitCallService();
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
      addTearDown(() async {
        await calls.leave();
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
        () => app.session?.server?.channels.isNotEmpty ?? false,
      );
      final session = app.session!;
      final channel = session.server!.channels.firstWhere(
        (one) => one.id == call.channel,
      );

      /// Whether pictures arrive, and not only an empty place for them.
      bool hasPicture() => onCard
          ? tester
                    .widgetList<RawImage>(
                      find.descendant(
                        of: find.byType(PartPreview),
                        matching: find.byType(RawImage),
                      ),
                    )
                    .firstOrNull
                    ?.image !=
                null
          : find
                .descendant(
                  of: find.byType(VideoTrackRenderer),
                  matching: find.byType(Texture),
                )
                .evaluate()
                .isNotEmpty;

      // A stream, which nobody watches.
      final source = (await calls.shareSources()).first;
      await session.startStream(
        channel,
        title: 'Hills',
        source: source,
        frameRate: 30,
      );
      await until(
        'the stream is on',
        () => calls.streaming.state.value.phase == StreamPhase.live,
      );
      await tap(find.text('Show preview'));
      await until('there is a picture', hasPicture);
      await hold();
      await tap(find.byTooltip('Open the preview in its own window'));
      await until(
        'it has its own window',
        () => find.byTooltip('Close the preview window').evaluate().isNotEmpty,
      );
      await until('the window has a picture', hasPicture);
      await hold();
      await calls.streaming.stop();
      await until('the preview is gone', () => !hasPicture());

      // A share in a call. The choice is remembered.
      await session.joinCall(channel);
      await until(
        'they are in the call',
        () => calls.state.value.phase == CallPhase.inCall,
      );
      await calls.startShare(source, frameRate: 30);
      await until('there is a picture again', hasPicture);
      await hold();
      await tap(find.byTooltip('Hide preview'));
      await until('it is hidden', () => !hasPicture());
      expect(calls.state.value.shares, hasLength(1));
      await tap(find.text('Show preview'));
      await until('it comes back', hasPicture);
      await calls.stopShare();
      await until('it goes with the share', () => !hasPicture());
    }, skip: onCard && sharePart == null);
  }
}
