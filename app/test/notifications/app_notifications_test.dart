import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/newcomers/models.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/notifications/server_settings.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/times/moment.dart';
import 'package:null9/game_news/game_news.dart';

import '../fake_voice.dart';
import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../health/health_samples.dart';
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

  Future<Message> arrive(
    String body, {
    String? root,
    NewPoll? poll,
    GamePost? news,
  }) async {
    final message = api.post(
      'releases',
      body,
      root: root,
      poll: poll,
      news: news,
    );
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

  group('a warning about the machine', () {
    Future<void> warn(List<Json> warnings) async {
      live.push({'type': 'health', 'warnings': warnings});
      await pumpEventQueue();
    }

    setUp(
      () => device
        ..isTestVersion = true
        ..triesLater = true,
    );

    test('comes once, and goes when it is over', () async {
      await connect();
      await warn([warningJson()]);
      final notice = system.visible.values.single;
      expect(notice.title, 'Your Null9 server runs short of space');
      expect(notice.body, 'The disk for files has 15% or less left.');

      // The person took it away, and the app connects again.
      system.visible.clear();
      live.drop();
      app.session!.pause();
      app.session!.resume();
      await pumpEventQueue();
      live.ready({'s1': 100});
      await warn([warningJson()]);
      expect(system.visible, isEmpty);

      await warn([warningJson(id: 'w2', level: 'act')]);
      expect(
        system.visible.values.single.title,
        'The disk for files is almost full',
      );
      await warn([]);
      expect(system.visible, isEmpty);
      await warn([warningJson(id: 'w3')]);
      expect(system.visible, hasLength(1));
    });

    test('does not come again after a restart of the app', () async {
      await connect();
      await warn([warningJson()]);
      expect(system.visible, hasLength(1));
      final others = FakeNotices();
      notifications.dispose();
      notifications = AppNotifications(
        app: app,
        device: device,
        system: others,
        isInFront: () => true,
      );
      await connect();
      await warn([warningJson(), warningJson(about: 'memory', id: 'w2')]);
      expect(others.visible.values.single.title, 'Memory is short');
    });

    test('needs the switch', () async {
      device.triesLater = false;
      await connect();
      await warn([warningJson()]);
      expect(system.visible, isEmpty);
    });

    test('waits for the end of do not disturb and of streaming', () async {
      api.notifications = const NotificationSettings(doNotDisturb: true);
      await connect();
      await warn([warningJson()]);
      expect(system.visible, isEmpty);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        shares: [
          CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
        ],
      );
      api.notifications = const NotificationSettings();
      live.push({'type': 'notifications_changed'});
      await pumpEventQueue();
      expect(system.visible, isEmpty);
      calls.state.value = const CallState();
      await pumpEventQueue();
      expect(system.visible, hasLength(1));
    });

    test('opens the page when it is clicked', () async {
      await connect();
      await warn([warningJson(about: 'upload')]);
      expect(system.visible.values.single.title, 'Your line is almost full');
      system.click(system.visible.keys.single);
      await pumpEventQueue();
      // Also when there was no screen yet to open it on.
      var opened = 0;
      final listening = notifications.healthOpened.listen((_) => opened++);
      addTearDown(listening.cancel);
      await pumpEventQueue();
      expect(opened, 1);
      system.click(system.visible.keys.single);
      await pumpEventQueue();
      expect(opened, 2);
    });

    test('goes with the session', () async {
      await connect();
      await warn([warningJson()]);
      await app.signOut();
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });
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

  test(
    'an own turn is told without names, to someone who looks away',
    () async {
      await connect();
      await notifications.myTurn(isIt: true);
      // It stands in the panel of the call.
      expect(system.visible, isEmpty);
      isInFront = false;
      await notifications.myTurn(isIt: true);
      expect(system.visible.values.single.title, 'It is your turn');
      await notifications.myTurn(isIt: false);
      expect(system.visible, isEmpty);
      await notifications.store.setDoNotDisturb(true);
      await notifications.myTurn(isIt: true);
      expect(system.visible, isEmpty);
    },
  );

  test('an own turn that ends at once is not told afterwards', () async {
    await connect();
    isInFront = false;
    await Future.wait([
      notifications.myTurn(isIt: true),
      notifications.myTurn(isIt: false),
    ]);
    expect(system.visible, isEmpty);
  });

  test('a time shows as it is here, with the switch', () async {
    await connect();
    final sent = writeMoment(DateTime(2019, 3, 3, 20));
    await arrive('<@ann> It was $sent.');
    expect(
      system.visible.values.single.body,
      '@Ann It was ${momentWords(DateTime(2019, 3, 3, 20))}.',
    );
    device
      ..isTestVersion = true
      ..triesLater = true;
    await arrive('<@ann> It was $sent.');
    expect(
      system.visible.values.single.body,
      '@Ann It was 3 March 2019, 8:00 PM.',
    );
  });

  test('a poll that mentions someone is shown by its question', () async {
    await connect();
    await arrive(
      'When, <@ann>?',
      poll: (answers: ['Now', 'Later'], several: false, minutes: 60),
    );
    expect(system.visible.values.single.body, 'When, @Ann?');
  });

  test('news of a game comes to those who want every message', () async {
    await connect();
    const news = GamePost(
      appId: 1,
      name: 'Rust',
      title: 'For <@ann> **now**',
      link: 'https://store.steampowered.com/news/app/1',
    );
    await arrive('News about a game: x', news: news);
    expect(system.visible, isEmpty);
    await notifications.store.setChannel('releases', NotifyLevel.all);
    await arrive('News about a game: x', news: news);
    final notice = system.visible.values.single;
    expect(notice.title, 'Game news · #releases · nullHybrid');
    expect(notice.body, 'Rust: For <@ann> **now**');
  });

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
    api.ended = ApiProblem.signedOut;
    live.drop(4001);
    await pumpEventQueue();
    expect(app.session, isNull);
    expect(system.visible, isEmpty);
    expect(notifications.store.isLoaded.value, isFalse);
  });

  group('a report', () {
    Future<void> hear(String type) async {
      live.push({'type': type, 'server_id': 's1', 'is_new': true});
      await pumpEventQueue();
    }

    test('is told to whoever handles it and to whoever sent it', () async {
      device
        ..isTestVersion = true
        ..triesNext = true;
      await connect();
      await hear('reports_changed');
      expect(system.visible, isEmpty);
      isInFront = false;
      await hear('reports_changed');
      expect(
        system.visible.values.single.title,
        startsWith('There is a new report in '),
      );
      await hear('report_handled');
      expect(system.visible.values.last.title, 'Your report was looked at');
    });

    test('waits for the next release', () async {
      isInFront = false;
      await connect();
      await hear('reports_changed');
      await hear('report_handled');
      expect(system.visible, isEmpty);
    });

    test('is silent during do not disturb', () async {
      device
        ..isTestVersion = true
        ..triesNext = true;
      api.notifications = const NotificationSettings(doNotDisturb: true);
      isInFront = false;
      await connect();
      await hear('reports_changed');
      expect(system.visible, isEmpty);
    });
  });

  group('someone who waits to be let in', () {
    setUp(() {
      device
        ..isTestVersion = true
        ..triesNext = true;
    });

    Future<void> ask({bool isNew = true}) async {
      live.push({
        'type': 'newcomers_changed',
        'server_id': 's1',
        'is_new': isNew,
      });
      await pumpEventQueue();
    }

    test('is told to a moderator, without a name', () async {
      await connect();
      await ask();
      expect(system.visible, isEmpty);
      isInFront = false;
      await ask(isNew: false);
      expect(system.visible, isEmpty);
      await ask();
      expect(
        system.visible.values.single.title,
        startsWith('Someone wants to join '),
      );
    });

    test('waits for the next release', () async {
      device.triesNext = false;
      isInFront = false;
      await connect();
      await ask();
      expect(system.visible, isEmpty);
      expect(api.log, isNot(contains('joining')));
    });
  });

  test('being let in is told once, to someone who looks away', () async {
    device
      ..isTestVersion = true
      ..triesNext = true;
    isInFront = false;
    await connect();
    api.serverList = [
      ...api.serverList,
      const ServerDetails(id: 's2', name: 'Friday raids'),
    ];
    api.newcomers.mine = const [
      Joining(serverId: 's2', serverName: 'Friday raids', step: JoinStep.isIn),
    ];
    live.push({'type': 'joining_changed', 'server_id': 's2'});
    await pumpEventQueue();
    expect(system.visible.values.single.title, 'Friday raids let you in');
    expect(app.session!.servers.map((one) => one.id), contains('s2'));
    isInFront = true;
    live.push({'type': 'joining_changed', 'server_id': 's2'});
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  group('a knock', () {
    setUp(() {
      device
        ..isTestVersion = true
        ..triesLater = true;
      api.serverList = [
        for (final server in api.serverList)
          server.withChannels([
            for (final channel in server.channels)
              if (channel.id != 'workshop') channel,
            const Channel(
              id: 'workshop',
              name: 'Workshop',
              kind: ChannelKind.voice,
              allowsVisitors: true,
              permissions: {'view_channel', 'connect', 'speak'},
            ),
          ]),
      ];
    });

    Future<void> join() async {
      app.session!.start();
      await pumpEventQueue();
      await connect();
      await app.session!.joinCall(
        app.session!.server!.channels.firstWhere((one) => one.id == 'workshop'),
      );
      isInFront = false;
      await pumpEventQueue();
    }

    Future<void> hear(String name, {String words = ''}) async {
      live.push({
        'type': 'knock',
        'channel_id': 'workshop',
        'user_id': name.toLowerCase(),
        'user_name': name,
        'username': name.toLowerCase(),
        'message': words,
        'seconds_left': 120,
      });
      await pumpEventQueue();
    }

    test('can be answered without opening the app', () async {
      await join();
      await hear('Dax', words: 'About the raid');
      final notice = system.visible.values.single;
      expect(notice.title, 'Dax knocks on Workshop');
      expect(notice.body, isNot(contains('raid')));
      await hear('Eve');
      expect(system.visible.length, 2);
      system.press(notice.id, 'let-in');
      await pumpEventQueue();
      expect(api.log.last, 'let in workshop dax');
      expect(system.visible.values.single.title, 'Eve knocks on Workshop');
      system.press(system.visible.keys.single, 'not-now');
      await pumpEventQueue();
      expect(system.visible, isEmpty);
      expect(api.log.last, 'let in workshop dax');
      expect(app.session!.knocks.heard, isEmpty);
    });

    test('says so there when letting someone in failed', () async {
      await join();
      await hear('Dax');
      api.knockFailure = ApiException.offline;
      system.press(system.visible.keys.single, 'let-in');
      await pumpEventQueue();
      final notice = system.visible.values.single;
      expect(notice.title, 'Dax still knocks');
      api.knockFailure = null;
      system.press(notice.id, 'let-in');
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });

    test('opens the call, and goes once it is over', () async {
      await join();
      final opened = <String>[];
      notifications.openedChannels.listen(opened.add);
      await hear('Dax');
      system.click(system.visible.keys.single);
      await hear('Eve');
      live.push({
        'type': 'knock_ended',
        'channel_id': 'workshop',
        'user_id': 'eve',
        'by': null,
      });
      await pumpEventQueue();
      expect(opened, ['workshop']);
      expect(system.visible, isEmpty);
    });

    test('names nobody in streamer mode, if it comes at all', () async {
      await join();
      await hear('Dax');
      StreamerMode.setUse(device, StreamerModeUse.always);
      await pumpEventQueue();
      expect(system.visible, isEmpty);
      await hear('Eve');
      expect(system.visible, isEmpty);
      StreamerMode.setTellingNews(device, isOn: true);
      await hear('Fay', words: 'Hi');
      final notice = system.visible.values.single;
      expect(notice.title, 'Someone knocks');
      expect(notice.body, 'Open Null9 to see who.');
      expect(notice.actions, isEmpty);
    });

    test('does not come during do not disturb, or in front', () async {
      await join();
      isInFront = true;
      await hear('Dax');
      expect(system.visible, isEmpty);
    });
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
