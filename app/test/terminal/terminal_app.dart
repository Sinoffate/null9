import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/terminal/terminals.dart';
import 'package:null9/updates/update_checks.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import '../stream_windows/fake_windows.dart';
import 'fake_terminal.dart';

/// The whole app, in a call with Tess.
class TerminalApp {
  TerminalApp(this.tester) : system = FakeWindows(tester);

  final WidgetTester tester;
  final live = FakeLive();
  final program = FakeTerminalProgram();
  final calls = FakeCallService();
  final FakeWindows system;

  /// What went to the clipboard, and what is on it.
  final clipboard = <MethodCall>[];
  String? pasted;

  Terminals get terminals => calls.watching.terminals;

  /// A second server, where Tess has another name.
  static const otherServer = 's2';

  late final AppModel model;

  Future<void> open({
    bool isOn = true,
    bool hasProgram = true,
    Size size = const Size(1440, 900),
    String? interface,
  }) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method.startsWith('Clipboard')) clipboard.add(call);
        return call.method == 'Clipboard.getData' ? {'text': pasted} : null;
      },
    );
    calls.watching.terminalProgram = hasProgram ? program : null;
    final api = FakeNull9Api()
      ..memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'tess', username: 'tess.l', displayName: 'Tess'),
      ]
      ..membersOn[otherServer] = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'tess', username: 'tess.l', displayName: 'Raid lead'),
      ];
    api.serverList = [
      ...api.serverList,
      ServerDetails(id: otherServer, name: 'Friday raids', seq: api.seq),
    ];
    final server = ServerAddress.parse('voice.example.org');
    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = isOn
      ..interface = interface;
    final app = model = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(server, 'token', api.account),
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
    );
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: FakeNotices(),
    );
    addTearDown(notifications.dispose);
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
        notifications: notifications,
        streamWindows: StreamWindows(hasProgram ? system : null),
      ),
    );
    await app.start();
    await tester.pumpAndSettle();
    live.ready({'s1': 100});
    await tester.pumpAndSettle();
    addTearDown(app.dispose);
    await tester.tap(find.text('Workshop').first);
    await tester.pumpAndSettle();
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      people: [FakeCallService.me],
    );
    await present();
  }

  /// Says who is in the call, and what Tess shows there.
  Future<void> present({List<String> terminals = const []}) async {
    calls.watching.terminalHost
      ..callChannelId = 'workshop'
      ..terminals['tess'] = terminals;
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess'],
      'calls': {
        'workshop': {
          'ann': <String, Object?>{},
          'tess': <String, Object?>{'terminals': terminals},
        },
      },
    });
    this.terminals.sharesChanged();
    await tester.pumpAndSettle();
  }

  /// The system changes a part of the text that it has, as when someone types.
  Future<void> change(
    String old,
    (int, int) range,
    String text, {
    (int, int) composing = (-1, -1),
  }) async {
    final end = range.$1 < 0 ? old.length : range.$1 + text.length;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      SystemChannels.textInput.codec.encodeMethodCall(
        MethodCall('TextInputClient.updateEditingStateWithDeltas', [
          -1,
          {
            'deltas': [
              {
                'oldText': old,
                'deltaText': text,
                'deltaStart': range.$1,
                'deltaEnd': range.$2,
                'selectionBase': end,
                'selectionExtent': end,
                'selectionAffinity': 'TextAffinity.downstream',
                'selectionIsDirectional': false,
                'composingBase': composing.$1,
                'composingExtent': composing.$2,
              },
            ],
          },
        ]),
      ),
      (_) {},
    );
    await tester.pump();
  }

  Future<void> press(String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  /// Some frames. Pictures come on and on, so it never gets quiet.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close() async {
    terminals.reset();
    program.end();
    await tester.pumpAndSettle(const Duration(seconds: 1));
  }
}
