import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/notifications/phone.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../health/health_samples.dart';
import 'fake_notices.dart';
import 'fake_phone.dart';

Json _stream(int seq, {String title = 'The last boss'}) => {
  ..._notice(seq, body: title),
  'channel_id': 'workshop',
  'channel_name': 'Workshop',
  'is_stream': true,
};

Json _notice(int seq, {String body = 'Dinner?', String? thread}) => {
  'message_id': 'message-$seq',
  'server_id': 's1',
  'server_name': 'Home',
  'channel_id': 'releases',
  'channel_name': 'releases',
  'thread_root_id': thread,
  'seq': seq,
  'author_name': 'Ben',
  'body': body,
  'names': {'ann': 'Ann'},
};

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeNull9Api api;
  late FakeLive live;
  late FakeLive quiet;
  late FakePhone phone;
  late FakeNotices system;
  late FakeCallService calls;
  late FakeSessionStore store;
  late Settings device;
  late AppModel app;
  late bool asksForStreams;

  Future<void> go(AppLifecycleState state) async {
    binding.handleAppLifecycleStateChanged(state);
    await pumpEventQueue();
  }

  setUp(() {
    api = FakeNull9Api()..token = 'token';
    live = FakeLive();
    quiet = FakeLive();
    phone = FakePhone();
    system = FakeNotices();
    calls = FakeCallService();
    device = Settings(FakeSettingsStore())
      ..setChoice('phone_notifications', true);
    store = FakeSessionStore()
      ..saved = SavedSession(
        ServerAddress.parse('voice.example.org'),
        'token',
        api.account,
      );
  });

  Future<AppNotifications> start({bool onScreen = true}) async {
    binding.resetInternalState();
    if (onScreen) await go(AppLifecycleState.resumed);
    app = AppModel(
      store: store,
      settings: device,
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
    );
    final notifications = AppNotifications(
      app: app,
      device: device,
      system: system,
      phone: phone,
      connectQuiet: (_, _, {required withStreams}) {
        asksForStreams = withStreams;
        return quiet.connect();
      },
    );
    addTearDown(() {
      notifications.dispose();
      app.dispose();
    });
    await app.start();
    await pumpEventQueue();
    return notifications;
  }

  Future<void> show(List<Json> notices) async {
    quiet.push({'notices': notices});
    await pumpEventQueue();
  }

  test('moves to the quiet connection and back', () async {
    await start();
    expect(phone.isHeld, isTrue);
    expect(quiet.sockets, isEmpty);
    live.ready({'s1': 100});
    await go(AppLifecycleState.paused);
    expect(live.socket.isClosed, isTrue);
    expect(quiet.sockets, hasLength(1));
    expect(phone.wakesIn, const Duration(minutes: 10));

    await go(AppLifecycleState.resumed);
    expect(quiet.socket.isClosed, isTrue);
    expect(phone.wakesIn, isNull);
    expect(live.sockets, hasLength(2));
  });

  test('tells once about people who wait, and about being let in', () async {
    device
      ..isTestVersion = true
      ..triesNext = true;
    await start(onScreen: false);
    Future<void> hear(DateTime toldAt, {bool isIn = true}) async {
      quiet.push({
        'notices': <Json>[],
        'newcomers': [
          {
            'server_id': 's1',
            'server_name': 'Home',
            'told_at': toldAt.toUtc().toIso8601String(),
          },
        ],
        if (isIn)
          'let_in': [
            {'server_id': 's2', 'server_name': 'Friday raids'},
          ],
      });
      await pumpEventQueue();
    }

    final first = DateTime.now().subtract(const Duration(hours: 2));
    await hear(first);
    expect(system.visible.values.map((notice) => notice.title), [
      'Someone wants to join Home',
      'Friday raids let you in',
    ]);
    system.visible.clear();
    await hear(first);
    expect(system.visible, isEmpty);
    await hear(DateTime.now());
    expect(system.visible.values.single.title, 'Someone wants to join Home');
  });

  test('says nothing of who asked while the app was open', () async {
    device
      ..isTestVersion = true
      ..triesNext = true;
    await start();
    live.ready({'s1': 100});
    await pumpEventQueue();
    await go(AppLifecycleState.paused);
    quiet.push({
      'notices': <Json>[],
      'newcomers': [
        {
          'server_id': 's1',
          'server_name': 'Home',
          'told_at': DateTime.now()
              .subtract(const Duration(minutes: 5))
              .toUtc()
              .toIso8601String(),
        },
      ],
    });
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test('warnings about the machine come while the app is closed too', () async {
    device
      ..isTestVersion = true
      ..triesLater = true;
    await start();
    live.ready({'s1': 100});
    await go(AppLifecycleState.paused);
    quiet.push({
      'notices': <Json>[],
      'warnings': [warningJson()],
    });
    await pumpEventQueue();
    expect(
      system.visible.values.single.title,
      'Your Null9 server runs short of space',
    );
    // A ping says nothing about them.
    quiet.push({});
    await pumpEventQueue();
    expect(system.visible, hasLength(1));

    // The same one on the other connection makes no second notification.
    system.visible.clear();
    await go(AppLifecycleState.resumed);
    live.push({
      'type': 'health',
      'warnings': [warningJson()],
    });
    await pumpEventQueue();
    expect(system.visible, isEmpty);
    await go(AppLifecycleState.paused);
    await show([]);
    expect(system.visible, isEmpty);
  });

  test('a phone without notifications gets no warning either', () async {
    device
      ..isTestVersion = true
      ..triesLater = true
      ..setChoice('phone_notifications', false);
    await start();
    live
      ..ready({'s1': 100})
      ..push({
        'type': 'health',
        'warnings': [warningJson()],
      });
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  group('someone who was quiet in a call for long', () {
    test('counts as away only if the phone can ask them first', () async {
      const off = Duration(minutes: 30);
      phone.offTime = off;
      final notifications = await start();
      expect(await notifications.screenOffTime(), off);

      phone.allows = const PhoneState(mayNotify: false, mayUseBattery: true);
      await notifications.phone!.refresh();
      expect(await notifications.screenOffTime(), isNull);

      phone.allows = const PhoneState(mayNotify: true, mayUseBattery: true);
      await notifications.phone!.refresh();
      expect(await notifications.screenOffTime(), off);
      await notifications.phone!.setOn(false);
      expect(await notifications.screenOffTime(), isNull);
    });

    test('is asked with a notification that is gone after', () async {
      final notifications = await start();
      await go(AppLifecycleState.paused);
      notifications.stillThere(isAsking: true, isHeard: true);
      await pumpEventQueue();
      final notice = system.visible.values.single;
      expect(notice.title, 'Are you still there?');
      // The lock screen shows it as it is.
      expect(notice.isPrivate, isFalse);
      notifications.stillThere(isAsking: false, isHeard: true);
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });

    test('is asked only in the window while Null9 is on screen', () async {
      final notifications = await start();
      notifications.stillThere(isAsking: true, isHeard: true);
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    });
  });

  test('shows what the server says, and nothing else', () async {
    await start();
    await go(AppLifecycleState.paused);
    await show([
      _notice(1001, body: 'for <@ann>'),
      _notice(1000, thread: 'root'),
    ]);
    expect(system.visible.values.map((notice) => notice.body), [
      'Dinner?',
      'for @Ann',
    ]);
    expect(system.visible.values.last.title, 'Ben · #releases · Home');
    await show([
      {
        ..._notice(1003, body: 'News about a game: x'),
        'game_news': {
          'app_id': 1,
          'name': 'Rust',
          'title': 'For <@ann>',
          'link': 'x',
        },
      },
    ]);
    expect(system.visible.values.single.body, 'Rust: For <@ann>');
    await show([_notice(1002, body: '')]);
    expect(system.visible.values.single.body, 'Sent a file');
    await show([]);
    expect(system.visible, isEmpty);
  });

  group('someone who went live', () {
    test('is asked for only with the switch for later', () async {
      await start();
      await go(AppLifecycleState.paused);
      expect(asksForStreams, isFalse);
      await go(AppLifecycleState.resumed);
      device
        ..isTestVersion = true
        ..triesLater = true;
      await go(AppLifecycleState.paused);
      expect(asksForStreams, isTrue);
    });

    test('has a notice for each stream, also in one channel', () async {
      await start();
      await go(AppLifecycleState.paused);
      await show([_stream(1002, title: ''), _stream(1001)]);
      expect(system.visible, hasLength(2));
      final notice = system.visible.values.first;
      expect(notice.title, 'Ben is live');
      expect(notice.body, 'The last boss. In Workshop');
      expect(notice.isPrivate, isTrue);
      expect(notice.lockedTitle, 'Someone you follow is live');
      expect(notice.lockedBody, 'In Workshop');
      expect(system.visible.values.last.body, 'In Workshop');
      await show([_stream(1002, title: '')]);
      expect(system.visible, hasLength(1));
      await show([]);
      expect(system.visible, isEmpty);
    });
  });

  test('an older message comes back without a sound', () async {
    await start();
    await go(AppLifecycleState.paused);
    await show([_notice(1001)]);
    expect(system.visible.values.single.alerts, isTrue);
    await show([_notice(1000)]);
    expect(system.visible.values.single.alerts, isFalse);
  });

  test('is quiet about what the app saw on screen', () async {
    await start();
    live.ready({'s1': 1000});
    await pumpEventQueue();
    await go(AppLifecycleState.paused);
    await show([_notice(1000)]);
    expect(system.visible, isEmpty);
    await show([_notice(1001)]);
    expect(system.visible, hasLength(1));
  });

  test('does not repeat a message once the app is open again', () async {
    await start();
    live.ready({'s1': 100});
    await go(AppLifecycleState.paused);
    final message = api.post('releases', '<@ann>');
    await show([_notice(message.seq)]);
    system.visible.clear();
    await go(AppLifecycleState.resumed);
    live.ready({'s1': 100});
    live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': message.seq,
      'kind': 'message_created',
      'message': messageJson(message, createdAt: DateTime.now()),
    });
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test('a call keeps the usual connection', () async {
    await start();
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await go(AppLifecycleState.paused);
    expect(quiet.sockets, isEmpty);
    calls.state.value = const CallState();
    await pumpEventQueue();
    expect(quiet.sockets, hasLength(1));
  });

  test('tells of an answer of the AI without calling it a person', () async {
    await start(onScreen: false);
    await show([
      {..._notice(5, thread: 't'), 'author_name': 'AI', 'is_ai_answer': true},
    ]);
    expect(system.visible.values.single.title, startsWith('The AI answered'));
    expect(system.visible.values.single.body, 'Open Null9 to read it.');
  });

  test('starts with the phone, and does not let go before it looked', () async {
    await start(onScreen: false);
    expect(phone.releases, 0);
    await show([_notice(5)]);
    expect(system.visible, hasLength(1));
  });

  test('stops when nobody is signed in', () async {
    store.saved = null;
    phone.isHeld = true;
    await start(onScreen: false);
    expect(phone.isHeld, isFalse);
  });

  test('ending the session from another device ends it at once', () async {
    await start();
    await go(AppLifecycleState.paused);
    await show([_notice(1001)]);
    api.ended = ApiProblem.signedOut;
    quiet.drop(4001);
    await pumpEventQueue();
    expect(app.session, isNull);
    expect(system.visible, isEmpty);
    expect(phone.isHeld, isFalse);
  });

  test('so does deleting the account on another device', () async {
    await start();
    await go(AppLifecycleState.paused);
    await show([_notice(1001)]);
    quiet.drop(4002);
    await pumpEventQueue();
    expect(app.session, isNull);
    expect(app.notice, 'This account was deleted.');
    expect(system.visible, isEmpty);
    expect(phone.isHeld, isFalse);
  });

  test('so does a server that no longer knows the session', () async {
    await start();
    api.ended = ApiProblem.signedOut;
    quiet.failure = const ApiException(ApiProblem.signedOut, '');
    await go(AppLifecycleState.paused);
    expect(app.session, isNull);
    expect(phone.isHeld, isFalse);
  });

  test('a paused server keeps the session, and is tried again', () async {
    await start();
    await go(AppLifecycleState.paused);
    api.ended = ApiProblem.resting;
    quiet.drop(4003);
    await pumpEventQueue();
    expect(app.session!.isResting, isTrue);
    expect(phone.isHeld, isTrue);
    final tries = quiet.attempts;
    api.ended = null;
    phone.wake(isNewNetwork: false).ignore();
    await pumpEventQueue();
    expect(quiet.attempts, tries + 1);
    await go(AppLifecycleState.resumed);
    expect(app.session!.isResting, isFalse);
  });

  test('waking up replaces the connection', () async {
    await start();
    await go(AppLifecycleState.paused);
    await show([_notice(1001)]);
    final looked = phone.wake(isNewNetwork: true);
    await pumpEventQueue();
    expect(quiet.sockets.first.isClosed, isTrue);
    expect(quiet.sockets, hasLength(2));
    // The phone may sleep once the server has answered.
    var isDone = false;
    looked.then((_) => isDone = true).ignore();
    await pumpEventQueue();
    expect(isDone, isFalse);
    await show([_notice(1001)]);
    expect(isDone, isTrue);
    expect(system.visible, hasLength(1));
  });

  test('a lost connection is tried again', () async {
    await start();
    await go(AppLifecycleState.paused);
    await show([]);
    quiet.drop(1012);
    await pumpEventQueue();
    expect(phone.awake, [const Duration(minutes: 1)]);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(quiet.sockets, hasLength(2));
    // It stays awake once, not for every attempt.
    quiet.drop();
    await pumpEventQueue();
    expect(phone.awake, hasLength(1));
  });

  test('a new network gets more than one try before the phone sleeps', () async {
    await start();
    await go(AppLifecycleState.paused);
    await show([]);
    quiet.failure = ApiException.offline;
    // The alarm comes every 10 minutes, also when the server is down for hours.
    await phone.wake(isNewNetwork: false);
    expect(phone.awake, isEmpty);
    await phone.wake(isNewNetwork: true);
    expect(phone.awake, [const Duration(minutes: 1)]);
    quiet.failure = null;
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(quiet.sockets, hasLength(2));
  });

  test('losing the screen ends a call, but going elsewhere does not', () async {
    await start();
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await go(AppLifecycleState.paused);
    expect(calls.leaveCount, 0);
    await go(AppLifecycleState.detached);
    expect(calls.leaveCount, 1);
    expect(quiet.sockets, hasLength(1));
  });

  test('is off until the person turns it on', () async {
    device.setChoice('phone_notifications', null);
    final notifications = await start();
    final choices = notifications.phone!;
    expect(phone.isHeld, isFalse);
    await go(AppLifecycleState.paused);
    expect(quiet.sockets, isEmpty);
    await go(AppLifecycleState.resumed);

    await choices.setOn(true);
    expect(phone.questions, 1);
    expect(phone.isHeld, isTrue);
    await choices.setOn(false);
    expect(phone.isHeld, isFalse);
  });

  test('turning it off takes away what is on screen', () async {
    final notifications = await start();
    await go(AppLifecycleState.paused);
    await show([_notice(1001)]);
    await go(AppLifecycleState.resumed);
    expect(system.visible, isNotEmpty);
    await notifications.phone!.setOn(false);
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test('says when the phone stopped it, and goes on as usual', () async {
    final notifications = await start();
    await go(AppLifecycleState.paused);
    phone.stop();
    await pumpEventQueue();
    expect(notifications.phone!.hasStopped, isTrue);
    expect(quiet.socket.isClosed, isTrue);
    expect(live.sockets, hasLength(2));
  });

  test('the lock screen shows no text unless the person wants that', () async {
    final notifications = await start();
    expect(phone.hidesWhenLocked, isTrue);
    notifications.phone!.setShowsWhenLocked(true);
    expect(phone.hidesWhenLocked, isFalse);
  });

  test('a click before there is a screen waits for one', () async {
    final notifications = await start(onScreen: false);
    await show([_notice(5)]);
    system.click(system.visible.keys.single);
    final opened = <String>[];
    notifications.opened.listen((message) => opened.add(message.id));
    await pumpEventQueue();
    expect(opened, ['message-5']);
  });
}
