import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/newcomers/models.dart';
import 'package:null9/newcomers/newcomer_api.dart';
import 'package:null9/own_login/models.dart';

void main() {
  late List<(String, String, Json?)> requests;
  Object? answer;
  late HttpNewcomerApi api;

  setUp(() {
    requests = [];
    answer = null;
    api = HttpNewcomerApi((method, path, {body, query}) async {
      requests.add((method, path, body));
      return answer;
    });
  });

  test('reads where the person is on the way in', () async {
    answer = [
      {
        'server_id': 's1',
        'server_name': 'Home',
        'step': 'rules',
        'rules': {'id': 'r1', 'text': 'Be kind.'},
        'until': '2027-01-16T12:00:00Z',
      },
      {
        'server_id': 's2',
        'server_name': 'Raids',
        'step': 'ask',
        'question': 'Who are you?',
        'until': null,
      },
    ];
    final [rules, ask] = await api.joining();
    expect(requests.single, ('GET', '/me/joining', null));
    expect(rules.step, JoinStep.rules);
    expect((rules.rulesId, rules.rules), ('r1', 'Be kind.'));
    expect(rules.until, DateTime.utc(2027, 1, 16, 12).toLocal());
    expect((ask.step, ask.question), (JoinStep.ask, 'Who are you?'));
  });

  test('sends each step', () async {
    answer = {'server_id': 's1', 'server_name': 'Home', 'step': 'waiting'};
    await api.acceptRules('s1', 'r1');
    await api.ask('s1');
    await api.ask('s1', answer: 'Lou');
    await api.takeBack('s1');
    await api.seen('s1');
    expect(requests.map((one) => '${one.$1} ${one.$2} ${one.$3}'), [
      'POST /servers/s1/joining/rules {rules_id: r1}',
      'POST /servers/s1/joining/request {}',
      'POST /servers/s1/joining/request {answer: Lou}',
      'DELETE /servers/s1/joining null',
      'POST /servers/s1/joining/seen null',
    ]);
  });

  test('reads who waits, and decides', () async {
    answer = {
      'count': 120,
      'people': [
        {
          'user_id': 'u1',
          'username': 'priya',
          'display_name': 'Priya',
          'picture': 'p1',
          'asked_at': '2027-01-02T14:02:00Z',
          'until': '2027-01-16T14:02:00Z',
          'question': 'Who are you?',
          'answer': 'Lou knows me',
          'role_id': null,
          'invite_id': 'i1',
          'invited_by': 'lou',
        },
      ],
    };
    final waiting = await api.waiting('s1');
    expect(waiting.count, 120);
    final person = waiting.people.single;
    expect((person.name, person.picture), ('Priya', 'p1'));
    expect((person.answer, person.invitedBy), ('Lou knows me', 'lou'));
    await api.letIn('s1', 'u1');
    await api.refuse('s1', 'u1');
    expect(requests.skip(1).map((one) => '${one.$1} ${one.$2}'), [
      'PUT /servers/s1/newcomers/u1',
      'DELETE /servers/s1/newcomers/u1',
    ]);
  });

  test('reads and replaces the checks', () async {
    answer = {
      'has_rules': true,
      'rules': 'Be kind.',
      'needs_approval': false,
      'question': '',
      'wait_minutes': 10,
      'waiting': 2,
    };
    final checks = await api.checks('s1');
    expect((checks.waitMinutes, checks.waiting), (10, 2));
    await api.setChecks('s1', checks);
    expect(requests.last.$1, 'PUT');
    expect(requests.last.$2, '/servers/s1/newcomer-checks');
    expect(requests.last.$3, {
      'has_rules': true,
      'rules': 'Be kind.',
      'needs_approval': false,
      'question': '',
      'wait_minutes': 10,
    });
  });

  test('a server says what it asks, and for how long someone only reads', () {
    final json = <String, Object?>{
      'id': 's1',
      'name': 'Home',
      'seq': 1,
      'owner_id': 'u1',
      'permissions': <String>[],
      'roles': <Json>[],
      'groups': <Json>[],
      'channels': <Json>[],
      'threads': {'unread': 0, 'mentioned': 0},
      'screen_limits': <String, Object?>{},
    };
    final older = ServerDetails.fromJson(json);
    expect((older.onlyReads, older.newcomerChecks), (false, null));
    final server = ServerDetails.fromJson({
      ...json,
      'writes_in_seconds': 480,
      'newcomer_checks': {
        'has_rules': false,
        'needs_approval': true,
        'wait_minutes': 10,
      },
    }).inParts;
    expect(server.onlyReads, isTrue);
    final left = server.writesAt!.difference(DateTime.now()).inSeconds;
    expect(left, inInclusiveRange(470, 480));
    expect(server.newcomerChecks!.needsApproval, isTrue);
  });

  test('a server from before this lets everyone in at once', () {
    expect(JoinStep.read(null), JoinStep.isIn);
  });

  test('someone who signs up elsewhere says what the app knows', () {
    const newcomer = Newcomer(username: 'ann', invite: 'c', knowsChecks: true);
    expect(newcomer.toJson(), {
      'username': 'ann',
      'invite': 'c',
      'knows_checks': true,
    });
    expect(
      const Newcomer(username: 'ann').toJson(),
      isNot(contains('knows_checks')),
    );
  });
}
