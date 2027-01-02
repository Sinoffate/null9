import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/incidents/incident.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late Session session;
  var triesLater = true;
  var seq = 1000;

  setUp(() {
    triesLater = true;
    api = FakeNull9Api()
      ..memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'ben', username: 'ben', displayName: 'Ben'),
        Member(id: 'mako', username: 'mako', displayName: 'Mako'),
      ]
      ..serverList = [
        ServerDetails(
          id: 's1',
          name: 'nullHybrid',
          seq: 100,
          permissions: const {'open_incidents'},
          hasIncidents: true,
          channels: [
            for (final id in ['netcode', 'raids'])
              Channel(
                id: id,
                name: id,
                kind: ChannelKind.text,
                permissions: FakeNull9Api.everything,
              ),
          ],
        ),
      ];
    live = FakeLive();
    session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: FakeNull9Api.ann,
      connectLive: live.connect,
      voice: voiceFor(FakeCallService()),
      onEnded: (_) {},
      triesLater: () => triesLater,
    );
    addTearDown(() => session.dispose());
  });

  Future<void> start() async {
    session.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  }

  int asked(String id) =>
      api.log.where((line) => line == 'incident $id').length;

  Future<void> changed(String id) {
    live.event(
      'incident_changed',
      ++seq,
      incident: (channel: 'text-$id', incident: id),
    );
    return pumpEventQueue();
  }

  test('opens the channels once, and goes there', () async {
    await start();
    api.incidents.losesNextAnswer = true;
    Future<void> open() => session.openIncident(
      's1',
      line: 'Minecraft is down',
      roleId: 'crew',
      inCharge: 'ann',
      nonce: 'n1',
    );
    await expectLater(open(), throwsA(isA<ApiException>()));
    expect(session.channel!.id, 'netcode');
    await open();
    expect(api.incidents.all, hasLength(1));
    expect(session.channel!.id, 'text-i1');
    final open0 = session.brokenNow.single;
    expect((open0.text.id, open0.voice!.id), ('text-i1', 'voice-i1'));
  });

  test('knows who may open one, and what is open', () async {
    api.incidents
      ..add('Minecraft is down')
      ..add('The website is slow').endedAt = DateTime.now();
    api.incidents.tellChannels();
    await start();
    expect(session.mayOpenIncidents, isTrue);
    expect(
      [for (final one in session.brokenNow) one.text.name],
      ['Minecraft is down'],
    );
    triesLater = false;
    expect(session.mayOpenIncidents, isFalse);
    expect(session.brokenNow, isEmpty);
  });

  test('keeps the timeline up to date while it shows', () async {
    final broken = api.incidents.add('Minecraft is down');
    await start();
    final store = session.incidents;
    expect(store.of('i1'), isNull);
    store.show('i1');
    await pumpEventQueue();
    expect(store.of('i1')!.entries, hasLength(1));
    api.incidents.note(broken, EntryKind.words, by: 'mako', words: 'Disk full');
    await changed('i1');
    expect(store.of('i1')!.entries, hasLength(2));

    store.hide('i1');
    final before = asked('i1');
    await changed('i1');
    expect(asked('i1'), before);
    store.show('i1');
    await pumpEventQueue();
    expect(asked('i1'), before + 1);

    // What was missed during a lost connection is asked for again.
    live.push({'type': 'resync', 'server_id': 's1', 'seq': ++seq});
    await pumpEventQueue();
    expect(asked('i1'), before + 2);
  });

  test('forgets what this person may not see any more', () async {
    api.incidents.add('Minecraft is down');
    await start();
    session.incidents.show('i1');
    await pumpEventQueue();
    api.incidents.failure = ApiException.offline;
    await changed('i1');
    expect(session.incidents.of('i1'), isNotNull);
    expect(session.incidents.hasFailed('i1'), isTrue);
    api.incidents.failure = const ApiException(ApiProblem.notFound, 'Gone.');
    await changed('i1');
    expect(session.incidents.of('i1'), isNull);
    session.incidents.hide('i1');
  });

  test('takes over from whoever the person saw in charge', () async {
    final broken = api.incidents.add('Minecraft is down');
    await start();
    session.incidents.show('i1');
    await pumpEventQueue();
    broken.inCharge = 'ben';
    final seen = session.incidents.of('i1')!.incident;
    await expectLater(
      session.incidents.takeOver(seen),
      throwsA(isA<ApiException>()),
    );
    // It is asked for again, so that the person sees who it is.
    await pumpEventQueue();
    final now = session.incidents.of('i1')!.incident;
    expect(now.inCharge, 'ben');
    await session.incidents.takeOver(now);
    await pumpEventQueue();
    expect(session.incidents.of('i1')!.incident.inCharge, 'ann');
    session.incidents.hide('i1');
  });

  test('ends it once, also when an answer is lost', () async {
    api.incidents.add('Minecraft is down');
    await start();
    api.incidents.losesNextAnswer = true;
    await expectLater(
      session.endIncident('i1', writeUpId: 'm1'),
      throwsA(isA<ApiException>()),
    );
    await session.endIncident('i1', writeUpId: 'm1');
    expect(api.incidents.writeUps, {'i1': 'm1'});
    expect(session.brokenNow, isEmpty);
    expect(session.channelHere('text-i1')!.may('send_messages'), isFalse);
    await session.openAgain('i1');
    expect(session.brokenNow, hasLength(1));
  });

  test('is seen on every device', () async {
    api.incidents.add('Minecraft is down', isNew: true);
    await start();
    expect(session.channelHere('text-i1')!.incident!.isNew, isTrue);
    live.push({'type': 'incident_seen', 'incident_id': 'i1'});
    await pumpEventQueue();
    expect(session.channelHere('text-i1')!.incident!.isNew, isFalse);
  });

  test('looking at its channel is enough to have seen it', () async {
    api.incidents.add('Minecraft is down', isNew: true);
    await start();
    final channel = session.channelHere('text-i1')!;
    await session.seeIncident(channel);
    await session.seeIncident(channel);
    expect(api.log.where((line) => line == 'seen incident i1'), hasLength(1));
    expect(session.channelHere('text-i1')!.incident!.isNew, isFalse);
  });
}
