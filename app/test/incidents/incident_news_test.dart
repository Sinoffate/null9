import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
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
import '../permissions/open_app.dart';
import 'fake_incident_api.dart';
import 'incident_server.dart';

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
    api = FakeNull9Api()
      ..token = 'token'
      ..memberList = people
      ..serverList = [incidentServer()];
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

  var seq = 2000;

  Future<FakeIncident> breaks({bool tells = true}) async {
    final one = api.incidents.add('Minecraft is down', isNew: true);
    if (tells) {
      live.event('channels_changed', seq++);
      live.push({
        'type': 'incident_opened',
        'server_id': 's1',
        'channel_id': one.channelId,
        'incident_id': one.id,
      });
      await pumpEventQueue();
    }
    return one;
  }

  List<String> cards() => [
    for (final one in notifications.incidentNews!.cards) one.line,
  ];

  test('someone who looks at another app gets a notification', () async {
    await start();
    await breaks();
    final notice = system.visible.values.single;
    expect(notice.title, 'Minecraft is down · nullHybrid');
    expect(notice.body, 'Mako asks for help.');
    expect(notice.isPrivate, isTrue);
    expect(notice.lockedTitle, 'Something broke on nullHybrid');
    expect(cards(), ['Minecraft is down']);
    final clicked = <String>[];
    notifications.openedIncidents.listen((one) => clicked.add(one.id));
    system.click(system.visible.keys.single);
    await pumpEventQueue();
    expect(clicked, ['i1']);
  });

  test(
    'a phone that shows words while locked shows the server at most',
    () async {
      await start();
      await breaks();
      expect(system.visible.values.single.lockedBody, isNot(contains('Mako')));
      expect(
        system.visible.values.single.lockedBody,
        isNot(contains('Minecraft')),
      );
    },
  );

  test('someone who looks at Null9 gets only the card', () async {
    isInFront = true;
    await start();
    await breaks();
    expect(system.visible, isEmpty);
    expect(cards(), ['Minecraft is down']);
  });

  test('the text stays out where the person wants that', () async {
    await start();
    notifications.store.setHideText(true);
    await breaks();
    final notice = system.visible.values.single;
    expect(notice.title, 'Something broke on nullHybrid');
    expect(notice.body, 'Open Null9 to see it.');
  });

  test('it is told once, also after a restart', () async {
    await breaks(tells: false);
    await start();
    expect(cards(), ['Minecraft is down']);
    notifications.incidentNews!.later();
    await pumpEventQueue();
    expect(system.visible, isEmpty);
    live = FakeLive();
    await start();
    expect(cards(), isEmpty);
  });

  test('a refusal is not asked about again and again', () async {
    await start();
    api.failures['incident i1'] = const ApiException(
      ApiProblem.forbidden,
      'No.',
    );
    await breaks();
    for (var i = 0; i < 3; i++) {
      notifications.incidentNews!.look();
      await pumpEventQueue();
    }
    expect(api.log.where((line) => line == 'incident i1'), hasLength(1));
    expect(cards(), isEmpty);
  });

  test('another device saw it, or it is over', () async {
    await start();
    final one = await breaks();
    one.isNew = false;
    api.incidents.tellChannels();
    live.push({'type': 'incident_seen', 'incident_id': one.id});
    await pumpEventQueue();
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
  });

  test('do not disturb and a quiet server hold it back', () async {
    api.notifications = const NotificationSettings(doNotDisturb: true);
    await start();
    await breaks();
    expect(cards(), isEmpty);
    api.notifications = const NotificationSettings(
      servers: {'s1': NotifyLevel.nothing},
    );
    live.push({'type': 'notifications_changed'});
    await pumpEventQueue();
    expect(cards(), isEmpty);
    api.notifications = const NotificationSettings(
      servers: {'s1': NotifyLevel.mentions},
    );
    live.push({'type': 'notifications_changed'});
    await pumpEventQueue();
    expect(cards(), ['Minecraft is down']);
  });

  void share({required bool isOn}) => calls.state.value = CallState(
    phase: CallPhase.inCall,
    shares: [
      if (isOn)
        const CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
    ],
  );

  test('nothing pops up while others see the screen', () async {
    await start();
    share(isOn: true);
    await pumpEventQueue();
    await breaks();
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
    share(isOn: false);
    await pumpEventQueue();
    expect(cards(), ['Minecraft is down']);
  });

  test('what stands on the screen goes when others see it', () async {
    await start();
    await breaks();
    share(isOn: true);
    await pumpEventQueue();
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
  });

  test('streamer mode that holds nothing back names only the server', () async {
    device.setChoice('streamer.holds_notices', false);
    await start();
    share(isOn: true);
    await pumpEventQueue();
    await breaks();
    final notice = system.visible.values.single;
    expect(notice.title, 'Something broke on nullHybrid');
    expect(notice.body, 'Open Null9 to see it.');
  });

  test('nothing is told without the switch', () async {
    device.triesLater = false;
    await start();
    await breaks();
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
  });

  group('a phone in the background', () {
    Json quietly(String id) => {
      'incident_id': id,
      'server_id': 's1',
      'server_name': 'Home',
      'channel_id': 'text-i1',
      'line': 'Minecraft is down',
      'opened_by_name': 'Mako',
    };

    Future<void> show(List<Json> incidents) async {
      quiet.push({
        'notices': <Json>[],
        if (incidents.isNotEmpty) 'incidents': incidents,
      });
      await pumpEventQueue();
    }

    setUp(() async {
      binding
        ..resetInternalState()
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // The other tests draw, which a hidden app does not.
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      await start(phone: FakePhone());
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await pumpEventQueue();
    });

    test('shows what the server sends, and nothing twice', () async {
      await show([quietly('a')]);
      final notice = system.visible.values.single;
      expect(notice.title, 'Minecraft is down · Home');
      expect(notice.lockedTitle, 'Something broke on Home');
      await show([]);
      expect(system.visible, isEmpty);
      await show([quietly('a')]);
      expect(system.visible, isEmpty);
    });

    test('stays quiet without the switch', () async {
      device.triesLater = false;
      await show([quietly('a')]);
      expect(system.visible, isEmpty);
    });
  });

  group('the card', () {
    late OpenApp opened;

    setUp(() => opened = openedWithIncidents());

    Future<void> start(WidgetTester tester) async {
      opened.api.incidents.add('Minecraft is down', isNew: true);
      await opened.open(tester);
      // Another channel is on screen.
      expect(opened.session.channel!.id, isNot('text-i1'));
      expect(find.text('Mako asks for help.'), findsOneWidget);
    }

    testDesktop('leads to the channel', (tester) async {
      await start(tester);
      await tapOn(tester, find.text('Open'));
      expect(opened.session.channel!.id, 'text-i1');
      expect(find.text('Mako asks for help.'), findsNothing);
      expect(opened.api.log, contains('seen incident i1'));
    });

    testDesktop('leads to the call', (tester) async {
      await start(tester);
      await tapOn(tester, find.text('Join voice'));
      expect(opened.session.callChannel?.id, 'voice-i1');
      expect(opened.api.log, contains('seen incident i1'));
    });

    testDesktop('goes until the person looks for it', (tester) async {
      await start(tester);
      await tapOn(tester, find.text('Later'));
      expect(find.text('Mako asks for help.'), findsNothing);
      expect(opened.session.channel!.id, isNot('text-i1'));
      await tapOn(tester, find.text('Minecraft is down').first);
      expect(opened.api.log, contains('seen incident i1'));
    });

    testDesktop('takes no focus', (tester) async {
      await opened.open(tester);
      final focus = FocusManager.instance.primaryFocus;
      opened.api.incidents.add('Minecraft is down', isNew: true);
      opened.live.event('channels_changed', 2000);
      await tester.pumpAndSettle();
      expect(find.text('Mako asks for help.'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, focus);
    });
  });
}
