import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/state/code_checks.dart';

void main() {
  late ValueNotifier<CallState> state;
  late CodeChecks checks;

  setUp(() {
    state = ValueNotifier(const CallState());
    checks = CodeChecks(state, usernameOf: (userId) => '$userId.name');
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
    show('1', [ben]);
    mark(ben, '1');
    final other = person('ben:1', 'x');
    show('2', [other]);
    expect(checks.comparedCount, 0);
    expect(checks.warnings, [other]);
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

  test('warn about a new device until it is compared or gone', () {
    final phone = person('ben:2', 'b2');
    show('1', [ben]);
    show('2', [ben, phone]);
    expect(checks.warnings, [phone]);
    expect(checks.isNew(phone), isTrue);
    mark(phone, '2');
    expect(checks.warnings, isEmpty);
    final third = person('ben:3', 'b3');
    show('3', [ben, third]);
    expect(checks.warnings, [third]);
    show('4', [ben]);
    expect(checks.warnings, isEmpty);
  });

  test('warn about another device on your own account', () {
    show('1');
    final other = person('ann:2', 'a2');
    show('2', [other]);
    expect(checks.warnings, [other]);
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
}
