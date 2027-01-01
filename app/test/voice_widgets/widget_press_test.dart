import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/voice_widgets/voice_widgets.dart';
import 'package:null9/voice_widgets/widget_system.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import '../notifications/fake_phone.dart';
import 'fake_widgets.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeWidgets system;
  late AppModel app;
  late Settings settings;

  Future<void> open(WidgetTester tester, {bool isSignedIn = true}) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = FakeNull9Api()
      ..token = 'token'
      ..addLounge();
    live = FakeLive();
    system = FakeWidgets();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    app = AppModel(
      store: FakeSessionStore()
        ..saved = isSignedIn
            ? SavedSession(
                ServerAddress.parse('voice.example.org'),
                'token',
                api.account,
              )
            : null,
      settings: settings,
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
    );
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: FakeNotices(),
      phone: FakePhone(),
    );
    final widgets = VoiceWidgets(
      app: app,
      settings: settings,
      phone: notifications.phone!,
      system: system,
    );
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
        notifications: notifications,
        voiceWidgets: widgets,
      ),
    );
    addTearDown(app.dispose);
    addTearDown(notifications.dispose);
    addTearDown(widgets.dispose);
  }

  Future<void> start(WidgetTester tester) async {
    await app.start();
    await tester.pumpAndSettle();
  }

  Future<void> ready(WidgetTester tester) async {
    live.ready({'s1': 100});
    await tester.pumpAndSettle();
  }

  const lounge = JoinFromWidget(serverId: 's1', channelId: 'lounge');

  testWidgets('a press joins once the app is connected', (tester) async {
    await open(tester);
    system.listener.onPress(lounge);
    await start(tester);
    expect(app.session!.callChannel, isNull);
    await ready(tester);
    expect(app.session!.callChannel?.id, 'lounge');
    expect(app.session!.channel?.id, 'lounge');
  });

  testWidgets('a press on a channel that is gone joins nothing', (
    tester,
  ) async {
    await open(tester);
    await start(tester);
    await ready(tester);
    system.listener.onPress(
      const JoinFromWidget(serverId: 's1', channelId: 'staff'),
    );
    system.listener.onPress(
      const JoinFromWidget(serverId: 'gone', channelId: 'lounge'),
    );
    await tester.pumpAndSettle();
    expect(app.session!.callChannel, isNull);
  });

  testWidgets('a press opens the page that keeps it up to date', (
    tester,
  ) async {
    await open(tester);
    await start(tester);
    await ready(tester);
    system.listener.onPress(const OpenNotifications());
    await tester.pumpAndSettle();
    expect(find.text('Notifications on this phone'), findsOneWidget);
    final numbers = find.text('Show numbers on your home screen, not names');
    await tester.scrollUntilVisible(
      numbers,
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(numbers);
    await tester.pumpAndSettle();
    expect(VoiceWidgets.showsNumbersIn(settings), isTrue);

    settings.triesLater = false;
    await tester.pumpAndSettle();
    expect(numbers, findsNothing);
  });

  test('speaks with Android', () async {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    const channel = MethodChannel('null9/widgets');
    final asked = <(String, Object?)>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      asked.add((call.method, call.arguments));
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final heard = _Heard();
    final system = AndroidWidgets();
    await system.start(heard);
    await system.offer(true);
    await system.show({'calls': <String, Object?>{}});
    expect(
      [for (final (method, _) in asked) method],
      ['start', 'offer', 'show'],
    );
    expect(asked[1].$2, isTrue);
    expect(asked[2].$2, {'calls': isEmpty});

    Future<Object?> tell(String method, Object? arguments) async {
      final answer = await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        (_) {},
      );
      return channel.codec.decodeEnvelope(answer!);
    }

    await tell('placed', [
      {
        'id': 7,
        'server': 's1',
        'channels': ['a', 'b'],
      },
    ]);
    await tell('inUse', true);
    await tell('choosing', true);
    await tell('numbers', true);
    await tell('join', ['s1', 'a']);
    await tell('openNotifications', null);
    expect(heard.all, [
      'placed 7 s1 [a, b]',
      'in use true',
      'choosing true',
      'numbers true',
      'join s1 a',
      'notifications',
    ]);
    expect(await tell('choices', null), {'servers': isEmpty});
  });
}

class _Heard implements WidgetListener {
  final all = <String>[];

  @override
  void onPlaced(List<PlacedWidget> widgets) => all.addAll([
    for (final one in widgets)
      'placed ${one.id} ${one.serverId} ${one.channelIds}',
  ]);

  @override
  void onInUse(bool isInUse) => all.add('in use $isInUse');

  @override
  void onChoosing(bool isChoosing) => all.add('choosing $isChoosing');

  @override
  Future<Json> onChoices() async => {'servers': const <Json>[]};

  @override
  void onShowsNumbers(bool showsNumbers) => all.add('numbers $showsNumbers');

  @override
  void onPress(WidgetPress press) => all.add(switch (press) {
    JoinFromWidget(:final serverId, :final channelId) =>
      'join $serverId $channelId',
    OpenNotifications() => 'notifications',
  });
}
