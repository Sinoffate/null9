import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/guests/models.dart';
import 'package:null9/state/code_checks.dart';
import 'package:null9/state/known_devices.dart';

import '../fake_secret_store.dart';

void main() {
  late ValueNotifier<CallState> state;
  late CodeChecks checks;
  late FakeSecretStore store;
  late KnownDevices known;
  late Map<String, String?> personCodes;
  final server = ServerAddress.parse('voice.example.org');
  const ann = Account(id: 'ann', username: 'ann', displayName: 'Ann');

  Future<KnownDevices> openKnown() async {
    final known = KnownDevices(store, shapesOf: (name) => {name});
    await known.open(server, ann);
    return known;
  }

  setUp(() async {
    state = ValueNotifier(const CallState());
    store = FakeSecretStore();
    known = await openKnown();
    personCodes = {};
    checks = CodeChecks(
      state,
      usernameOf: (userId) => '$userId.name',
      known: known,
      personCodeOf: (person) => personCodes[person.id],
    );
  });
  tearDown(() => checks.dispose());

  CallPerson person(String id, String? key, {bool isMe = false}) => CallPerson(
    id: id,
    name: id.split(':').first,
    isMe: isMe,
    isMuted: false,
    isEncrypted: true,
    deviceKey: key,
  );
  final me = person('ann:1', 'a', isMe: true);
  final ben = person('ben:1', 'b');
  final tess = person('tess:1', 't');

  void show(String? code, [List<CallPerson> people = const []]) =>
      state.value = CallState(
        phase: code == null ? CallPhase.reconnecting : CallPhase.inCall,
        people: [me, ...people],
        code: code,
        notPrivate: null,
      );
  void mark(CallPerson person, String seen, {bool matches = true}) =>
      checks.mark(person, seen: seen, matches: matches);

  test('start with nothing compared, and nobody announced', () {
    show('1', [ben, tess]);
    expect(checks.others, [ben, tess]);
    expect(checks.comparedCount, 0);
    expect(checks.news, isNull);
    expect(checks.warnings, isEmpty);
  });

  test('count each device by itself', () {
    final phone = person('ben:2', 'b2');
    show('1', [ben, phone]);
    mark(ben, '1');
    expect(checks.comparedCount, 1);
    expect(checks.isCompared(phone), isFalse);
    expect(checks.nameOf(phone), 'ben, device 2');
    expect(checks.withSeveral, [('ben', 2)]);
    mark(ben, '1', matches: false);
    expect(checks.comparedCount, 0);
  });

  test('ignore a tick made on an older code', () {
    show('1', [ben, tess]);
    show('2', [ben, tess]);
    mark(ben, '1');
    expect(checks.comparedCount, 0);
  });

  test('ignore a tick for someone without keys', () {
    show('1', [ben, person('orrin:1', null)]);
    expect(checks.others, [ben]);
    mark(person('orrin:1', null), '1');
    expect(checks.comparedCount, 0);
  });

  test('keep ticks when someone leaves or the keys change', () {
    show('1', [ben, tess]);
    mark(ben, '1');
    mark(tess, '1');
    show('2', [ben]);
    show('3', [ben]);
    expect(checks.comparedCount, 1);
    expect(checks.others, [ben]);
  });

  test('clear every tick when any device joins, also a known one', () {
    fakeAsync((time) {
      show('1', [ben, tess]);
      show('2', [ben]);
      mark(ben, '2');
      final before = checks.arrivals;
      show('3', [ben, tess]);
      expect(checks.comparedCount, 0);
      expect(checks.arrivals, before + 1);
      expect(checks.news, 'tess is back');
      expect(checks.warnings, isEmpty);
      time.elapse(const Duration(seconds: 10));
      expect(checks.news, isNull);
    });
  });

  test('clear every tick when one device takes the place of another', () {
    fakeAsync((time) {
      show('1', [ben]);
      mark(ben, '1');
      show('2', [person('ben:1', 'x')]);
      expect(checks.comparedCount, 0);
      expect(checks.news, 'ben joined on a new device');
      time.flushTimers();
    });
  });

  test('clear every tick when the group starts again', () {
    show('1', [ben]);
    mark(ben, '1');
    show(null, [ben]);
    expect(checks.code, isNull);
    show('2', [ben]);
    expect(checks.comparedCount, 0);
    // They never left, as far as anyone can tell.
    expect(checks.news, isNull);
  });

  test('announce someone new', () {
    fakeAsync((time) {
      show('1');
      show('2', [ben]);
      expect(checks.news, 'ben joined');
      expect(checks.isNew(ben), isFalse);
      time.flushTimers();
    });
  });

  test('announce everyone who arrives, together or one soon after another', () {
    fakeAsync((time) {
      show('1', [ben]);
      show('2', []);
      final eve = person('eve:1', 'e');
      show('3', [eve, tess]);
      expect(checks.news, 'eve and tess joined');
      time.elapse(const Duration(seconds: 6));
      final orrin = person('orrin:1', 'o');
      show('4', [eve, tess, ben, orrin]);
      expect(checks.news, 'eve, tess and orrin joined. ben is back');
      // Leaving at once does not hide that they were here.
      show('5', [tess, ben]);
      expect(checks.news, contains('orrin'));
      time.elapse(const Duration(seconds: 4));
      expect(checks.news, 'orrin joined. ben is back');
      time.elapse(const Duration(seconds: 6));
      expect(checks.news, isNull);
    });
  });

  test('clear every tick when a key moves to another person in one step', () {
    fakeAsync((time) {
      final eve = person('eve:1', 'e');
      show('1', [eve, tess]);
      mark(eve, '1');
      mark(tess, '1');
      final bob = person('bob:1', 'e');
      show('2', [bob, tess]);
      expect(checks.isCompared(bob), isFalse);
      expect(checks.comparedCount, 0);
      expect(checks.news, 'bob joined');
      // A tick for who it was before is ignored.
      mark(eve, '2');
      expect(checks.comparedCount, 0);
      time.flushTimers();
    });
  });

  test('tell people with the same name apart by their usernames', () {
    fakeAsync((time) {
      CallPerson named(String id, String name) => CallPerson(
        id: id,
        name: name,
        isMe: false,
        isMuted: false,
        isEncrypted: true,
        deviceKey: 'key of $id',
      );
      final one = named('t1:1', 'Tess');
      final other = named('t2:1', 'tess ');
      final likeMe = named('x:1', 'Ann');
      show('1', [ben]);
      show('2', [ben, one, other, likeMe]);
      expect(checks.nameOf(ben), 'ben');
      expect(checks.nameOf(one), 'Tess (@t1.name)');
      expect(checks.nameOf(other), 'tess (@t2.name)');
      expect(checks.nameOf(likeMe), 'Ann (@x.name)');
      expect(
        checks.news,
        'Tess (@t1.name), tess (@t2.name) and Ann (@x.name) joined',
      );
      time.flushTimers();
    });
  });

  test('tell of a new device for a moment, without a warning', () {
    fakeAsync((time) {
      final phone = person('ben:2', 'b2');
      show('1', [ben]);
      show('2', [ben, phone]);
      expect(checks.isNew(phone), isTrue);
      expect(checks.warnings, isEmpty);
      expect(checks.hasWarning, isFalse);
      expect(checks.news, 'ben joined on a new device');
      show('3', [ben, phone, person('ben:3', 'b3'), tess]);
      expect(checks.news, 'tess joined. ben and ben joined on new devices');
      time.elapse(const Duration(seconds: 10));
      expect(checks.news, isNull);
      expect(checks.trustOf(phone), DeviceTrust.newDevice);
    });
  });

  test('tell of new devices that were in the call first', () async {
    await known.saw({('ben', 'old')});
    fakeAsync((time) {
      show('1', [ben, tess]);
      expect(checks.news, 'ben is on a new device');
      time.flushTimers();
    });
  });

  test('close one message at a time, until there is something else', () async {
    final phone = person('ben:2', 'b2');
    await known.verify(
      userId: 'ben',
      deviceKey: 'b',
      name: 'ben',
      username: 'ben.name',
    );
    final other = person('ben:3', 'b3');
    show('1', [ben, phone, other]);
    expect(checks.warnings, [phone, other]);
    checks.dismissWarning(phone);
    expect(checks.warnings, [other]);
    expect(checks.verifiedInstead(ben), isNull);
    // More serious than what was closed.
    await known.verify(
      userId: 'tess',
      deviceKey: 'b2',
      name: 'Tess',
      username: 'tess',
    );
    expect(checks.warnings, [phone, other]);
    expect(checks.verifiedInstead(phone)?.name, 'Tess');
    checks.dismissWarning(phone);
    checks.dismissWarning(other);
    expect(checks.warnings, isEmpty);
    expect(checks.hasWarning, isTrue, reason: 'closing solves nothing');
    state.value = const CallState();
    show('4', [ben, phone]);
    expect(checks.warnings, [phone], reason: 'the next call warns again');
  });

  test('sort those who need a look first, and the verified last', () async {
    final eve = person('eve:1', 'e');
    final orrin = person('orrin:1', 'o');
    for (final (userId, key) in [('ben', 'b'), ('tess', 'other')]) {
      await known.verify(
        userId: userId,
        deviceKey: key,
        name: userId,
        username: userId,
      );
    }
    await known.saw({('eve', 'old')});
    show('1', [ben, orrin, eve, tess]);
    expect(checks.sorted, [tess, eve, orrin, ben]);
  });

  test('tell of another device on your own account', () {
    fakeAsync((time) {
      show('1');
      show('2', [person('ann:2', 'a2')]);
      expect(checks.news, 'ann joined on a new device');
      time.flushTimers();
    });
  });

  test('forget everything after the call', () {
    show('1', [ben]);
    mark(ben, '1');
    state.value = const CallState();
    expect(checks.others, isEmpty);
    show('2', [person('ben:1', 'x')]);
    expect(checks.comparedCount, 0);
    expect(checks.warnings, isEmpty);
  });

  test('follow who is connected, and keep the ticks', () {
    show('1', [ben]);
    mark(ben, '1');
    for (final isConnected in [false, true]) {
      show('1', [
        CallPerson(
          id: ben.id,
          name: ben.name,
          isMe: false,
          isMuted: false,
          isEncrypted: true,
          isConnected: isConnected,
          deviceKey: ben.deviceKey,
        ),
      ]);
      expect(checks.others.single.isConnected, isConnected);
      expect(checks.comparedCount, 1);
    }
  });

  test('stay quiet while only the sound changes', () {
    show('1', [ben]);
    var changes = 0;
    checks.addListener(() => changes++);
    show('1', [ben]);
    expect(changes, 0);
  });

  group('verifying someone', () {
    CallPerson named(CallPerson person, String name) => CallPerson(
      id: person.id,
      name: name,
      isMe: false,
      isMuted: false,
      isEncrypted: true,
      deviceKey: person.deviceKey,
    );

    setUp(() => personCodes = {'ben:1': 'code of ben', 'tess:1': 'of tess'});

    test('needs their code, and lasts beyond the call', () async {
      show('1', [ben, tess]);
      final check = checks.checkOf(ben)!;
      expect(check.code, 'code of ben');
      expect(check.name, 'ben');
      expect(check.username, 'ben.name');
      expect(checks.trustOf(ben), DeviceTrust.notVerified);
      expect(await checks.confirm(check), isTrue);
      expect(checks.trustOf(ben), DeviceTrust.verified);

      state.value = const CallState();
      known = await openKnown();
      expect(known.trustOf('ben', 'b'), DeviceTrust.verified);
    });

    test('is not done by comparing the call code', () {
      show('1', [ben]);
      mark(ben, '1');
      expect(checks.trustOf(ben), DeviceTrust.notVerified);
      expect(known.verified, isEmpty);
    });

    test('starts again when anything on screen has changed', () async {
      show('1', [ben]);
      final check = checks.checkOf(ben)!;
      final changes = <String, void Function()>{
        'the code': () => personCodes['ben:1'] = 'another',
        'the name': () => show('1', [named(ben, 'Eve')]),
        'the key': () => show('1', [person('ben:1', 'x')]),
        'the person': () => show('1', [tess]),
        'the keys of the call': () => show(null, [ben]),
      };
      for (final MapEntry(key: what, value: change) in changes.entries) {
        change();
        expect(await checks.confirm(check), isFalse, reason: what);
        expect(known.verified, isEmpty, reason: what);
        personCodes['ben:1'] = 'code of ben';
        show('1', [ben]);
      }
      expect(await checks.confirm(check), isTrue);
    });

    test('is not possible with a key that is verified for another', () async {
      show('1', [ben]);
      await checks.confirm(checks.checkOf(ben)!);
      final eve = person('eve:1', 'b');
      personCodes['eve:1'] = 'code of eve';
      show('2', [eve]);
      expect(checks.trustOf(eve), DeviceTrust.wrongPerson);
      expect(checks.checkOf(eve), isNull);
    });

    test('warns about their other device', () async {
      show('1', [ben]);
      final phone = person('ben:2', 'b2');
      personCodes['ben:2'] = 'code of the phone';
      show('2', [ben, phone]);
      expect(checks.warnings, isEmpty);
      await checks.confirm(checks.checkOf(phone)!);
      // Now the first one is not the device that was verified.
      expect(checks.warnings, [ben]);
      expect(checks.trustOf(ben), DeviceTrust.otherDevice);
    });

    test('shows the name from then beside a new one', () async {
      show('1', [ben]);
      await checks.confirm(checks.checkOf(ben)!);
      expect(checks.oldNameOf(ben), isNull);
      expect(checks.oldNameOf(named(ben, 'Robert')), 'ben');
    });

    test('tells the screens, also when it is taken back elsewhere', () async {
      show('1', [ben]);
      await checks.confirm(checks.checkOf(ben)!);
      var changes = 0;
      checks.addListener(() => changes++);
      await known.remove(known.verified.single);
      expect(changes, 1);
      expect(checks.trustOf(ben), DeviceTrust.removed);
    });
  });

  group('a second device that joins', () {
    final phone = person('ben:2', 'b2');

    test('is new if this person never had it before', () {
      show('1', [ben]);
      expect(checks.trustOf(ben), DeviceTrust.notVerified);
      show('2', [ben, phone]);
      expect(checks.trustOf(phone), DeviceTrust.newDevice);
    });

    test('is not new if it was in an earlier call or is verified', () async {
      await known.saw({('ben', 'b2')});
      await known.verify(
        userId: 'ben',
        deviceKey: 'b3',
        name: 'ben',
        username: 'ben.name',
      );
      show('1', [ben]);
      final third = person('ben:3', 'b3');
      show('2', [ben, phone, third]);
      expect(checks.isNew(phone), isFalse);
      expect(checks.isNew(third), isFalse);
      expect(checks.trustOf(third), DeviceTrust.verified);
      expect(checks.news, 'ben and ben joined');
    });
  });

  group('who was in a call', () {
    test('is kept once, when it ends', () async {
      show('1', [ben]);
      show('2', [ben, tess]);
      show('3', [tess]);
      // A device stays new for the whole call that it first comes in.
      expect(store.log, isNot(contains('save')));
      state.value = const CallState();
      await pumpEventQueue();
      expect(store.log.where((one) => one == 'save'), hasLength(1));
      expect(known.trustOf('ben', 'x'), DeviceTrust.newDevice);
      expect(known.trustOf('tess', 'x'), DeviceTrust.newDevice);
      expect(known.trustOf('ann', 'x'), DeviceTrust.notVerified);
    });

    test('is kept when the app closes during the call', () async {
      show('1', [ben]);
      checks.dispose();
      await pumpEventQueue();
      expect(known.trustOf('ben', 'x'), DeviceTrust.newDevice);
      checks = CodeChecks(
        state,
        usernameOf: (_) => null,
        known: known,
        personCodeOf: (_) => null,
      );
    });
  });

  group('a guest', () {
    final gus = person('gus:1', 'g');
    late Set<String> guests;

    setUp(() {
      checks.dispose();
      guests = {'gus'};
      personCodes = {gus.id: '1 2 3', ben.id: '4 5 6'};
      checks = CodeChecks(
        state,
        usernameOf: (userId) => guests.contains(userId) ? null : '$userId.name',
        known: known,
        personCodeOf: (person) => personCodes[person.id],
        canRemember: (userId) => !guests.contains(userId),
        guestSignOf: (userId) =>
            guests.contains(userId) ? const GuestSign(host: 'Ann') : null,
      );
    });

    test('can be compared, but never remembered', () async {
      show('1', [gus, ben]);
      final check = checks.checkOf(gus)!;
      expect((check.code, check.canRemember), ('1 2 3', false));
      expect(checks.checkOf(ben)!.canRemember, isTrue);
      expect(await checks.confirm(check), isFalse);
      expect(known.verified, isEmpty);
    });

    test('is not noted for later calls', () async {
      show('1', [gus, ben]);
      state.value = const CallState();
      await pumpEventQueue();
      expect(known.hasMet('ben', 'b'), isTrue);
      expect(known.hasMet('gus', 'g'), isFalse);
      expect(store.saved, isNot(contains('gus')));
    });

    test('is told apart from someone with the same name', () {
      final other = CallPerson(
        id: 'ben:1',
        name: 'Gus',
        isMe: false,
        isMuted: false,
        isEncrypted: true,
        deviceKey: 'b',
      );
      show('1', [gus.named('Gus'), other]);
      expect(checks.personName(checks.others.first), 'Gus (guest of Ann)');
      expect(checks.personName(checks.others.last), 'Gus (@ben.name)');
    });

    test('is announced by name, also if that comes after the key', () {
      show('1', [ben]);
      show('2', [ben, gus.named('Someone')]);
      expect(checks.news, 'Someone joined');
      show('2', [ben, gus.named('Gus')]);
      expect(checks.news, 'Gus joined');
    });
  });
}

extension on CallPerson {
  CallPerson named(String name) => CallPerson(
    id: id,
    name: name,
    isMe: isMe,
    isMuted: isMuted,
    isEncrypted: isEncrypted,
    deviceKey: deviceKey,
  );
}
