import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/priority_speakers.dart';
import 'package:null9/state/session.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late Session session;
  late Settings settings;
  late PrioritySpeakers priority;

  setUp(() async {
    api = FakeNull9Api();
    live = FakeLive();
    calls = FakeCallService();
    final voice = voiceFor(calls);
    session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: api.account,
      connectLive: live.connect,
      voice: voice,
      onEnded: (_) {},
    );
    settings = Settings(FakeSettingsStore());
    priority = PrioritySpeakers(session, settings);
    addTearDown(() {
      priority.dispose();
      session.dispose();
      voice.dispose();
    });
    session.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  });

  Future<void> join() async {
    await session.joinCall(
      session.server!.channels.firstWhere((one) => one.id == 'workshop'),
    );
    await pumpEventQueue();
  }

  Future<void> tell(Set<String> speakers, {String channel = 'workshop'}) {
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': const <String>[],
      'calls': {
        channel: {
          for (final id in ['ann', benId])
            id: {'priority': speakers.contains(id)},
        },
      },
    });
    return pumpEventQueue();
  }

  test('come from the server, for the call that this device is in', () async {
    await tell({benId});
    expect(calls.prioritySpeakers, isEmpty);
    await join();
    expect(calls.prioritySpeakers, {benId});
    expect(calls.othersDuringPriority, closeTo(0.4, 1e-9));
    expect((priority.isOne(benId), priority.isOn), (true, false));
    await tell({benId}, channel: 'elsewhere');
    expect(calls.prioritySpeakers, isEmpty);
    await tell({benId});
    expect(calls.prioritySpeakers, {benId});
    await session.leaveCall();
    expect(calls.prioritySpeakers, isEmpty);
  });

  test('are as loud or quiet as this person wants', () async {
    priority.choices.quieter = 0.9;
    expect(calls.othersDuringPriority, closeTo(0.1, 1e-9));
    priority.choices.isFollowing = false;
    expect(calls.othersDuringPriority, 1);
    priority.choices.isFollowing = true;
    expect(calls.othersDuringPriority, closeTo(0.1, 1e-9));
    settings.setChoice('priority.quieter', 900);
    expect(calls.othersDuringPriority, 0);
  });

  test('are explained once, and not to someone who does not follow', () async {
    await join();
    await tell({'ann'});
    // They know that they are one themselves.
    expect(priority.toExplain, isNull);
    await tell({'ann', benId});
    expect(priority.toExplain, 'Ben');
    priority.choices.isFollowing = false;
    expect(priority.toExplain, isNull);
    priority.choices.isFollowing = true;
    priority.choices.learn();
    expect(priority.toExplain, isNull);
  });

  test('can be turned on and off faster than the server tells', () async {
    expect(await priority.toggle(), isNull);
    await join();
    api.log.clear();
    await priority.toggle();
    await priority.toggle();
    expect(api.log, ['priority workshop true', 'priority workshop false']);
    // Only the server decides who is one.
    expect(priority.isOn, isFalse);
    await tell({'ann'});
    expect(priority.isOn, isTrue);
  });

  test('say what went wrong, and can be tried again', () async {
    await join();
    api.failure = ApiException.offline;
    expect(await priority.toggle(), ApiException.offline.message);
    api.failure = null;
    api.log.clear();
    expect(await priority.toggle(), isNull);
    expect(api.log, ['priority workshop true']);
  });
}
