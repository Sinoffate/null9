import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/stand_ins/models.dart';
import 'package:null9/stand_ins/stand_in_news.dart';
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
import 'samples.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late FakeNull9Api api;
  late FakeLive live;
  late FakeLive quiet;
  late FakeNotices system;
  late Settings device;
  late AppModel app;
  late AppNotifications notifications;
  var isRunning = false;

  setUp(() {
    api = FakeNull9Api()..token = 'token';
    live = FakeLive();
    quiet = FakeLive();
    device = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
  });

  void stop() {
    if (!isRunning) return;
    isRunning = false;
    notifications.dispose();
    app.dispose();
  }

  Future<void> start({FakePhone? phone}) async {
    system = FakeNotices();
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
      connectLive: (_, _) => live.connect(),
    );
    notifications = AppNotifications(
      app: app,
      device: device,
      system: system,
      phone: phone,
      connectQuiet: (_, _, {required withStreams}) => quiet.connect(),
    );
    isRunning = true;
    await app.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  }

  tearDown(stop);

  void owns(int daysLeft) => api.standIns.list = StandInList(
    standIns: [
      standIn(StandInPart.owner, StandInPhase.stepping, daysLeft: daysLeft),
    ],
  );

  Future<void> changed() async {
    live.push({'type': 'stand_ins_changed', 'server_id': 's1'});
    await pumpEventQueue();
  }

  List<String> titles() => [
    for (final notice in system.visible.values) notice.title,
  ];

  test(
    'the owner hears of it at once, every 3 days and on the last day',
    () async {
      owns(14);
      await start();
      expect(titles(), ['Mako gets nullHybrid in 14 days']);
      final heard = <int>[];
      for (var left = 14; left > 0; left--) {
        system.visible.clear();
        owns(left);
        await changed();
        if (system.visible.isNotEmpty) heard.add(left);
      }
      expect(heard, [11, 8, 5, 2, 1]);
      expect(titles(), ['Mako gets nullHybrid within a day']);
    },
  );

  test(
    'they hear it once, also after a restart, and again the next time',
    () async {
      owns(14);
      await start();
      expect(system.visible, hasLength(1));
      stop();
      await start();
      expect(system.visible, isEmpty);

      api.standIns.list = const StandInList();
      await changed();
      owns(14);
      await changed();
      expect(system.visible, hasLength(1));
    },
  );

  test('it goes away once the owner is back', () async {
    owns(5);
    await start();
    expect(system.visible, hasLength(1));
    api.standIns.list = StandInList(
      standIns: [
        standIn(
          StandInPart.owner,
          StandInPhase.waiting,
          ended: StandInEnd.ownerIsBack,
          isNews: true,
        ),
      ],
    );
    await changed();
    expect(system.visible, isEmpty);
  });

  test('a failed look takes nothing away', () async {
    owns(5);
    await start();
    api.standIns.unreachable = ApiException.offline;
    await changed();
    expect(system.visible, hasLength(1));
    expect(app.session!.standIns.hasFailed, isTrue);
  });

  test(
    'do not disturb and the switch hold nothing back from the owner',
    () async {
      api.notifications = api.notifications.copyWith(doNotDisturb: true);
      device.triesLater = false;
      owns(5);
      await start();
      expect(titles(), ['Mako gets nullHybrid in 5 days']);
    },
  );

  test('a question waits for the switch', () async {
    device.triesLater = false;
    api.standIns.list = StandInList(
      standIns: [
        standIn(StandInPart.standIn, StandInPhase.asked, daysLeft: 14),
      ],
    );
    await start();
    expect(system.visible, isEmpty);
    device.triesLater = true;
    await pumpEventQueue();
    expect(titles(), ['Mako asks you to be the stand-in']);
  });

  test('others who can see the screen read no names', () async {
    api.standIns.list = StandInList(
      standIns: [
        standIn(StandInPart.owner, StandInPhase.stepping, daysLeft: 5),
      ],
      waysBack: const [
        WayBack(
          serverId: 's2',
          serverName: 'Raids',
          oldOwner: ann,
          newOwner: mako,
          daysLeft: 30,
          isNews: true,
        ),
      ],
    );
    await start();
    expect(titles(), [
      'Mako gets nullHybrid in 5 days',
      'Raids belongs to Mako now',
    ]);
    for (final notice in system.visible.values) {
      expect(notice.lockedTitle, 'A server of yours needs you');
      expect(notice.isPrivate, isTrue);
    }
    StreamerMode.setUse(device, StreamerModeUse.always);
    await pumpEventQueue();
    expect(titles(), ['A server of yours needs you']);
    StreamerMode.setUse(device, StreamerModeUse.never);
    await pumpEventQueue();
    expect(titles(), contains('Raids belongs to Mako now'));
  });

  test('says what each side has to know', () {
    List<String> of(StandIn one) => [
      for (final news in StandInNews.of(
        StandInList(standIns: [one]),
        ownId: 'ann',
      ))
        news.title,
    ];
    final (mine, steps) = (StandInPart.standIn, StandInPhase.stepping);
    expect(of(standIn(mine, steps, daysLeft: 14)), [
      'You are stepping in for Mako',
    ]);
    StandIn ended(StandInPart part, StandInEnd how) =>
        standIn(part, StandInPhase.waiting, ended: how, isNews: true);
    expect(of(ended(mine, StandInEnd.ownerIsBack)), ['Mako is back']);
    expect(of(ended(mine, StandInEnd.startedAnew)), [
      'Stepping in was called off',
    ]);
    expect(of(ended(mine, StandInEnd.calledOff)), isEmpty);
    expect(of(ended(StandInPart.owner, StandInEnd.ownerIsBack)), isEmpty);
    expect(of(standIn(mine, StandInPhase.waiting, canStepIn: true)), isEmpty);
    expect(of(standIn(StandInPart.administrator, steps, daysLeft: 3)), isEmpty);
  });

  test('a phone hears it from the server while the app is closed', () async {
    device.setChoice('phone_notifications', true);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await start(phone: FakePhone());
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await pumpEventQueue();
    Future<void> tell(List<Map<String, Object?>>? standIns) async {
      quiet.push({'notices': <Object>[], 'stand_ins': ?standIns});
      await pumpEventQueue();
    }

    Map<String, Object?> wanted(int days) => {
      'server_id': 's1',
      'server_name': 'nullHybrid',
      'kind': 'owner_wanted',
      'name': 'Mako',
      'days_left': days,
    };

    await tell([
      wanted(14),
      {...wanted(1), 'kind': 'from_the_future'},
    ]);
    expect(titles(), ['Mako gets nullHybrid in 14 days']);
    final clicked = <StandInNews>[];
    notifications.openedStandIns.listen(clicked.add);
    system.click(system.visible.keys.single);
    await pumpEventQueue();
    expect(clicked.single.serverId, 's1');
    expect(api.standIns.timesHere, 0, reason: 'nobody used the app yet');

    system.visible.clear();
    await tell([wanted(14)]);
    expect(system.visible, isEmpty);
    await tell([wanted(11)]);
    expect(titles(), ['Mako gets nullHybrid in 11 days']);
    // Without any, the server leaves them out.
    await tell(null);
    expect(system.visible, isEmpty);
  });
}
