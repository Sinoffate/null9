import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/stand_ins/models.dart';
import 'package:null9/stand_ins/stand_in_api.dart';
import 'package:null9/two_factor/models.dart';

/// As docs/server-api.md describes it.
const _answer = '''
{"stand_ins": [
  {"server_id": "s1", "server_name": "nullHybrid", "part": "owner", "phase": "waiting",
   "owner": {"id": "ann", "username": "ann", "display_name": "Ann"},
   "stand_in": {"id": "mako", "username": "mako", "display_name": "Mako"},
   "days": 60, "days_gone": 0, "ended": "started_anew", "is_news": true, "ask_again": true},
  {"server_id": "s2", "server_name": "Raids", "part": "stand_in", "phase": "stepping",
   "owner": {"id": "ben", "username": "ben", "display_name": "Ben"},
   "stand_in": {"id": "ann", "username": "ann", "display_name": "Ann"},
   "days_left": 11, "can_step_in": false, "is_news": false}],
 "ways_back": [
  {"server_id": "s3", "server_name": "Home", "days_left": 21, "is_news": true,
   "old_owner": {"id": "ann", "username": "ann", "display_name": "Ann"},
   "new_owner": {"id": "mako", "username": "mako", "display_name": "Mako"}}]}
''';

void main() {
  late List<String> asked;
  late Object? answer;
  late HttpStandInApi api;

  setUp(() {
    asked = [];
    answer = null;
    api = HttpStandInApi((method, path, {body, query}) async {
      asked.add([method, path, if (body != null) jsonEncode(body)].join(' '));
      return answer;
    });
  });

  test('reads what concerns the person', () async {
    answer = jsonDecode(_answer);
    final StandInList(:standIns, :waysBack) = await api.mine();
    final [own, other] = standIns;
    expect(own.part, StandInPart.owner);
    expect(own.phase, StandInPhase.waiting);
    expect(own.person.displayName, 'Mako');
    expect((own.days, own.daysLeft), (60, null));
    expect(own.ended, StandInEnd.startedAnew);
    expect((own.isNews, own.asksAgain), (true, true));
    expect(other.part, StandInPart.standIn);
    expect((other.days, other.daysLeft), (null, 11));
    expect(
      (other.canStepIn, other.ended, other.asksAgain),
      (false, null, false),
    );
    expect(waysBack.single.daysLeft, 21);
    expect(waysBack.single.newOwner.id, 'mako');
  });

  test('knows which devices can not tell that someone is there', () async {
    answer = [
      {'id': 'a', 'device_name': 'Linux', 'current': true, 'says_here': true},
      {'id': 'b', 'device_name': 'Phone', 'current': false, 'says_here': false},
    ];
    final devices = await api.devices();
    expect([for (final one in devices) one.saysHere], [true, false]);
    expect(devices.first.isThis, isTrue);
    expect(devices.last.name, 'Phone');
  });

  test('asks what the server understands', () async {
    await api.sayHere();
    await api.ask('s1', 'mako', 'secret', days: 60);
    await api.accept('s1', 'secret', proof: const CodeProof('123456'));
    await api.stepIn('s1', 'secret', proof: const CodeProof('123456'));
    await api.callOff('s1');
    await api.seen('s1');
    await api.end('s1');
    await api.takeBack('s1', 'secret');
    const proven = '{"password":"secret","code":"123456"}';
    expect(asked, [
      'POST /me/here',
      'PUT /servers/s1/stand-in {"user_id":"mako","days":60,"password":"secret"}',
      'POST /servers/s1/stand-in/accept $proven',
      'POST /servers/s1/stand-in/step-in $proven',
      'DELETE /servers/s1/stand-in/step-in',
      'POST /servers/s1/stand-in/seen',
      'DELETE /servers/s1/stand-in',
      'POST /servers/s1/take-back {"password":"secret"}',
    ]);
  });

  test('a server says who owned it before', () {
    Json server(Object? change) => {
      'id': 's1',
      'name': 'nullHybrid',
      'seq': 1,
      'owner_id': 'mako',
      'permissions': <String>[],
      'roles': <Json>[],
      'groups': <Json>[],
      'channels': <Json>[],
      'threads': {'unread': 0, 'mentioned': 0},
      'screen_limits': <String, Object?>{},
      'has_stand_ins': true,
      'owner_change': change,
    };
    expect(ServerDetails.fromJson(server(null)).ownerChange, isNull);
    final details = ServerDetails.fromJson(
      server({
        'old_owner': {'id': 'ann', 'username': 'ann', 'display_name': 'Ann'},
        'new_owner': {'id': 'mako', 'username': 'mako', 'display_name': 'Mako'},
        'by_host': true,
      }),
    );
    expect(details.hasStandIns, isTrue);
    for (final one in [
      details,
      details.withChannels(const []),
      details.inParts,
    ]) {
      expect(one.ownerChange!.oldOwner.displayName, 'Ann');
      expect(one.ownerChange!.byHost, isTrue);
      expect(one.hasStandIns, isTrue);
    }
  });
}
