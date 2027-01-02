import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/game_votes/game_vote.dart';
import 'package:null9/game_votes/vote_notice.dart';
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
    String message = 'm1',
    String kind = 'won',
    Duration left = const Duration(days: 1),
  }) {
    final at = DateTime.now().add(left).toUtc().toIso8601String();
    final isWon = kind == 'won';
    return {
      'id': id,
      'server_id': 's1',
      'server_name': 'nullHybrid',
      'message_id': message,
      'channel_id': 'netcode',
      'channel_name': 'netcode',
      'kind': kind,
      'decide_by': isWon ? null : at,
      'event_id': isWon ? 'e1' : null,
      'game': isWon ? 'Valheim' : null,
      'starts_at': isWon ? at : null,
      'voice_channel_id': isWon ? 'workshop' : null,
      'voice_channel_name': isWon ? 'Workshop' : null,
    };
  }

  Future<void> hear(Json notice) async {
    live.push({'type': 'game_vote_notice', ...notice});
    await pumpEventQueue();
  }

  List<String> titles() => [for (final one in system.visible.values) one.title];

  test('the result shows once, and says when and where', () async {
    await start();
    await hear(notice('n1'));
    final shown = system.visible.values.single;
    expect(shown.title, 'Valheim won the vote');
    expect(shown.body, startsWith('Tomorrow at '));
    expect(shown.body, endsWith('. In Workshop on nullHybrid.'));
    expect(shown.lockedTitle, 'News about a game night');
    expect(shown.lockedBody, isNull);
    expect(
      [for (final one in shown.actions) one.label],
      ['Open', "I'm coming"],
    );
    system.visible.clear();
    await hear(notice('n1'));
    expect(system.visible, isEmpty);
  });

  test('a tie says until when the person can decide', () async {
    await start();
    await hear(notice('n1', kind: 'tie'));
    final shown = system.visible.values.single;
    expect(shown.title, 'Your game night vote has a tie. You decide');
    expect(shown.body, startsWith('Choose before tomorrow, '));
    expect(shown.body, endsWith(', in netcode on nullHybrid.'));
    expect([for (final one in shown.actions) one.label], ['Open']);
  });

  test('the result takes the place of the tie', () async {
    await start();
    await hear(notice('n1', kind: 'tie'));
    await hear(notice('n2'));
    expect(titles(), ['Valheim won the vote']);
  });

  test('a click opens the message', () async {
    await start();
    await hear(notice('n1', kind: 'tie'));
    system.click(system.visible.keys.single);
    expect((await notifications.openedVotes.first).messageId, 'm1');
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test('"I\'m coming" answers without opening anything', () async {
    api.planned = [
      PlannedEvent(
        id: 'e1',
        channelId: 'workshop',
        title: 'Valheim',
        startsAt: DateTime.now(),
      ),
    ];
    await start();
    final opened = <VoteNotice>[];
    final listening = notifications.openedVotes.listen(opened.add);
    addTearDown(listening.cancel);
    await hear(notice('n1'));
    api.failure = const ApiException(ApiProblem.offline, 'Offline.');
    system.press(system.visible.keys.single, 'coming');
    await pumpEventQueue();
    expect(system.visible.values.single.body, contains('not saved'));
    api.failure = null;
    system.press(system.visible.keys.single, 'coming');
    await pumpEventQueue();
    expect(api.log, contains('coming e1 true'));
    expect(system.visible, isEmpty);
    expect(opened, isEmpty);
  });

  test('says nothing with do not disturb, or once it is too late', () async {
    api.notifications = const NotificationSettings(doNotDisturb: true);
    await start();
    await hear(notice('n1'));
    await notifications.store.setDoNotDisturb(false);
    await hear(notice('n2', left: const Duration(minutes: -1)));
    await hear(notice('n3', kind: 'tie', left: const Duration(minutes: -1)));
    expect(system.visible, isEmpty);
  });

  test('hides what it is about if the person wants that', () async {
    device.setChoice('hide_notification_text', true);
    await start();
    await hear(notice('n1'));
    await hear(notice('n2', message: 'm2', kind: 'tie'));
    expect(system.visible, hasLength(2));
    for (final shown in system.visible.values) {
      for (final name in ['Valheim', 'Workshop', 'netcode', 'nullHybrid']) {
        expect('${shown.title} ${shown.body}', isNot(contains(name)));
      }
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
    await hear(notice('n2', message: 'm2', kind: 'tie'));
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

  test('goes once the message is gone, or a channel is lost', () async {
    await start();
    await hear(notice('n1'));
    await hear(notice('n2', message: 'm2', kind: 'tie'));
    final message = api.post('netcode', 'x');
    live.event(
      'message_updated',
      101,
      message: Message(
        id: 'm2',
        channelId: 'netcode',
        seq: message.seq,
        authorId: 'ann',
        authorName: 'Ann',
        body: '',
        nonce: 'n',
        createdAt: message.createdAt,
        isDeleted: true,
      ),
    );
    await pumpEventQueue();
    expect(titles(), ['Valheim won the vote']);
    live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': 102,
      'kind': 'channel_deleted',
      'channel_id': 'workshop',
    });
    api.serverList = [api.serverList.first.withChannels(const [])];
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test('a tie goes once it is decided on another device', () async {
    await start();
    final message = api.post(
      'netcode',
      '',
      gameVote: NewGameVote(
        games: const ['Valheim', 'Rust'],
        times: [DateTime.now().add(const Duration(days: 2))],
        channelId: 'workshop',
        endsAt: DateTime.now(),
      ),
    );
    await hear(notice('n1', message: message.id, kind: 'tie'));
    expect(system.visible, hasLength(1));
    live.event('message_updated', 101, message: message);
    await pumpEventQueue();
    expect(system.visible, isEmpty);
  });

  test(
    'a phone gets them in the background, and takes back old ones',
    () async {
      device.setChoice('phone_notifications', true);
      await start(phone: FakePhone());
      Future<void> say(List<Json> votes) async {
        quiet.push({'notices': <Json>[], 'game_votes': votes});
        await pumpEventQueue();
      }

      await say([notice('n1'), notice('n2', message: 'm2', kind: 'tie')]);
      expect(titles(), hasLength(2));
      await say([notice('n1')]);
      expect(titles(), ['Valheim won the vote']);
      // The server leaves the list out when there is nothing.
      quiet.push({'notices': <Json>[]});
      await pumpEventQueue();
      expect(system.visible, isEmpty);
    },
  );
}
