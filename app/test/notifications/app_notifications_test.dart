import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/notifications/server_settings.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../fake_voice.dart';
import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import 'fake_notices.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeNotices system;
  late Settings device;
  late AppModel app;
  late AppNotifications notifications;
  late FakeCallService calls;
  late bool isInFront;

  setUp(() async {
    api = FakeNull9Api();
    live = FakeLive();
    system = FakeNotices();
    calls = FakeCallService();
    isInFront = true;
    device = Settings(FakeSettingsStore());
    final store = FakeSessionStore()
      ..saved = SavedSession(
        ServerAddress.parse('voice.example.org'),
        'token',
        api.account,
      );
    app = AppModel(
      store: store,
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: device,
    );
    notifications = AppNotifications(
      app: app,
      device: device,
      system: system,
      isInFront: () => isInFront,
    );
    addTearDown(() {
      notifications.dispose();
      app.dispose();
    });
    await app.start();
    await pumpEventQueue();
  });

  Future<void> connect() async {
    live.ready({'s1': 100});
    await pumpEventQueue();
  }

  void push(Message message, {String kind = 'message_created'}) => live.push({
    'type': 'event',
    'server_id': 's1',
    'seq': kind == 'message_created' ? message.seq : ++api.seq,
    'kind': kind,
    'message': messageJson(message, createdAt: DateTime.now()),
  });

  Future<Message> arrive(String body, {String? root}) async {
    final message = api.post('releases', body, root: root);
    push(message);
    await pumpEventQueue();
    return message;
  }

  test('messages stay unread while this device shares its screen', () async {
    await connect();
    await arrive('<@ann> before');
    expect(system.visible, hasLength(1));
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    await pumpEventQueue();
    expect(system.visible, isEmpty);
    await arrive('<@ann> meanwhile');
    expect(system.visible, isEmpty);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await arrive('<@ann> after');
    expect(system.visible.values.single.body, contains('after'));
  });

  group('a call that the app ended', () {
    Future<void> join() async {
      await connect();
      final session = app.session!;
      await session.joinCall(
        session.server!.channels.firstWhere((one) => one.id == 'workshop'),
      );
    }

    Future<void> end(CallTrouble? trouble) async {
      calls.state.value = CallState(notice: 'Over.', trouble: trouble);
      await pumpEventQueue();
    }

    test('is told to someone who looks at another app', () async {
      await join();
      isInFront = false;
      await end(CallTrouble.encryption);
      final notice = system.visible.values.single;
      expect(notice.title, 'Null9 took you out of the call');
      expect('${notice.title} ${notice.body}', isNot(contains('Workshop')));
      app.session!.dismissCallNotice();
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });

    test('is not told to someone who sees it, or for other reasons', () async {
      await join();
      await end(CallTrouble.brokenRule);
      expect(system.visible, isEmpty);
      await join();
      isInFront = false;
      await end(null);
      expect(system.visible, isEmpty);
    });
  });

  test(
    'someone who has to be let in to a share is told of without a name',
    () async {
      const device = ShareDevice(
        identity: '$benId:1',
        deviceKey: 'key',
        name: 'Ben',
        trust: DeviceTrust.otherDevice,
      );
      Future<void> ask(List<ShareDevice> questions) async {
        calls.watching.state.value = WatchState(
          own: OwnShareState(channelId: 'workshop', questions: questions),
        );
        await pumpEventQueue();
      }

      await connect();
      await ask([device]);
      // The question is on screen.
      expect(system.visible, isEmpty);
      await ask([]);
      isInFront = false;
      await ask([device]);
      final notice = system.visible.values.single;
      expect(notice.title, 'Someone wants to watch your screen');
      expect('${notice.title} ${notice.body}', isNot(contains('Ben')));
      await ask([]);
      expect(system.visible, isEmpty);
    },
  );

  test('a mention is shown with names, and cleared once it is read', () async {
    await connect();
    await arrive('nothing special');
    expect(system.visible, isEmpty);
    final message = await arrive('look, <@ann> and <@$benId>');
    final notice = system.visible.values.single;
    expect(notice.title, 'Ben · #releases · nullHybrid');
    expect(notice.body, 'look, @Ann and @Ben');
    live.push({
      'type': 'channel_read',
      'channel_id': 'releases',
      'seq': message.seq,
    });
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test('a click hands over the message', () async {
    await connect();
    final opened = <String>[];
    notifications.opened.listen((message) => opened.add(message.id));
    final message = await arrive('<@ann>');
    system.click(system.visible.keys.single);
    await pumpEventQueue();
    expect(opened, [message.id]);
  });

  test('deleting it, or losing the channel, clears it', () async {
    await connect();
    final message = await arrive('<@ann>');
    await api.delete(message.id);
    push(
      api.posted.firstWhere((m) => m.id == message.id),
      kind: 'message_updated',
    );
    await pumpEventQueue();
    expect(system.visible, isEmpty);

    await arrive('<@ann>');
    expect(system.visible, isNotEmpty);
    live.push({'type': 'removed', 'server_id': 's1'});
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test('ending the session from another device clears it', () async {
    await connect();
    await arrive('<@ann>');
    live.drop(4001);
    await pumpEventQueue();
    expect(app.session, isNull);
    expect(system.visible, isEmpty);
    expect(notifications.store.isLoaded.value, isFalse);
  });

  group('a poke', () {
    late List<String> window;
    setUp(() {
      window = [];
      const channel = MethodChannel('null9/window');
      final messenger =
          TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
            ..setMockMethodCallHandler(channel, (call) async {
              window.add(call.method);
              return null;
            });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    Future<void> hear(String message) async {
      live.push({
        'type': 'poke',
        'server_id': 's1',
        'user_id': 'bob',
        'user_name': 'Bob',
        'username': 'bob',
        'message': message,
      });
      await pumpEventQueue();
    }

    test('flashes the window of an app that is not in front', () async {
      await connect();
      await hear('in front');
      expect(window, isEmpty);
      expect(system.visible, isEmpty);
      isInFront = false;
      await hear('Raid time');
      expect(window, ['flash']);
      expect(system.visible.values.single.title, 'Bob poked you');
      expect(system.visible.values.single.body, 'Raid time');
      notifications.pokesSeen();
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });

    test('tells of a badge while the app is not in front', () async {
      await connect();
      await notifications.badgeOffered('Bob gave you a badge on crew');
      expect(system.visible, isEmpty);
      isInFront = false;
      await notifications.badgeOffered('Bob gave you a badge on crew');
      await pumpEventQueue();
      expect(
        system.visible.values.single.title,
        'Bob gave you a badge on crew',
      );
      expect(system.visible.values.single.body, 'Open Null9 to answer.');
      notifications.badgeSeen();
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });

    test('tells of no badge during do not disturb', () async {
      api.notifications = const NotificationSettings(doNotDisturb: true);
      isInFront = false;
      await connect();
      await notifications.badgeOffered('Bob gave you a badge on crew');
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });

    test('does neither during do not disturb', () async {
      api.notifications = const NotificationSettings(doNotDisturb: true);
      isInFront = false;
      await connect();
      await hear('Raid time');
      expect(window, isEmpty);
      expect(system.visible, isEmpty);
    });

    test('does neither in streamer mode, which also clears it', () async {
      isInFront = false;
      await connect();
      await hear('before');
      expect(system.visible, isNotEmpty);
      StreamerMode.setUse(device, StreamerModeUse.always);
      await pumpEventQueue();
      expect(system.visible, isEmpty);
      window.clear();
      await hear('during');
      expect(window, isEmpty);
      expect(system.visible, isEmpty);
    });

    test('hides its message with the text of other notifications', () async {
      await connect();
      await notifications.store.setHideText(true);
      isInFront = false;
      await hear('secret');
      expect(system.visible.values.single.body, 'Open Null9 to answer.');
    });
  });

  group('settings', () {
    test('nothing is shown before they are known', () async {
      api
        ..notifications = const NotificationSettings(doNotDisturb: true)
        ..holdNotifications = Completer();
      await connect();
      await arrive('<@ann>');
      expect(system.visible, isEmpty);
      api.holdNotifications!.complete();
      await pumpEventQueue();
      expect(notifications.store.settings.value.doNotDisturb, isTrue);
      expect(system.visible, isEmpty);
    });

    test('what waited for them is shown, unless it was deleted', () async {
      api.holdNotifications = Completer();
      await connect();
      final gone = await arrive('<@ann> gone');
      await arrive('<@ann> kept', root: gone.id);
      await api.delete(gone.id);
      push(
        api.posted.firstWhere((m) => m.id == gone.id),
        kind: 'message_updated',
      );
      await pumpEventQueue();
      expect(system.visible, isEmpty);
      api.holdNotifications!.complete();
      await pumpEventQueue();
      expect(system.visible.values.single.body, '@Ann kept');
    });

    test('a change on another device counts here', () async {
      await connect();
      api.notifications = const NotificationSettings(
        servers: {'s1': NotifyLevel.all},
      );
      live.push({'type': 'notifications_changed'});
      await pumpEventQueue();
      await arrive('hello');
      expect(system.visible, hasLength(1));
    });

    test('a change here is saved, and not undone by an older answer', () async {
      await connect();
      api.holdNotifications = Completer();
      live.push({'type': 'notifications_changed'});
      await pumpEventQueue();
      await notifications.store.setServer('s1', NotifyLevel.nothing);
      await notifications.store.setChannel('releases', NotifyLevel.all);
      await notifications.store.setChannel('releases', null);
      await notifications.store.setDoNotDisturb(true);
      api.holdNotifications!.complete();
      await pumpEventQueue();
      final settings = notifications.store.settings.value;
      expect(settings.servers, {'s1': NotifyLevel.nothing});
      expect(settings.channels, isEmpty);
      expect(settings.doNotDisturb, isTrue);
    });

    test('a failed save leaves them as they were', () async {
      await connect();
      api.failure = ApiException.offline;
      await expectLater(
        notifications.store.setDoNotDisturb(true),
        throwsA(isA<ApiException>()),
      );
      expect(notifications.store.settings.value.doNotDisturb, isFalse);
    });

    test('hiding the text stays on this device', () async {
      await connect();
      await notifications.store.setHideText(true);
      expect(device.choice<bool>('hide_notification_text'), isTrue);
      live.push({'type': 'notifications_changed'});
      await pumpEventQueue();
      await arrive('<@ann> secret');
      expect(system.visible.values.single.body, isNot(contains('secret')));
      final next = AppNotifications(app: app, device: device);
      addTearDown(next.dispose);
      expect(next.store.settings.value.hideText, isTrue);
      expect(next.working, isNull);
    });

    testWidgets('are asked for again after a failure', (tester) async {
      final store = ServerNotificationSettings(device)..use(api);
      api.failure = ApiException.offline;
      await store.load();
      expect(store.isLoaded.value, isFalse);
      api.failure = null;
      await tester.pump(const Duration(seconds: 10));
      expect(store.isLoaded.value, isTrue);
    });
  });
}
