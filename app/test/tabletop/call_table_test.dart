import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session.dart';
import 'package:null9/tabletop/call_table.dart';
import 'package:null9/tabletop/dice.dart';
import 'package:null9/tabletop/turns.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_secret_store.dart';
import '../fake_voice.dart';
import 'table_parts.dart';

const _ann = Turn(id: 'a', name: 'Ann', userId: 'ann');
const _troll = Turn(id: 'b', name: 'Cave troll');

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late Session session;
  late CallTable table;
  var triesLater = true;

  Future<void> start() async {
    api = FakeNull9Api();
    live = FakeLive();
    final voice = voiceFor(FakeCallService());
    session = Session(
      knownDevices: KnownDevices(FakeSecretStore(), shapesOf: (name) => {name}),
      address: ServerAddress.parse('voice.example.org'),
      api: api,
      account: api.account,
      connectLive: live.connect,
      voice: voice,
      onEnded: (_) {},
      triesLater: () => triesLater,
    );
    table = CallTable(session, retryAfter: Duration.zero);
    addTearDown(() {
      table.dispose();
      session.dispose();
      voice.dispose();
    });
    session.start();
    await pumpEventQueue();
    live.ready({'s1': 100});
    await pumpEventQueue();
  }

  Future<void> join() async {
    await session.joinCall(
      session.server!.channels.firstWhere((one) => one.id == 'workshop'),
    );
    await pumpEventQueue();
  }

  Future<void> hear(Json message) async {
    live.push(message);
    await pumpEventQueue();
  }

  Future<void> hearTable({
    String? master,
    TurnList turns = const TurnList(),
    String channel = 'workshop',
  }) => hear({
    'type': 'table_changed',
    'channel_id': channel,
    'game_master': master,
    ...turns.toJson(),
  });

  Future<void> hearRoll(DiceRoll roll, {String channel = 'workshop'}) => hear({
    'type': 'dice_rolled',
    'channel_id': channel,
    'roll': rollJson(roll),
  });

  setUp(() async {
    triesLater = true;
    await start();
  });

  List<String> rolls() => [for (final roll in table.rolls) roll.dice];

  test('loads what is there when the call begins', () async {
    api.tableNow = (
      gameMaster: benId,
      turns: const TurnList(revision: 3, turns: [_ann]),
      rolls: [
        rollOf('1d6', [3], total: 3),
        rollOf('2d6', [3, 4], total: 7),
      ],
    );
    expect(table.isOn, isFalse);
    await join();
    expect(table.isOn, isTrue);
    expect(table.isLoaded, isTrue);
    expect(table.gameMaster, benId);
    // The newest is on top.
    expect(rolls(), ['2d6', '1d6']);
    expect(table.turns.turns.single.name, 'Ann');
  });

  test('is off without the switch, and asks for nothing', () async {
    triesLater = false;
    await join();
    expect(table.isOn, isFalse);
    expect(api.log, isNot(contains('table workshop')));
  });

  test('is off on a server that has no dice', () async {
    final server = api.serverList.first;
    api.serverList = [
      ServerDetails(
        id: server.id,
        name: server.name,
        seq: server.seq,
        permissions: server.permissions,
        channels: server.channels,
      ),
    ];
    await session.reload();
    await join();
    expect(table.isOn, isFalse);
    expect(api.log, isNot(contains('table workshop')));
  });

  test('forgets everything when the call ends', () async {
    await join();
    await hearRoll(rollOf('1d6', [3], total: 3));
    await session.leaveCall();
    await pumpEventQueue();
    expect(table.isOn, isFalse);
    expect(table.rolls, isEmpty);
  });

  test('hears rolls of this call only, and each one once', () async {
    await join();
    final fell = <DiceRoll>[];
    table.fell.listen(fell.add);
    final roll = rollOf('1d6', [3], total: 3);
    await hearRoll(roll);
    await hearRoll(roll);
    await hearRoll(rollOf('1d8', [3], total: 3), channel: 'lounge');
    expect(rolls(), ['1d6']);
    expect(fell, hasLength(1));
  });

  test('keeps the last fifty', () async {
    await join();
    for (var n = 0; n < 55; n++) {
      await hearRoll(rollOf('${n + 1}d6', [3], total: 3));
    }
    expect(table.rolls, hasLength(50));
    expect(rolls().first, '55d6');
  });

  test('shows an own roll once the server says what fell', () async {
    await join();
    api.nextRoll = rollOf('2d6', [3, 4], total: 7, by: 'ann');
    await table.roll('2d6');
    expect(api.log.last, 'roll workshop 2d6');
    expect(rolls(), ['2d6']);
    // The same one also arrives live.
    await hearRoll(api.nextRoll!);
    expect(rolls(), ['2d6']);
  });

  test('says why a roll was refused', () async {
    await join();
    api.failure = const ApiException(ApiProblem.refused, 'Too many dice.');
    await expectLater(table.roll('999d6'), throwsA(isA<ApiException>()));
    expect(table.rolls, isEmpty);
  });

  test('hides a roll only as the game master', () async {
    await join();
    api.nextRoll = rollOf('1d6', [3], total: 3, by: 'ann', isHidden: true);
    table.hidesRolls = true;
    expect(table.hidesRolls, isFalse);
    await hearTable(master: 'ann');
    table.hidesRolls = true;
    await table.roll('1d6');
    expect(api.log.last, 'roll workshop 1d6 hidden');
    expect(table.rolls.single.isHidden, isTrue);
    // The part ended, and with it the hidden rolls.
    await hearTable();
    expect(table.hidesRolls, isFalse);
    expect(table.rolls, isEmpty);
    await hearTable(master: 'ann');
    expect(table.hidesRolls, isFalse);
  });

  group('the list of turns', () {
    const list = TurnList(
      revision: 5,
      round: 1,
      currentId: 'b',
      turns: [_ann, _troll],
    );

    test(
      'can be changed by everyone while nobody is the game master',
      () async {
        await join();
        await hearTable(turns: list);
        expect(table.mayChangeTurns, isTrue);
        expect(table.mayGoOn, isTrue);
        await hearTable(master: benId, turns: list);
        expect(table.mayChangeTurns, isFalse);
        expect(table.mayGoOn, isFalse);
        // On one's own turn there is always "Done".
        await hearTable(master: benId, turns: list.at('a'));
        expect(table.isMyTurn, isTrue);
        expect(table.mayGoOn, isTrue);
        expect(table.mayChangeTurns, isFalse);
      },
    );

    test('is sent with the revision that this person saw', () async {
      await join();
      await hearTable(turns: list);
      await table.change((turns) => turns.without('b'));
      expect(api.log.last, 'turns workshop 5 Ann*');
      expect(table.turns.revision, 6);
      await table.next();
      expect(api.log.last, 'next workshop 6');
    });

    test('is loaded again if someone was faster', () async {
      await join();
      await hearTable(turns: list);
      api.tableNow = (gameMaster: null, turns: list.at('a'), rolls: const []);
      api.turnsClash = true;
      await expectLater(
        table.change((turns) => turns.without('b')),
        throwsA(isA<ApiException>()),
      );
      await pumpEventQueue();
      expect(table.turns.current, _ann);
    });

    test('takes two quick changes one after the other', () async {
      await join();
      await hearTable(turns: const TurnList(revision: 5));
      await Future.wait([
        table.change((now) => now.withName('Orc')),
        table.change((now) => now.withName('Elf')),
      ]);
      expect(api.log.skip(api.log.length - 2), [
        'turns workshop 5 Orc',
        'turns workshop 6 Orc, Elf',
      ]);
    });

    test('counts two presses on "Next" at once as one', () async {
      await join();
      await hearTable(turns: list);
      api.turnsClash = true;
      await table.next();
      await pumpEventQueue();
      expect(api.log.last, 'table workshop');
    });

    test('drops an older one that arrives late', () async {
      await join();
      await hearTable(turns: list);
      await table.change((turns) => turns.at('a'));
      await hearTable(turns: list);
      expect(table.turns.revision, 6);
    });

    test('tells once that it is this person\'s turn', () async {
      await join();
      var told = 0;
      table.myTurns.listen((_) => told++);
      await hearTable(turns: list);
      expect(told, 0);
      await hearTable(turns: list.at('a'));
      await hearTable(master: benId, turns: list.at('a'));
      expect(told, 1);
    });
  });

  group('the game master', () {
    test('is whoever asks first', () async {
      await join();
      await table.setGameMaster(on: true);
      expect(api.log.last, 'game master workshop true');
      await hearTable(master: 'ann');
      expect(table.isGameMaster, isTrue);
      expect(table.mayEndGameMaster, isTrue);
      await table.setGameMaster(on: false);
      expect(api.log.last, 'game master workshop false');
    });

    test('is not ended by just anyone', () async {
      await join();
      await hearTable(master: benId);
      expect(table.isGameMaster, isFalse);
      expect(table.mayEndGameMaster, session.callChannel!.may('move_members'));
    });
  });

  test(
    'loads again after a lost connection, with what fell meanwhile',
    () async {
      await join();
      live.drop();
      await pumpEventQueue();
      expect(table.isConnected, isFalse);
      api.tableNow = (
        gameMaster: null,
        turns: const TurnList(),
        rolls: [
          rollOf('1d20', [20], sides: 20, total: 20),
        ],
      );
      session.tryNow();
      await pumpEventQueue();
      live.ready({'s1': 100});
      await pumpEventQueue();
      expect(table.isConnected, isTrue);
      expect(rolls(), ['1d20']);
    },
  );

  test('tries again if it could not be loaded', () async {
    api.tableFailures = 2;
    await join();
    await pumpEventQueue(times: 60);
    expect(api.log.where((what) => what == 'table workshop'), hasLength(3));
    expect(table.isLoaded, isTrue);
  });

  test('keeps what arrives while it loads', () async {
    final hold = api.holdTable = Completer();
    await join();
    final fell = <DiceRoll>[];
    table.fell.listen(fell.add);
    await hearRoll(rollOf('1d6', [3], total: 3));
    hold.complete();
    await pumpEventQueue();
    expect(rolls(), ['1d6']);
    expect(fell, hasLength(1));
  });
}
