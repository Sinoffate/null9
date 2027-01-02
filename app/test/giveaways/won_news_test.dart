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
import 'giveaway_app.dart' show game, gives;

/// A winner hears that they won something, and never what.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeNull9Api api;
  late FakeLive live;
  late FakeLive quiet;
  late FakeNotices system;
  late FakeCallService calls;
  late Settings device;
  late AppNotifications notifications;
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
    final app = AppModel(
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
    addTearDown(() {
      notifications.dispose();
      app.dispose();
    });
    await app.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  }

  Future<String> win() async {
    final card = api.giveaways.post(benId, gives(), channelId: 'releases');
    live.push({
      'type': 'giveaway_won',
      'server_id': 's1',
      'channel_id': 'releases',
      'message_id': card.id,
    });
    await pumpEventQueue();
    return card.id;
  }

  int cards() => notifications.wonNews!.cards.length;

  test('a notification names neither the game nor a key', () async {
    await start();
    final id = await win();
    final notice = system.visible.values.single;
    expect(notice.title, 'You won something in releases');
    expect(notice.body, 'Open Null9 to see it');
    expect(notice.lockedTitle, 'You won something');
    expect('$notice ${notice.title} ${notice.body}', isNot(contains(game)));
    final clicked = <String>[];
    notifications.openedWins.listen((won) => clicked.add(won.messageId));
    system.click(system.visible.keys.single);
    await pumpEventQueue();
    expect(clicked, [id]);
    notifications.wonNews!.opened(id);
    await pumpEventQueue();
    expect(system.visible, isEmpty);
    expect(cards(), 0);
    expect(api.log, contains('seen $id false'));
  });

  test('another device that showed it takes it away here', () async {
    await start();
    final id = await win();
    live.push({'type': 'giveaway_over', 'message_id': id});
    await pumpEventQueue();
    expect(system.visible, isEmpty);
    expect(cards(), 0);
  });

  test('someone who looks at Null9 gets only the card, once', () async {
    isInFront = true;
    await start();
    await win();
    expect(system.visible, isEmpty);
    expect(cards(), 1);
  });

  test('do not disturb keeps the notification away, not the card', () async {
    api.notifications = const NotificationSettings(doNotDisturb: true);
    await start();
    await win();
    expect(system.visible, isEmpty);
    expect(cards(), 1);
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
    await win();
    expect(system.visible, isEmpty);
    expect(cards(), 0);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await pumpEventQueue();
    expect(cards(), 1);
  });

  test('nothing is told without the switch', () async {
    device.triesLater = false;
    await start();
    await win();
    expect(system.visible, isEmpty);
    expect(cards(), 0);
  });

  group('a phone in the background', () {
    Future<void> show(List<Json> won) async {
      quiet.push({'notices': <Json>[], if (won.isNotEmpty) 'won': won});
      await pumpEventQueue();
    }

    const won = {
      'message_id': 'm1',
      'server_id': 's1',
      'server_name': 'Home',
      'channel_id': 'releases',
      'channel_name': 'releases',
    };

    setUp(() async {
      binding
        ..resetInternalState()
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await start(phone: FakePhone());
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await pumpEventQueue();
    });

    test('shows what the server sends, until it is known', () async {
      await show([won]);
      expect(
        system.visible.values.single.title,
        'You won something in releases',
      );
      await show([won]);
      expect(system.visible, hasLength(1));
      await show([]);
      expect(system.visible, isEmpty);
    });

    test('stays quiet without the switch', () async {
      device.triesLater = false;
      await show([won]);
      expect(system.visible, isEmpty);
    });
  });
}
