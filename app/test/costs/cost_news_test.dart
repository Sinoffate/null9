import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import '../notifications/fake_phone.dart';
import 'fake_cost_api.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeNull9Api api;
  late FakeLive live;
  late FakeLive quiet;
  late FakeNotices system;
  late FakeCallService calls;
  late Settings device;
  late AppNotifications notifications;
  late AppModel app;
  late bool isInFront;

  setUp(() {
    api = FakeNull9Api()..token = 'token';
    live = FakeLive();
    quiet = FakeLive();
    system = FakeNotices();
    calls = FakeCallService();
    isInFront = false;
    device = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true
      ..setChoice('phone_notifications', true);
  });

  Future<void> start({FakePhone? phone}) async {
    app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse('voice.example.org'),
          'token',
          api.account,
        ),
      settings: device,
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
    );
    notifications = AppNotifications(
      app: app,
      device: device,
      system: system,
      phone: phone,
      connectQuiet: (_, _, {required withStreams}) => quiet.connect(),
      isInFront: () => isInFront,
    );
    final (mine, model) = (notifications, app);
    addTearDown(() {
      mine.dispose();
      model.dispose();
    });
    await app.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  }

  /// Ben asks Ann to join a list on which something was paid.
  FakeCostList ask([String name = 'Friday evenings']) {
    final list = api.costs.add(
      name,
      channelId: 'releases',
      joined: [benId],
      asked: {'ann': benId},
    );
    api.costs.addCost(list, 'Pizza', 4600, by: benId);
    return list;
  }

  Future<void> tell(FakeCostList list, {bool isAsk = true}) async {
    live.push({
      'type': isAsk ? 'cost_list_asked' : 'costs_changed',
      'server_id': 's1',
      'channel_id': list.channelId,
      'list_id': list.id,
    });
    await pumpEventQueue();
  }

  List<String> cards() => [
    for (final ask in notifications.costNews!.cards) ask.name,
  ];

  test('someone who looks at another app gets a notification', () async {
    await start();
    final list = ask();
    await tell(list);
    final notice = system.visible.values.single;
    expect(
      notice.title,
      'Ben asks you to join a list of shared costs · #releases · nullHybrid',
    );
    expect(notice.body, 'Friday evenings');
    final clicked = <String>[];
    notifications.openedAsks.listen((ask) => clicked.add(ask.id));
    system.click(system.visible.keys.single);
    await pumpEventQueue();
    expect(clicked, [list.id]);

    // The answer takes it away, on any device.
    await api.costs.join(list.id);
    await tell(list, isAsk: false);
    expect(system.visible, isEmpty);
    expect(cards(), isEmpty);
  });

  test('nothing is told of what happens on a list', () async {
    await start();
    final list = api.costs.add('Ours', channelId: 'releases', joined: ['ann']);
    api.costs.addCost(list, 'Pizza', 4600, by: benId, shares: {'ann': 4600});
    await tell(list, isAsk: false);
    expect(system.visible, isEmpty);
    expect(cards(), isEmpty);
  });

  test('someone who looks at Null9 gets only the card', () async {
    isInFront = true;
    await start();
    await tell(ask());
    expect(system.visible, isEmpty);
    expect(cards(), ['Friday evenings']);
    notifications.costNews!.later();
    expect(cards(), isEmpty);

    // Nobody has to tell someone who looks at the lists of that channel.
    app.session!.costs.listed = 'releases';
    await tell(ask('Another'));
    expect(cards(), isEmpty);
  });

  test('the name stays out where the person wants that', () async {
    await start();
    notifications.store.setHideText(true);
    await tell(ask());
    expect(system.visible.values.single.body, 'Open Null9 to see it.');
  });

  test('do not disturb and a quiet channel hold it back', () async {
    api.notifications = const NotificationSettings(doNotDisturb: true);
    await start();
    await tell(ask());
    expect(cards(), isEmpty);
    // It comes once the person can be disturbed again.
    api.notifications = const NotificationSettings();
    live.push({'type': 'notifications_changed'});
    await pumpEventQueue();
    expect(cards(), ['Friday evenings']);
    notifications.costNews!.later();

    api.notifications = const NotificationSettings(
      channels: {'releases': NotifyLevel.nothing},
    );
    live.push({'type': 'notifications_changed'});
    await pumpEventQueue();
    await tell(ask('Quiet'));
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
  });

  test('nothing pops up while others see the screen', () async {
    await start();
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    await pumpEventQueue();
    await tell(ask());
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await pumpEventQueue();
    expect(cards(), ['Friday evenings']);
  });

  test('nothing is asked or told without the switch', () async {
    device.triesLater = false;
    await start();
    await tell(ask());
    expect(cards(), isEmpty);
    expect(api.log, isNot(contains('costs of releases')));
  });

  group('a phone in the background', () {
    const quietly = {
      'list_id': 'a',
      'server_id': 's1',
      'server_name': 'Home',
      'channel_id': 'releases',
      'channel_name': 'releases',
      'asked_by_name': 'Ben',
      'name': 'Friday evenings',
    };

    Future<void> show(List<Json> asks) async {
      quiet.push({'notices': <Json>[], if (asks.isNotEmpty) 'costs': asks});
      await pumpEventQueue();
    }

    setUp(() async {
      binding
        ..resetInternalState()
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await start(phone: FakePhone());
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await pumpEventQueue();
    });

    test('shows what the server sends, and nothing twice', () async {
      await show([quietly]);
      final notice = system.visible.values.single;
      expect(notice.title, contains('Ben asks you to join'));
      expect(notice.body, 'Friday evenings');
      await show([]);
      expect(system.visible, isEmpty);
      await show([quietly]);
      expect(system.visible, isEmpty);
    });

    test('stays quiet without the switch', () async {
      device.triesLater = false;
      await show([quietly]);
      expect(system.visible, isEmpty);
    });
  });
}
