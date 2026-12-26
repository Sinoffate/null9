// Whole calls: a real Null9 server, a real media server and real sound. The README says
// how to run it.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';

import 'test_server.dart';

Future<void> _until(String what, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Whether [who] is in a private call with [others] other people, and hears them all.
bool _hears(LiveKitCallService who, int others) {
  final state = who.state.value;
  return state.phase == CallPhase.inCall &&
      state.isPrivate &&
      state.people.length == others + 1 &&
      state.people.every((person) => person.isEncrypted);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<LiveKitCallService> services;
  late List<TestPerson> people;

  setUp(() async {
    call = await TestCall.create();
    services = [];
    people = [];
  });
  tearDown(() async {
    for (final service in services) {
      await service.leave();
    }
    for (final person in people) {
      await person.disconnect();
    }
  });

  Future<LiveKitCallService> join() async {
    final person = await call.person();
    final service = LiveKitCallService();
    people.add(person);
    services.add(service);
    await service.join(await person.access());
    return service;
  }

  testWidgets('three people hear each other and see one code', (tester) async {
    final a = await join();
    final b = await join();
    await _until('two hear each other', () => _hears(a, 1) && _hears(b, 1));
    final before = a.state.value.code;
    expect(before, matches(RegExp(r'^\d{5}( \d{5}){5}$')));
    expect(b.state.value.code, before);

    final c = await join();
    await _until(
      'three hear each other',
      () => [a, b, c].every((one) => _hears(one, 2)),
    );
    expect(a.state.value.code, isNot(before));
    expect({for (final one in services) one.state.value.code}, hasLength(1));

    await c.leave();
    await _until('two are left', () => _hears(a, 1) && _hears(b, 1));
  });

  testWidgets('sound goes on while the Null9 server is away', (tester) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    final phases = <CallPhase>{};
    b.state.addListener(() => phases.add(b.state.value.phase));
    await people[1].disconnect();
    await Future<void>.delayed(const Duration(seconds: 5));
    await people[1].connect();
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(phases.difference({CallPhase.inCall}), isEmpty);
    expect(_hears(a, 1) && _hears(b, 1), isTrue);
  });

  testWidgets('comes back by itself with new keys', (tester) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    final before = a.state.value.code;

    people[1].pretend({'type': 'call_rejoin', 'reason': 'out_of_step'});
    // At once, not a moment later.
    expect(b.state.value.phase, CallPhase.reconnecting);
    expect(b.state.value.isPrivate, isFalse);
    expect(b.state.value.code, isNull);
    expect(b.state.value.people.any((one) => one.isEncrypted), isFalse);
    await _until(
      'they hear each other again',
      () => _hears(a, 1) && _hears(b, 1) && a.state.value.code != before,
    );
    expect(b.state.value.code, a.state.value.code);
  });

  testWidgets('someone who only has the keys is in the list', (tester) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    await b.room!.disconnect();
    // Leaving the media server also ends their call, so join the keys by hand.
    await _until('b is gone', () => a.state.value.people.length == 1);
    final hidden = await call.person();
    people.add(hidden);
    final keys = await hidden.joinKeysOnly();
    await _until('a sees them', () => a.state.value.people.length == 2);
    final other = a.state.value.people.last;
    expect(other.isConnected, isFalse);
    expect(other.id, startsWith(hidden.id));
    keys.leave();
  });

  testWidgets('someone who is removed is out, and says why', (tester) async {
    final a = await join();
    final b = await join();
    await _until('they hear each other', () => _hears(a, 1) && _hears(b, 1));
    await call.remove(people[1]);
    await _until('b is out', () => b.state.value.phase == CallPhase.idle);
    expect(b.state.value.notice, contains('removed'));
    await _until('a is alone', () => _hears(a, 0));
  });
}
