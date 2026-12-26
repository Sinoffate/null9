// The app's half of the call keys against a real Null9 server. The README says how to
// run it.
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_key_library.dart';
import 'package:null9/call/key_agreement.dart';
import 'package:null9/call/keys/api.dart';
import 'package:null9/call/media_keys.dart';

import 'test_server.dart';

/// One person with a real connection and real keys.
class _Person {
  _Person(this.server, this.me) : device = CallDevice(identity: me) {
    keys = KeyAgreement(
      channelId: server.channelId,
      device: device,
      keys: media = MediaKeys(
        me: me,
        write: (sender, slot, key) async =>
            slots[(sender, slot)] = Uint8List.fromList(key),
        use: (slot) async => sending = slot,
        onFailed: () => fail('A key was refused'),
      ),
      send: (message) {
        said.add(message['type']! as String);
        server.send(message);
      },
      onChanged: () {
        phases.add(keys.phase);
        // As if a receiver for each of them were there at once.
        for (final member in keys.members) {
          if (heardFrom.add(member.identity)) {
            unawaited(media.place(member.identity, member.identity));
          }
        }
      },
    );
    server.messages.listen((message) {
      heard.add(
        '${message['type']} ${message['reason'] ?? message['code'] ?? ''}'
            .trim(),
      );
      groupId = message['group_id'] ?? groupId;
      keys.receive(message);
    });
  }

  final TestPerson server;
  final String me;
  final CallDevice device;
  late final KeyAgreement keys;
  late final MediaKeys media;
  final slots = <(String, int), Uint8List>{};
  late final heardFrom = {me};
  final said = <String>[];
  final heard = <String>[];
  final phases = <KeyPhase>[];
  int? sending;
  Object? groupId;

  @override
  String toString() =>
      '${keys.phase.name} ${keys.members.length} people, slot $sending, '
      'said $said, heard $heard';
}

Future<void> _until(List<_Person> all, bool Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 25));
  while (!isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail(all.join('\n'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Whether everyone is in one group and can hear everyone, with the newest key.
bool _together(List<_Person> all) {
  final code = '${all.first.keys.code}';
  return all.every((person) {
    final slot = person.sending;
    final key = person.slots[(person.me, slot ?? -1)];
    return person.keys.phase == KeyPhase.ready &&
        '${person.keys.code}' == code &&
        person.keys.members.length == all.length &&
        key != null &&
        slot == all.first.sending &&
        all.every((other) => '${other.slots[(person.me, slot!)]}' == '$key');
  });
}

void main() {
  late TestCall call;
  late List<_Person> people;

  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadCallKeyLibrary);

  setUp(() async {
    people = [];
    call = await TestCall.create();
  });

  Future<_Person> person() async {
    final server = await call.person();
    final me = (await server.access()).identity;
    final one = _Person(server, me);
    people.add(one);
    return one;
  }

  tearDown(() async {
    for (final one in people) {
      one.keys.leave();
      await one.server.disconnect();
    }
  });

  test(
    'people who join one by one share keys, and leaving changes them',
    () async {
      final a = await person();
      a.keys.join();
      await _until(people, () => _together([a]));
      final b = await person();
      b.keys.join();
      await _until(people, () => _together([a, b]));
      final c = await person();
      c.keys.join();
      await _until(people, () => _together([a, b, c]));

      final before = a.sending;
      c.keys.leave();
      await _until(people, () => _together([a, b]) && a.sending != before);
      expect(c.slots[(a.me, a.sending!)], isNull);
    },
  );

  test('eight people who join at the same moment', () async {
    for (var i = 0; i < 8; i++) {
      await person();
    }
    for (final one in people) {
      one.keys.join();
    }
    await _until(people, () => _together(people));
  });

  test('a lost connection carries on in the same group', () async {
    final a = await person();
    final b = await person();
    a.keys.join();
    b.keys.join();
    await _until(people, () => _together(people));
    await b.server.disconnect();
    await b.server.connect();
    b.phases.clear();
    b.keys.reconnected();
    await _until(people, () => b.heard.contains('call_resumed'));
    expect(b.phases, isEmpty);
    expect(_together(people), isTrue);
  });

  test('a change missed while away is caught up with', () async {
    final a = await person();
    final b = await person();
    final c = await person();
    for (final one in people) {
      one.keys.join();
    }
    await _until(people, () => _together(people));
    await b.server.disconnect();
    c.keys.leave();
    await _until(people, () => a.keys.members.length == 2);
    await b.server.connect();
    b.keys.reconnected();
    await _until(people, () => _together([a, b]));
  });

  test('someone who is out of step joins again', () async {
    final a = await person();
    final b = await person();
    a.keys.join();
    b.keys.join();
    await _until(people, () => _together(people));
    b.keys.receive({
      'type': 'call_commit',
      'channel_id': call.channel,
      'group_id': b.groupId,
      'epoch': 50,
      'commit': base64Encode([1, 2, 3]),
    });
    expect(b.keys.phase, KeyPhase.joining);
    await _until(people, () => _together(people));
  });

  test('someone who is removed from the server has to stop', () async {
    final a = await person();
    final b = await person();
    a.keys.join();
    b.keys.join();
    await _until(people, () => _together(people));
    await call.remove(b.server);
    await _until(people, () => b.keys.phase == KeyPhase.ended);
    await _until(people, () => _together([a]));
  });
}
