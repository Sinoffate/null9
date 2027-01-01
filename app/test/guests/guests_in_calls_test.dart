import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/control/commands.dart';
import 'package:null9/guests/models.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/state/settings.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';

/// Guests as the members of a server see them.
void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late FakeSecretStore list;
  late Session session;
  var isElsewhere = false;

  setUp(() async {
    isElsewhere = false;
    api = FakeNull9Api();
    live = FakeLive();
    calls = FakeCallService();
    list = FakeSecretStore();
    session = Session(
      knownDevices: KnownDevices(list, shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: FakeNull9Api.ann,
      connectLive: live.connect,
      voice: voiceFor(calls),
      onEnded: (_) {},
      isCallElsewhere: () => isElsewhere,
    );
    addTearDown(() => session.dispose());
    session.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  });

  Future<void> presence(Json guests) async {
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', benId],
      'calls': {
        'workshop': {
          benId: <String, Object?>{},
          for (final id in guests.keys) id: <String, Object?>{},
        },
      },
      if (guests.isNotEmpty) 'guests': {'workshop': guests},
    });
    await pumpEventQueue();
  }

  const gus = {
    'name': 'Gus',
    'guest_of': 'ann',
    'may_speak': true,
    'expires_at': '2026-12-30T22:20:00Z',
  };

  test('have a name and a mark, and members have none', () async {
    await presence({'gus': gus});
    expect(session.nameOf('gus'), 'Gus');
    expect(session.currentNameOf('gus'), 'Gus');
    final sign = session.guestSignOf('gus')!;
    expect(sign.text, 'Guest of Ann');
    expect(sign.until!.toUtc(), DateTime.utc(2026, 12, 30, 22, 20));
    expect(session.guestSignOf(benId), isNull);
    expect(session.guestSignOf('nobody'), isNull);
  });

  test('are only "Guest" if whoever brought them has no name here', () async {
    await presence({
      'gus': {...gus, 'guest_of': 'gone'},
    });
    expect(session.guestSignOf('gus')!.text, 'Guest');
  });

  test('are announced when only their part changes, and go away', () async {
    await presence({'gus': gus});
    var changes = 0;
    session.addListener(() => changes++);
    await presence({'gus': gus});
    expect(changes, 0);
    await presence({
      'gus': {...gus, 'name': 'Gustav'},
    });
    expect(changes, 1);
    expect(session.nameOf('gus'), 'Gustav');
    await presence({});
    expect(session.guestSignOf('gus'), isNull);
    expect(session.nameOf('gus'), 'Someone');
    expect(session.canRemember('gus'), isFalse, reason: 'they were a guest');
    expect(session.canRemember(benId), isTrue);
  });

  test('get the warning about a name like that of a verified person', () async {
    await session.knownDevices.verify(
      userId: benId,
      deviceKey: 'b',
      name: 'Ben',
      username: 'ben',
    );
    await presence({
      'gus': {...gus, 'name': 'Ben'},
    });
    expect(session.knownDevices.trustOf('gus', 'g'), DeviceTrust.sameName);
  });

  test('a call as a guest elsewhere is none of this session', () async {
    isElsewhere = true;
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      code: '1',
      people: [
        CallPerson(
          id: 'zed:1',
          name: 'Zed',
          isMe: false,
          isMuted: false,
          isEncrypted: true,
          deviceKey: 'z',
        ),
      ],
    );
    await pumpEventQueue();
    expect(session.codeChecks.others, isEmpty);
    await session.joinCall(session.voiceChannels.first);
    expect(session.callNotice, contains('You are a guest in another call'));
    expect(api.log, isNot(contains('join call workshop')));
    await session.joinMuted(session.voiceChannels.first);
    expect(api.log, isNot(contains('join call workshop')));
    final programs = CommandRunner(
      session,
      null,
      Settings(FakeSettingsStore()),
    );
    for (final command in [Command.mute, Command.deafen, Command.leave]) {
      final result = await programs.run(command, mayUnmute: true);
      expect(result, isA<CommandRefused>(), reason: command.word);
    }
    final answer = await programs.run(Command.state, mayUnmute: true);
    expect((answer as CommandAnswer).text, 'no-call');
    expect(calls.state.value.phase, CallPhase.inCall);
    expect(calls.state.value.isMuted, isFalse);
    // The key to talk belonged to the guest.
    session.voice.onTalkKey = null;
    session.takeCalls();
    expect(session.voice.onTalkKey, session.signs.onTalkKey);
    final watching = calls.watching.server;
    session.dispose();
    await pumpEventQueue();
    expect(calls.watching.server, same(watching));
    expect(calls.state.value.phase, CallPhase.inCall);
    expect(list.saved ?? '', isNot(contains('zed')));
  });

  test('sign texts', () {
    expect(const GuestSign(host: 'Ann').inText, 'guest of Ann');
    expect(const GuestSign().text, 'Guest');
  });
}
