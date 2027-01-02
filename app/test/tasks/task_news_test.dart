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
import 'package:null9/tasks/task_news.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';
import '../notifications/fake_phone.dart';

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

  Future<void> start({FakePhone? phone, int? connectsWith = 100}) async {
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
    if (connectsWith != null) {
      live.ready({'s1': connectsWith});
      await pumpEventQueue();
    }
  }

  String give([String title = 'Try the fix']) => api.tasks
      .add(
        title,
        channelId: 'releases',
        by: benId,
        assignedTo: 'ann',
        isNew: true,
      )
      .id;

  Future<void> tell(String id) async {
    live.push({
      'type': 'task_given',
      'server_id': 's1',
      'channel_id': 'releases',
      'task_id': id,
    });
    await pumpEventQueue();
  }

  List<String> cards() => [
    for (final task in notifications.taskNews!.cards) task.title,
  ];

  test('someone who looks at another app gets a notification', () async {
    await start();
    final id = give();
    await tell(id);
    final notice = system.visible.values.single;
    expect(notice.title, 'Ben gave you a task · #releases · nullHybrid');
    expect(notice.body, 'Try the fix');
    final clicked = <String>[];
    notifications.openedTasks.listen((task) => clicked.add(task.id));
    system.click(system.visible.keys.single);
    await pumpEventQueue();
    expect(clicked, [id]);
    live.push({'type': 'task_seen', 'task_id': id});
    await pumpEventQueue();
    expect(system.visible, isEmpty);
    expect(cards(), isEmpty);
  });

  test('someone who looks at Null9 gets only the card', () async {
    isInFront = true;
    await start();
    await tell(give());
    expect(system.visible, isEmpty);
    expect(cards(), ['Try the fix']);
  });

  test('someone who looks at the list gets neither', () async {
    isInFront = true;
    await start();
    app.session!.tasks.listed = 'releases';
    await tell(give());
    expect(cards(), isEmpty);
    app.session!.tasks.listed = null;
    await tell(give());
    expect(cards(), hasLength(1));
  });

  test('the text stays out where the person wants that', () async {
    await start();
    notifications.store.setHideText(true);
    await tell(give());
    expect(system.visible.values.single.body, 'Open Null9 to see it.');
  });

  test('each task is told once, also after a restart', () async {
    final id = give();
    await start();
    expect(cards(), ['Try the fix']);
    notifications.taskNews!.later();
    await pumpEventQueue();
    expect(system.visible, isEmpty);

    live = FakeLive();
    await start();
    expect(cards(), isEmpty);

    // Given anew after it was handed back.
    live.push({'type': 'task_seen', 'task_id': id});
    api.tasks.edit(id, by: 'ann', assignedTo: (null,));
    api.tasks.edit(id, by: benId, assignedTo: ('ann',));
    await tell(id);
    expect(cards(), ['Try the fix']);
  });

  test('do not disturb and a quiet channel hold it back', () async {
    api.notifications = const NotificationSettings(doNotDisturb: true);
    await start();
    await tell(give());
    expect(cards(), isEmpty);
    // It comes once the person can be disturbed again.
    api.notifications = const NotificationSettings();
    live.push({'type': 'notifications_changed'});
    await pumpEventQueue();
    expect(cards(), ['Try the fix']);
    notifications.taskNews!.later();

    api.notifications = const NotificationSettings(
      channels: {'releases': NotifyLevel.nothing},
    );
    live.push({'type': 'notifications_changed'});
    await pumpEventQueue();
    await tell(give('Quiet'));
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
  });

  test('someone who is blocked tells nothing', () async {
    api.whispers = const WhisperChoices(blocked: {benId});
    await start();
    await tell(give());
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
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
    await tell(give());
    expect(cards(), isEmpty);
    expect(system.visible, isEmpty);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await pumpEventQueue();
    expect(cards(), ['Try the fix']);
  });

  test('a task that was seen or taken back meanwhile is not told', () async {
    await start();
    final id = give();
    api.tasks.edit(id, by: benId, assignedTo: (null,));
    await tell(id);
    expect(cards(), isEmpty);
  });

  test('nothing is asked or told without the switch', () async {
    device.triesLater = false;
    final id = give();
    await start();
    await tell(id);
    expect(cards(), isEmpty);
    expect(api.log, isNot(contains('my tasks')));
  });

  group('a phone in the background', () {
    Json quietly(String id, {String title = 'Try the fix'}) => {
      'task_id': id,
      'server_id': 's1',
      'server_name': 'Home',
      'channel_id': 'releases',
      'channel_name': 'releases',
      'given_by_name': 'Ben',
      'title': title,
    };

    Future<void> show(List<Json> tasks) async {
      quiet.push({'notices': <Json>[], if (tasks.isNotEmpty) 'tasks': tasks});
      await pumpEventQueue();
    }

    setUp(() async {
      binding
        ..resetInternalState()
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await start(phone: FakePhone());
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await pumpEventQueue();
    });

    test('shows what the server sends, and nothing twice', () async {
      await show([quietly('a')]);
      expect(system.visible.values.single.alerts, isTrue);
      await show([quietly('a', title: 'Better words')]);
      final notice = system.visible.values.single;
      expect((notice.body, notice.alerts), ('Better words', false));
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

  test('only the newest told tasks are remembered', () {
    final told = ToldOnce.tasks(device);
    for (var i = 0; i < 250; i++) {
      told.add('$i');
    }
    expect(told.contains('49'), isFalse);
    expect(told.contains('50'), isTrue);
    told.remove('50');
    expect(told.contains('50'), isFalse);
  });
}
