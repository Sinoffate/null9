import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/notifications/phone_notifications.dart';
import 'package:null9/screens/parts.dart' show Avatar;
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/voice_widgets/voice_widgets.dart';
import 'package:null9/voice_widgets/widget_system.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_phone.dart';
import 'fake_widgets.dart';

const _placed = PlacedWidget(
  id: 7,
  serverId: 's1',
  channelIds: ['lounge', 'workshop'],
);

Json _presence(Map<String, List<String>> calls) => {
  'type': 'presence',
  'server_id': 's1',
  'online': ['ann'],
  'calls': {
    for (final MapEntry(:key, :value) in calls.entries)
      key: {for (final id in value) id: <String, Object?>{}},
  },
};

Json _person(String id, String name) => {
  'name': name,
  'colour': Avatar.colourOf(id).toARGB32(),
};

class _World {
  _World(this.time, {bool isSignedIn = true, bool tries = true, bool on = true})
    : settings = Settings(FakeSettingsStore())
        ..isTestVersion = true
        ..triesLater = tries
        ..setChoice('phone_notifications', on) {
    TestWidgetsFlutterBinding.instance.resetInternalState();
    go(AppLifecycleState.resumed);
    api.addLounge();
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
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
    );
    phone = PhoneNotifications(
      phone: FakePhone(),
      device: settings,
      connect: (_, _, {required withStreams}) => quiet.connect(),
      onNotices: (_, _) {},
      onEvents: (_) {},
      onVotes: (_) {},
      onNewcomers: (_, _) {},
      onTurnedOff: () {},
    );
    app.addListener(() {
      if (!app.isStarting) phone.use(app.session);
    });
    widgets = VoiceWidgets(
      app: app,
      settings: settings,
      phone: phone,
      system: system,
      now: () => _start.add(time.elapsed),
    );
    app.start();
    time.flushMicrotasks();
  }

  static final _start = DateTime(2026, 12, 30, 14);

  final FakeAsync time;
  final Settings settings;
  final api = FakeNull9Api()..token = 'token';
  final live = FakeLive();
  final quiet = FakeLive();
  final calls = FakeCallService();
  final system = FakeWidgets();
  late final AppModel app;
  late final PhoneNotifications phone;
  late final VoiceWidgets widgets;

  void go(AppLifecycleState state) {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);
    time.flushMicrotasks();
  }

  void place([List<PlacedWidget> placed = const [_placed]]) {
    system.listener.onPlaced(placed);
    time.flushMicrotasks();
  }

  void use(bool isInUse) {
    system.listener.onInUse(isInUse);
    time.flushMicrotasks();
  }

  void hear(Map<String, List<String>> calls) {
    live.push(_presence(calls));
    time.flushMicrotasks();
  }

  void ready() {
    live.ready({'s1': 100});
    time.flushMicrotasks();
  }

  void answer(Json calls) {
    quiet.push({'calls': calls});
    time.flushMicrotasks();
  }

  void leave() => go(AppLifecycleState.paused);

  void close() {
    widgets.dispose();
    phone.dispose();
    app.dispose();
    time.flushMicrotasks();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void check(
    String what,
    void Function(_World world) run, {
    bool isSignedIn = true,
    bool tries = true,
    bool on = true,
  }) => test(
    what,
    () => fakeAsync((time) {
      final world = _World(time, isSignedIn: isSignedIn, tries: tries, on: on);
      run(world);
      world.close();
    }),
  );

  check('is only offered to people who try what comes later', tries: false, (
    world,
  ) {
    world
      ..place()
      ..use(true)
      ..ready()
      ..hear({
        'workshop': ['ann'],
      });
    expect(world.system.offers, [false]);
    expect(world.system.calls, isEmpty);
    world.settings.triesLater = true;
    world.settings.triesLater = false;
    expect(world.system.offers, [false, true, false]);
  });

  check('shows the channels in the order of the list, as they are now', (
    world,
  ) {
    world.place();
    expect(world.system.picture, {
      'isSignedIn': true,
      'staysConnected': true,
      'showsNumbers': false,
      'widgets': [
        {
          'id': 7,
          'server': 'nullHybrid',
          'channels': [
            {'id': 'workshop', 'name': 'Workshop'},
            {'id': 'lounge', 'name': 'Lounge'},
          ],
        },
      ],
    });
    // One that they can't see any more goes away.
    world.place(const [
      PlacedWidget(id: 7, serverId: 's1', channelIds: ['staff', 'lounge']),
      PlacedWidget(id: 8, serverId: 'gone', channelIds: ['x']),
    ]);
    final [first, second] = world.system.picture['widgets'] as List;
    expect((first as Json)['channels'], [
      {'id': 'lounge', 'name': 'Lounge'},
    ]);
    expect(second, {'id': 8, 'channels': isEmpty});
  });

  check('knows who is there while the app is connected', (world) {
    world
      ..place()
      ..use(true)
      ..ready();
    expect(world.system.calls, isEmpty);
    world.hear({
      'workshop': [benId, 'ann'],
      'elsewhere': ['ann'],
    });
    final both = {
      'workshop': {
        'count': 2,
        'people': [_person('ann', 'Ann'), _person(benId, 'Ben')],
      },
    };
    expect(world.system.calls, [both]);

    // Says again that it is right, once a minute.
    world.time.elapse(const Duration(seconds: 59));
    expect(world.system.calls, hasLength(1));
    world.time.elapse(const Duration(seconds: 2));
    expect(world.system.calls, [both, both]);
    world.hear({});
    expect(world.system.calls.last, isEmpty);

    // Nobody looks.
    final told = world.system.calls.length;
    world
      ..use(false)
      ..hear({
        'workshop': ['ann'],
      })
      ..time.elapse(const Duration(minutes: 5));
    expect(world.system.calls, hasLength(told));
  });

  check('says who is a guest', (world) {
    world
      ..place()
      ..use(true)
      ..ready();
    world.live.push({
      ..._presence({
        'workshop': ['ann', 'gus'],
      }),
      'guests': {
        'workshop': {
          'gus': {
            'name': 'Gus',
            'guest_of': 'ann',
            'may_speak': true,
            'expires_at': '2030-12-30T22:20:00Z',
          },
        },
      },
    });
    world.time.flushMicrotasks();
    expect(world.system.calls.last, {
      'workshop': {
        'count': 2,
        'people': [_person('ann', 'Ann'), _person('gus', 'Gus (guest)')],
      },
    });
  });

  check('asks once a minute in the background, while the phone is in use', (
    world,
  ) {
    world
      ..place()
      ..ready()
      ..leave();
    final socket = world.quiet.socket;
    world.time.elapse(const Duration(hours: 1));
    expect(socket.sent, isEmpty);

    world.use(true);
    final question = {
      'calls': {
        'channels': ['lounge', 'workshop'],
        'names': true,
      },
    };
    expect(socket.sent, [question]);
    world.answer({
      'workshop': {
        'count': 5,
        'people': [
          {'user_id': benId, 'name': 'Ben'},
          {'user_id': 'gus', 'name': 'Gus', 'is_guest': true},
        ],
      },
    });
    expect(world.system.calls, [
      {
        'workshop': {
          'count': 5,
          'people': [_person(benId, 'Ben'), _person('gus', 'Gus (guest)')],
        },
      },
    ]);
    // Looking again soon asks nothing.
    world
      ..use(false)
      ..time.elapse(const Duration(seconds: 30))
      ..use(true);
    expect(socket.sent, hasLength(1));
    world.time.elapse(const Duration(seconds: 31));
    expect(socket.sent, [question, question]);
    world.answer({});
    expect(world.system.calls.last, isEmpty);
  });

  check('sends nothing without a widget', (world) {
    world
      ..ready()
      ..leave()
      ..use(true)
      ..time.elapse(const Duration(minutes: 5));
    expect(world.quiet.socket.sent, isEmpty);
    expect(world.system.calls, isEmpty);
  });

  check('connects again if the server stops answering', (world) {
    world
      ..place()
      ..ready()
      ..leave()
      ..use(true)
      ..answer({})
      ..time.elapse(const Duration(minutes: 1));
    expect(world.quiet.sockets, hasLength(1));
    expect(world.quiet.socket.sent, hasLength(2));
    world.time.elapse(const Duration(seconds: 10));
    expect(world.quiet.sockets, hasLength(2));
    expect(world.quiet.socket.sent, hasLength(1));
    // Not over and over.
    world.time.elapse(const Duration(seconds: 50));
    expect(world.quiet.sockets, hasLength(2));
  });

  check('puts up with a server that is too old to answer', (world) {
    world
      ..place()
      ..ready()
      ..leave()
      ..use(true)
      ..time.elapse(const Duration(minutes: 5));
    expect(world.quiet.sockets, hasLength(1));
    expect(world.system.calls, isEmpty);
  });

  check('tries at once to connect when someone looks', (world) {
    world
      ..place()
      ..ready()
      ..quiet.failure = const SocketException('offline')
      ..leave()
      ..time.elapse(const Duration(minutes: 20));
    world.quiet.failure = null;
    final before = world.quiet.attempts;
    world.use(true);
    expect(world.quiet.attempts, before + 1);
    expect(world.quiet.socket.sent, hasLength(1));
  });

  check('shows numbers if the person or streamer mode wants that', (world) {
    world
      ..place()
      ..use(true)
      ..ready()
      ..hear({
        'workshop': [benId, 'ann'],
      });
    world.system.listener.onShowsNumbers(true);
    expect(world.system.picture['showsNumbers'], isTrue);
    final number = {
      'workshop': {'count': 2, 'people': isEmpty},
    };
    expect(world.system.calls.last, number);
    // What the app knew until now holds for the rest of the minute.
    world.leave();
    expect(world.quiet.socket.sent, isEmpty);
    world.time.elapse(const Duration(minutes: 1));
    expect((world.quiet.socket.sent.single! as Json)['calls'], {
      'channels': ['lounge', 'workshop'],
      'names': false,
    });
    // Names that come all the same go nowhere.
    world.answer({
      'workshop': {
        'count': 2,
        'people': [
          {'user_id': benId, 'name': 'Ben'},
        ],
      },
    });
    expect(world.system.calls.last, number);

    world.system.listener.onShowsNumbers(false);
    expect(world.system.picture['showsNumbers'], isFalse);
    StreamerMode.setUse(world.settings, StreamerModeUse.always);
    expect(world.system.picture['showsNumbers'], isTrue);
  });

  check('says what it needs', on: false, (world) {
    world
      ..place()
      ..use(true);
    expect(world.system.picture['staysConnected'], isFalse);
    world.app.signOut();
    world.time.flushMicrotasks();
    expect(world.system.picture['isSignedIn'], isFalse);
    expect(world.system.picture['widgets'], isEmpty);
  });

  check('offers the voice channels, and connects for as long as that takes', (
    world,
  ) {
    world
      ..ready()
      ..leave();
    final sockets = world.live.sockets.length;
    world.system.listener.onChoosing(true);
    world.time.flushMicrotasks();
    expect(world.live.sockets, hasLength(sockets + 1));
    Json? choices;
    world.system.listener.onChoices().then((all) => choices = all);
    world.time.flushMicrotasks();
    expect(choices, {
      'isSignedIn': true,
      'isReachable': true,
      'showsNumbers': false,
      'staysConnected': true,
      'servers': [
        {
          'id': 's1',
          'name': 'nullHybrid',
          'channels': [
            {'id': 'workshop', 'name': 'Workshop', 'isTemporary': false},
            {'id': 'lounge', 'name': 'Lounge', 'isTemporary': false},
          ],
        },
      ],
    });
    world.system.listener.onChoosing(false);
    world.time.flushMicrotasks();
    expect(world.live.socket.isClosed, isTrue);
  });

  check('says that someone has to sign in first', isSignedIn: false, (world) {
    Json? choices;
    world.system.listener.onChoices().then((all) => choices = all);
    world.time.flushMicrotasks();
    expect(choices?['isSignedIn'], isFalse);
  });

  check('forgets a press that nothing came of', (world) {
    const press = JoinFromWidget(serverId: 's1', channelId: 'lounge');
    world.system.listener.onPress(press);
    expect(world.widgets.press, press);
    world.time.elapse(const Duration(seconds: 31));
    expect(world.widgets.press, isNull);
  });
}
