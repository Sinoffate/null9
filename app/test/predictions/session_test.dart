import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/watching.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';
import '../voice_input/fake_microphone.dart';
import 'samples.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;

  Future<Session> start({bool triesLater = true}) async {
    api = FakeNull9Api();
    live = FakeLive();
    calls = FakeCallService();
    final session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: FakeNull9Api.ann,
      connectLive: live.connect,
      voice: voiceFor(calls, test: FakeTest()),
      triesLater: () => triesLater,
      onEnded: (_) {},
    );
    addTearDown(session.dispose);
    session.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
    return session;
  }

  Future<void> join(Session session) async {
    await session.joinCall(
      session.server!.channels.firstWhere((one) => one.id == 'workshop'),
    );
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await pumpEventQueue();
  }

  Future<void> hear(Json prediction) async {
    live.push({
      'type': 'prediction_changed',
      'server_id': 's1',
      'channel_id': 'workshop',
      'prediction': prediction,
    });
    await pumpEventQueue();
  }

  List<String> loads() => [
    for (final asked in api.log)
      if (asked.startsWith('predictions ')) asked,
  ];

  test('follows the predictions of the call, until it is left', () async {
    final session = await start();
    await join(session);
    expect(loads(), ['predictions workshop']);
    await hear(predictionJson());
    expect(session.predictions.inCall('workshop')!.guessed, 4);
    await hear(predictionJson({'answers': 'many'}));
    expect(session.predictions.inCall('workshop'), isNotNull);
    await session.leaveCall();
    expect(session.predictions.inCall('workshop'), isNull);
  });

  test('asks again after a new connection, and when much was missed', () async {
    final session = await start();
    await join(session);
    live.push({'type': 'resync', 'server_id': 's1', 'seq': 200});
    await pumpEventQueue();
    expect(loads(), hasLength(2));
    live.ready({'s1': 200});
    await pumpEventQueue();
    expect(loads(), hasLength(3));
  });

  test('follows those beside a stream that this device sends', () async {
    final session = await start();
    calls.watching.state.value = const WatchState(
      own: OwnShareState(channelId: 'workshop', streamId: 'm1'),
    );
    await pumpEventQueue();
    expect(loads(), ['predictions workshop']);
    await hear(predictionJson({'in_call': false, 'stream_id': 'm1'}));
    expect(session.predictions.onStream('m1'), isNotNull);
    expect(session.predictions.inCall('workshop'), isNull);
  });

  test('nobody notices them before their release', () async {
    final session = await start(triesLater: false);
    await join(session);
    await hear(predictionJson());
    expect(loads(), isEmpty);
    expect(session.predictions.inCall('workshop'), isNull);
  });
}
