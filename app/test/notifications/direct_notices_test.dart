import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart' show Json;
import 'package:null9/api/server_address.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../direct/fake_direct.dart';
import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import 'fake_notices.dart';
import 'fake_phone.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeNull9Api api;
  late FakeLive live;
  late FakeLive quiet;
  late FakeNotices system;
  late FakeDirect direct;
  late FakeChat chat;
  late Settings device;
  late AppModel app;
  late AppNotifications notifications;

  setUp(() {
    api = FakeNull9Api()..token = 'token';
    live = FakeLive();
    quiet = FakeLive();
    system = FakeNotices();
    device = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesNext = true;
    direct = FakeDirect();
    chat = direct.add(FakeChat(others: [tess], direct: direct, id: 'c1'));
    binding
      ..resetInternalState()
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  Future<void> start({bool onPhone = false}) async {
    if (onPhone) device.setChoice('phone_notifications', true);
    app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse('voice.example.org'),
          'token',
          api.account,
        ),
      settings: device,
      voice: voiceFor(FakeCallService()),
      makeApi: (_) => api,
      makeDirect: (_) => direct,
      connectLive: (_, _) => live.connect(),
    );
    notifications = AppNotifications(
      app: app,
      device: device,
      system: system,
      phone: onPhone ? FakePhone() : null,
      connectQuiet: (_, _, {required withStreams}) => quiet.connect(),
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

  Future<void> arrive(
    DirectPerson by, {
    FakeChat? to,
    int number = 1,
    Duration age = Duration.zero,
  }) async {
    direct.arriving.add(
      DirectArrival(
        to ?? chat,
        DirectMessage(
          number,
          DateTime.now().subtract(age),
          id: 'm$number',
          authorId: by.id,
          body: 'Meet at the old mill',
        ),
      ),
    );
    await pumpEventQueue();
  }

  group('while the app is connected', () {
    test('a message is told of without its text', () async {
      await start();
      await arrive(tess);
      final notice = system.visible.values.single;
      expect(notice.title, 'Tess');
      expect(notice.body, 'New private message');
      expect(notice.isPrivate, isTrue);
      expect(notice.alerts, isTrue);
    });

    test('one in a group names only who wrote', () async {
      final group = direct.add(
        FakeChat(
          others: [mako, tess],
          isGroup: true,
          name: 'Secret plans',
          direct: direct,
          id: 'g1',
        ),
      );
      await start();
      await arrive(mako, to: group);
      final notice = system.visible.values.single;
      expect((notice.title, notice.body), ('Mako', 'Wrote in a group'));
    });

    test('a request names nobody and is silent', () async {
      chat.state = DirectState.request;
      await start();
      await arrive(tess);
      final notice = system.visible.values.single;
      expect(notice.title, 'Someone wants to write to you');
      expect('${notice.title} ${notice.body}', isNot(contains('Tess')));
      expect(notice.alerts, isFalse);
    });

    test(
      'a conversation has one notice, and reading it takes it away',
      () async {
        await start();
        await arrive(tess);
        await arrive(tess, number: 2);
        expect(system.visible, hasLength(1));
        direct.clearing.add('c1');
        await pumpEventQueue();
        expect(system.visible, isEmpty);
      },
    );

    test('some messages are not told of', () async {
      await start();
      app.session!.chatsInView.add(chat);
      await arrive(tess);
      expect(system.visible, isEmpty, reason: 'it is on screen');
      app.session!.chatsInView.clear();

      await arrive(tess, number: 2, age: const Duration(minutes: 3));
      expect(system.visible, isEmpty, reason: 'it is old');

      chat.notifies = false;
      await arrive(tess, number: 3);
      expect(system.visible, isEmpty, reason: 'the conversation is silent');
      chat.notifies = true;

      await app.session!.setWhispersBlocked('tess', blocked: true);
      await arrive(tess, number: 4);
      expect(system.visible, isEmpty, reason: 'they are blocked');
      await app.session!.setWhispersBlocked('tess', blocked: false);

      await notifications.store.setDoNotDisturb(true);
      await arrive(tess, number: 5);
      expect(system.visible, isEmpty, reason: 'do not disturb');
      await notifications.store.setDoNotDisturb(false);

      await arrive(tess, number: 6);
      expect(system.visible, hasLength(1));
    });

    test('streamer mode holds them back, and they never come later', () async {
      await start();
      await arrive(tess);
      expect(system.visible, hasLength(1));
      StreamerMode.setUse(device, StreamerModeUse.always);
      await pumpEventQueue();
      expect(system.visible, isEmpty);
      await arrive(tess, number: 2);
      StreamerMode.setUse(device, StreamerModeUse.never);
      await pumpEventQueue();
      expect(system.visible, isEmpty);
      await arrive(tess, number: 2);
      expect(system.visible, isEmpty);
      await arrive(tess, number: 3);
      expect(system.visible, hasLength(1));
    });

    test(
      'a click opens the conversation, also before there is a screen',
      () async {
        await start();
        await arrive(tess);
        system.click(system.visible.keys.single);
        final opened = <DirectChat>[];
        final listening = notifications.openedChats.listen(opened.add);
        await pumpEventQueue();
        expect(opened, [chat]);
        system.click(system.visible.keys.single);
        await pumpEventQueue();
        expect(opened, [chat, chat]);
        await listening.cancel();
      },
    );

    test('only with the switch, which counts at once', () async {
      device.triesNext = false;
      await start();
      await arrive(tess);
      expect(system.visible, isEmpty);
      device.triesNext = true;
      await arrive(tess, number: 2);
      expect(system.visible, hasLength(1));
      device.triesNext = false;
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });
  });

  group('on a phone in the background', () {
    Json notice(
      int number, {
      String id = 'c1',
      String kind = 'pair',
      String name = 'Tess',
      bool request = false,
    }) => {
      'conversation_id': id,
      'kind': kind,
      'author_name': name,
      'number': number,
      'request': request,
    };

    Future<void> show(List<Json>? some) async {
      quiet.push({'notices': <Json>[], 'direct': ?some});
      await pumpEventQueue();
    }

    Future<void> leave() async {
      await start(onPhone: true);
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
        ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await pumpEventQueue();
    }

    test('shows what the server says, and nothing else', () async {
      await leave();
      await show([
        notice(3),
        notice(5, id: 'g1', kind: 'group', name: 'Mako'),
        notice(1, id: 'c9', name: '', request: true),
      ]);
      expect(
        {for (final one in system.visible.values) (one.title, one.body)},
        {
          ('Tess', 'New private message'),
          ('Mako', 'Wrote in a group'),
          ('Someone wants to write to you', 'Open Null9 to see who.'),
        },
      );
      expect(system.visible.values.every((one) => one.isPrivate), isTrue);
      await show([notice(3)]);
      expect(system.visible.values.single.title, 'Tess');
      await show(null);
      expect(system.visible, isEmpty);
    });

    test('is quiet about what the app knew before', () async {
      chat.newest = 3;
      await leave();
      await show([notice(3)]);
      expect(system.visible, isEmpty);
      await show([notice(4)]);
      expect(system.visible.values.single.alerts, isTrue);
      await show([notice(3)]);
      expect(system.visible, hasLength(1));
      expect(system.visible.values.single.alerts, isFalse);
    });

    test('a silent conversation stays silent', () async {
      chat.notifies = false;
      await leave();
      await show([notice(3)]);
      expect(system.visible, isEmpty);
    });

    test('shows nothing with the switch off', () async {
      device.triesNext = false;
      await leave();
      await show([notice(3)]);
      expect(system.visible, isEmpty);
    });
  });
}
