import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/events/event_notices.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/notifications/quiet_connection.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import '../notifications/fake_phone.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeNull9Api api;
  late FakeLive live;
  late FakeLive quiet;
  late FakeNotices system;
  late Settings device;
  late FakeCallService calls;
  late AppModel app;
  late AppNotifications notifications;
  var isInFront = true;

  setUp(() {
    isInFront = true;
    api = FakeNull9Api()
      ..notifications = const NotificationSettings(eventReminders: true);
    live = FakeLive();
    quiet = FakeLive();
    system = FakeNotices();
    calls = FakeCallService();
    device = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> start({FakePhone? phone}) async {
    app = AppModel(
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

  Json notice(
    String id, {
    String event = 'e1',
    String kind = 'reminder',
    String title = 'Raid',
    Duration left = const Duration(minutes: 15),
    DateTime? old,
    String? streamer,
    String? stream,
  }) => {
    'streamer_name': ?streamer,
    'stream_id': ?stream,
    'id': id,
    'server_id': 's1',
    'server_name': 'nullHybrid',
    'event_id': event,
    'channel_id': 'workshop',
    'channel_name': 'Workshop',
    'title': title,
    'kind': kind,
    'starts_at': DateTime.now().add(left).toUtc().toIso8601String(),
    'old_starts_at': old?.toUtc().toIso8601String(),
  };

  Future<void> hear(Json notice) async {
    live.push({'type': 'event_notice', ...notice});
    await pumpEventQueue();
  }

  List<String> titles() => [for (final one in system.visible.values) one.title];

  test('a reminder shows once, and says where and when', () async {
    await start();
    await hear(notice('n1'));
    final shown = system.visible.values.single;
    expect(shown.title, startsWith('Raid starts at '));
    expect(shown.body, contains('In Workshop on nullHybrid.'));
    expect(shown.lockedTitle, 'News about an event');
    expect(
      [for (final one in shown.actions) one.label],
      ['Open', 'No reminder'],
    );
    // A phone gets it over its other connection too, and the person swiped it away.
    system.visible.clear();
    await hear(notice('n1'));
    expect(system.visible, isEmpty);
  });

  test('newer news of an event takes the place of what was there', () async {
    await start();
    await hear(notice('n1'));
    await hear(notice('n2', event: 'e2', title: 'Map night'));
    await hear(notice('n3', kind: 'called_off'));
    expect(titles(), hasLength(2));
    expect(titles(), contains('Raid was called off'));
  });

  test('a click opens the event', () async {
    await start();
    await hear(notice('n1'));
    system.click(system.visible.keys.single);
    // There is no screen yet.
    expect((await notifications.openedEvents.first).eventId, 'e1');
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test('the buttons answer without opening anything', () async {
    api.planned = [
      PlannedEvent(
        id: 'e1',
        channelId: 'workshop',
        title: 'Raid',
        startsAt: DateTime.now(),
        people: const ['ann'],
        reminder: true,
      ),
    ];
    await start();
    final opened = <EventNotice>[];
    final listening = notifications.openedEvents.listen(opened.add);
    addTearDown(listening.cancel);
    await hear(notice('n1'));
    system.press(system.visible.keys.single, 'no-reminder');
    await pumpEventQueue();
    expect(api.log, contains('reminder e1 false'));
    expect(system.visible, isEmpty);
    await hear(notice('n2', kind: 'moved', old: DateTime.now()));
    expect(system.visible.values.single.title, 'Raid has a new time');
    expect(system.visible.values.single.body, contains('no longer'));
    api.failure = const ApiException(ApiProblem.offline, 'Offline.');
    system.press(system.visible.keys.single, 'not-coming');
    await pumpEventQueue();
    expect(system.visible.values.single.body, contains('not saved'));
    api.failure = null;
    system.press(system.visible.keys.single, 'not-coming');
    await pumpEventQueue();
    expect(api.log, contains('coming e1 false'));
    expect(system.visible, isEmpty);
    expect(opened, isEmpty);
  });

  test('says nothing with do not disturb, or once it has started', () async {
    api.notifications = const NotificationSettings(doNotDisturb: true);
    await start();
    await hear(notice('n1'));
    expect(system.visible, isEmpty);
    await notifications.store.setDoNotDisturb(false);
    await hear(notice('n2', left: const Duration(minutes: -1)));
    expect(system.visible, isEmpty);
    await hear(
      notice('n3', kind: 'called_off', left: const Duration(minutes: -1)),
    );
    expect(system.visible, hasLength(1));
  });

  test('hides what it is about if the person wants that', () async {
    device.setChoice('hide_notification_text', true);
    await start();
    await hear(notice('n1', title: 'Secret'));
    final shown = system.visible.values.single;
    expect(shown.title, startsWith('An event starts at '));
    for (final name in ['Secret', 'Workshop', 'nullHybrid']) {
      expect('${shown.title} ${shown.body}', isNot(contains(name)));
    }
  });

  test('waits while others see the screen', () async {
    await start();
    await hear(notice('n1'));
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
      ],
    );
    await pumpEventQueue();
    expect(system.visible, isEmpty);
    await hear(notice('n2', event: 'e2', title: 'Map night'));
    expect(system.visible, isEmpty);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await pumpEventQueue();
    expect(titles(), hasLength(2));
  });

  test(
    'is not there without the switch, or in words it does not know',
    () async {
      await start();
      await hear(notice('n1', kind: 'from_a_newer_server'));
      device.triesLater = false;
      await hear(notice('n2'));
      expect(system.visible, isEmpty);
    },
  );

  test('goes once the person can no longer see the channel', () async {
    await start();
    await hear(notice('n1'));
    live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': 101,
      'kind': 'channel_deleted',
      'channel_id': 'workshop',
    });
    api.serverList = [api.serverList.first.withChannels(const [])];
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  group('a planned stream', () {
    Message stream({DateTime? ended}) => Message(
      id: 'live',
      channelId: 'workshop',
      seq: 105,
      authorId: 'mako',
      authorName: 'Mako',
      body: 'Now for real',
      nonce: 'n',
      createdAt: DateTime.now(),
      isStream: true,
      streamEndedAt: ended,
    );
    Json started(String id) =>
        notice(id, kind: 'started', streamer: 'Mako', stream: 'live');

    test('has a reminder that says who and when', () async {
      await start();
      await hear(notice('n1', streamer: 'Mako'));
      final shown = system.visible.values.single;
      expect(shown.title, 'Mako streams in 15 minutes');
      expect(shown.body, startsWith('Raid. At '));
      expect(shown.body, endsWith(' in Workshop'));
      expect(shown.lockedTitle, 'A stream starts in 15 minutes');
      expect([for (final one in shown.actions) one.label], ['Open']);
    });

    test('says once that it is live, in place of the reminder', () async {
      isInFront = false;
      await start();
      api.posted.add(stream());
      await hear(notice('n1', streamer: 'Mako'));
      await hear(started('n2'));
      final shown = system.visible.values.single;
      expect((shown.title, shown.body), ('Mako is live', 'Raid. In Workshop'));
      expect(shown.lockedTitle, 'Someone is live');
      expect(shown.lockedBody, 'In Workshop');
      expect(notifications.liveNews.value, isEmpty);
      // The person opened it on another device.
      live.push({
        'type': 'channel_read',
        'server_id': 's1',
        'channel_id': 'workshop',
        'seq': 105,
      });
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });

    test('has a card in Null9 instead, also in a muted channel', () async {
      api.notifications = const NotificationSettings(
        eventReminders: true,
        channels: {'workshop': NotifyLevel.nothing},
      );
      await start();
      api.posted.add(stream());
      await hear(notice('n1', streamer: 'Mako'));
      await hear(started('n2'));
      expect(system.visible, isEmpty);
      expect(notifications.liveNews.value.single.stream.message.id, 'live');
      expect(notifications.liveNews.value.single.title, 'Mako is live');
      await hear(started('n2'));
      expect(notifications.liveNews.value, hasLength(1));
    });

    test('is no news once it is over, or with do not disturb', () async {
      isInFront = false;
      await start();
      api.failure = const ApiException(ApiProblem.notFound, 'Not found.');
      await hear(started('n1'));
      api.failure = null;
      api.posted.add(stream(ended: DateTime.now()));
      await hear(started('n2'));
      expect(system.visible, isEmpty);
      api.posted
        ..clear()
        ..add(stream());
      await notifications.store.setDoNotDisturb(true);
      await hear(started('n3'));
      expect(system.visible, isEmpty);
      expect(notifications.liveNews.value, isEmpty);
    });

    test('follows the rules of streamer mode for live alerts', () async {
      isInFront = false;
      StreamerMode.setUse(device, StreamerModeUse.always);
      await start();
      api.posted.add(stream());
      await hear(notice('n1', streamer: 'Mako'));
      await hear(started('n2'));
      expect(system.visible, isEmpty);
      StreamerMode.setTellingLive(device, isOn: true);
      await hear(notice('n3', event: 'e2', streamer: 'Mako'));
      await hear(started('n4'));
      expect(
        titles(),
        unorderedEquals(['A stream starts in 15 minutes', 'Someone is live']),
      );
      for (final shown in system.visible.values) {
        for (final name in ['Mako', 'Raid', 'Workshop', 'nullHybrid']) {
          expect(shown.body, isNot(contains(name)));
        }
      }
      isInFront = true;
      await hear(started('n5'));
      expect(notifications.liveNews.value.single.title, 'Someone is live');
      // A start that nobody was told of is no news hours later.
      StreamerMode.setTellingLive(device, isOn: false);
      isInFront = false;
      await hear(started('n6'));
      StreamerMode.setUse(device, StreamerModeUse.never);
      await pumpEventQueue();
      expect(titles(), isNot(contains('Mako is live')));
    });

    test('takes names off the screen once streamer mode is on', () async {
      isInFront = false;
      StreamerMode.setTellingLive(device, isOn: true);
      StreamerMode.setHolding(device, isOn: false);
      await start();
      api.posted.add(stream());
      await hear(started('n1'));
      expect(titles(), ['Mako is live']);
      StreamerMode.setUse(device, StreamerModeUse.always);
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });
  });

  group('a phone in the background', () {
    Future<void> hearAll(List<Json> events) async {
      quiet.push({
        'notices': <Json>[],
        if (events.isNotEmpty) 'events': events,
      });
      await pumpEventQueue();
    }

    test('shows what is new, and drops what is over', () async {
      device.setChoice('phone_notifications', true);
      await start(phone: FakePhone());
      await hearAll([notice('n1'), notice('n2', event: 'e2', title: 'Map')]);
      expect(titles(), hasLength(2));
      await hearAll([notice('n2', event: 'e2', title: 'Map')]);
      expect(titles().single, startsWith('Map'));
      await hearAll([]);
      expect(system.visible, isEmpty);
    });

    test('does not repeat itself after the app started again', () async {
      device.setChoice('phone_notifications', true);
      await start(phone: FakePhone());
      await hearAll([notice('n1', kind: 'moved')]);
      expect(system.visible, hasLength(1));
      notifications.dispose();
      system = FakeNotices();
      quiet = FakeLive();
      notifications = AppNotifications(
        app: app,
        device: device,
        system: system,
        phone: FakePhone(),
        connectQuiet: (_, _, {required withStreams}) => quiet.connect(),
      );
      await pumpEventQueue();
      await hearAll([notice('n1', kind: 'moved')]);
      expect(system.visible, isEmpty);
    });

    test('reads news of the server', () {
      expect(readEventNotices({'notices': <Json>[]}), isEmpty);
      final read = readEventNotices({
        'events': [notice('n1'), notice('n2', kind: 'new')],
      });
      expect(read.single.news, EventNews.reminder);
    });
  });

  test('says the day and the old time', () {
    final now = DateTime(2026, 12, 30, 15);
    EventNotice news(EventNews news, DateTime start, [DateTime? old]) =>
        EventNotice(
          id: 'n1',
          serverId: 's1',
          serverName: 'nullHybrid',
          eventId: 'e1',
          channelId: 'c1',
          channelName: 'Workshop',
          title: 'Raid\u202e\nnow',
          news: news,
          startsAt: start,
          oldStartsAt: old,
        );
    (String, String) text(EventNotice notice) =>
        eventNoticeText(notice, now, hidesText: false);
    expect(
      text(
        news(
          EventNews.moved,
          DateTime(2026, 12, 31, 21, 30),
          DateTime(2026, 12, 30, 21),
        ),
      ),
      (
        'Raid now has a new time',
        'Tomorrow at 9:30 PM, no longer 30 December, 9:00 PM. In Workshop on '
            'nullHybrid.',
      ),
    );
    expect(text(news(EventNews.calledOff, DateTime(2027, 1, 8, 20))), (
      'Raid now was called off',
      'It was planned for Fri, 8 January at 8:00 PM. In Workshop on nullHybrid.',
    ));
  });
}
