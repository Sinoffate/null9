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
import 'player_ask_test.dart' show notice, spotNotice;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeNull9Api api;
  late FakeLive live, quiet;
  late FakeNotices system;
  late Settings device;
  late FakeCallService calls;
  late AppNotifications notifications;
  var isInFront = true;

  setUp(() {
    isInFront = true;
    api = FakeNull9Api();
    live = FakeLive();
    quiet = FakeLive();
    system = FakeNotices();
    calls = FakeCallService();
    device = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> start({FakePhone? phone}) async {
    final app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse('voice.example.org'),
          'token',
          api.account,
        ),
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: device,
    );
    notifications = AppNotifications(
      app: app,
      device: device,
      system: system,
      phone: phone,
      connectQuiet: (_, _, {required withStreams}) => quiet.connect(),
      isInFront: () => isInFront,
    );
    addTearDown(() {
      notifications.dispose();
      app.dispose();
    });
    await app.start();
    await pumpEventQueue();
    if (phone == null) {
      live.ready({'s1': 100});
      await pumpEventQueue();
    }
  }

  Future<void> hear(Json notice) async {
    final type = notice.containsKey('spot_id')
        ? 'spot_notice'
        : 'players_notice';
    live.push({'type': type, ...notice});
    await pumpEventQueue();
  }

  List<String> cards() => [
    for (final one in notifications.games.cards.value) one.id,
  ];

  test('is a card in Null9 while that is in front, once', () async {
    await start();
    await hear(notice());
    await hear(spotNotice());
    expect(cards(), ['n1', 'n2']);
    expect(system.visible, isEmpty);
    notifications.games.closeCard(notifications.games.cards.value.first);
    await hear(notice());
    expect(cards(), ['n2']);
  });

  test('is a notification otherwise, and its button joins', () async {
    isInFront = false;
    await start();
    await hear(notice());
    expect(cards(), isEmpty);
    final shown = system.visible.values.single;
    expect(shown.title, 'Deep Rock starts');
    expect(shown.lockedTitle, 'News about a game');
    expect([for (final one in shown.actions) one.label], ['Join', 'Not now']);
    system.press(system.visible.keys.single, 'act');
    final opened = await notifications.openedGames.first;
    expect((opened.notice.id, opened.acts), ('n1', true));
    expect(system.visible, isEmpty);
  });

  test(
    'a press beside the buttons only shows it, and Not now nothing',
    () async {
      isInFront = false;
      await start();
      final opened = <OpenedGame>[];
      final listening = notifications.openedGames.listen(opened.add);
      addTearDown(listening.cancel);
      await hear(notice());
      system.click(system.visible.keys.single);
      await pumpEventQueue();
      expect(opened.single.acts, isFalse);
      await hear(spotNotice());
      expect(
        [for (final one in system.visible.values.single.actions) one.label],
        ['Take it', 'Not now'],
      );
      system.press(system.visible.keys.single, 'not-now');
      await pumpEventQueue();
      expect(system.visible, isEmpty);
      expect(opened, hasLength(1));
    },
  );

  test('newer news takes the place of older', () async {
    isInFront = false;
    await start();
    await hear(notice({'kind': 'time'}));
    await hear(notice({'id': 'n3', 'kind': 'started'}));
    expect(system.visible.values.single.title, 'Deep Rock starts');
  });

  test('do not disturb keeps it away', () async {
    api.notifications = const NotificationSettings(doNotDisturb: true);
    await start();
    await hear(notice());
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
  });

  test('waits while others see the screen', () async {
    await start();
    await hear(notice());
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    await pumpEventQueue();
    expect(cards(), isEmpty);
    await hear(spotNotice());
    expect(cards(), isEmpty);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await pumpEventQueue();
    expect(cards(), ['n1', 'n2']);
  });

  test('is not there without the switch', () async {
    device.triesLater = false;
    await start();
    await hear(notice());
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
  });

  test('goes when its message is deleted, and with its channel', () async {
    await start();
    await hear(notice());
    live.event(
      'message_updated',
      101,
      message: Message(
        id: 'm1',
        channelId: 'netcode',
        seq: 5,
        authorId: 'tess',
        authorName: 'Tess',
        body: '',
        nonce: 'n',
        createdAt: DateTime.now(),
        isDeleted: true,
      ),
    );
    await pumpEventQueue();
    expect(cards(), isEmpty);
    await hear(spotNotice());
    live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': 102,
      'kind': 'channel_deleted',
      'channel_id': 'netcode',
    });
    api.serverList = [api.serverList.first.withChannels(const [])];
    await pumpEventQueue();
    expect(cards(), isEmpty);
  });

  test('a phone hears it over its quiet connection, and opens Null9', () async {
    isInFront = false;
    device.setChoice('phone_notifications', true);
    await start(phone: FakePhone());
    await pumpEventQueue();
    await pumpEventQueue();
    quiet.push({
      'type': 'notices',
      'notices': <Json>[],
      'players': [notice()],
      'spots': [spotNotice()],
    });
    await pumpEventQueue();
    expect(
      {for (final one in system.visible.values) one.title},
      {'Deep Rock starts', 'Driller is open'},
    );
    for (final one in system.visible.values) {
      expect([for (final a in one.actions) a.label], ['Open', 'Not now']);
    }
    // What is gone on the server goes here too.
    quiet.push({'type': 'notices', 'notices': <Json>[]});
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });
}
