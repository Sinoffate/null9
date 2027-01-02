import 'package:null9/api/null9_api.dart';
import 'package:null9/newcomers/models.dart';
import 'package:null9/newcomers/newcomer_api.dart';

import '../fake_null9_api.dart';

/// Answers with what a test sets here, and notes each request in the same log.
class FakeNewcomerApi implements NewcomerApi {
  FakeNewcomerApi(this._server);

  final FakeNull9Api _server;

  List<Joining> mine = const [];

  /// What the next step of someone who joins leads to.
  Joining? next;
  List<WaitingPerson> people = const [];
  NewcomerChecks now = const NewcomerChecks();

  /// Thrown by the next change only.
  ApiException? refusal;

  void _change(String what) {
    _server.check(what);
    if (refusal case final refusal?) {
      this.refusal = null;
      throw refusal;
    }
  }

  Joining _step() {
    final to = next!;
    mine = [if (to.step != JoinStep.isIn) to];
    return to;
  }

  @override
  Future<List<Joining>> joining() async {
    _server.check('joining');
    return mine;
  }

  @override
  Future<Joining> acceptRules(String serverId, String rulesId) async {
    _change('accept rules $rulesId of $serverId');
    return _step();
  }

  @override
  Future<Joining> ask(String serverId, {String answer = ''}) async {
    _change('ask $serverId: $answer');
    return _step();
  }

  @override
  Future<void> takeBack(String serverId) async {
    _change('give up $serverId');
    mine = const [];
  }

  @override
  Future<void> seen(String serverId) async {
    _change('seen $serverId');
    mine = const [];
  }

  @override
  Future<WaitingPeople> waiting(String serverId) async {
    _server.check('waiting on $serverId');
    return WaitingPeople(count: people.length, people: people);
  }

  void _drop(String userId) => people = [
    for (final person in people)
      if (person.id != userId) person,
  ];

  @override
  Future<void> letIn(String serverId, String userId) async {
    try {
      _change('let $userId in');
    } finally {
      _drop(userId);
    }
  }

  @override
  Future<void> refuse(String serverId, String userId) async {
    _change('refuse $userId');
    _drop(userId);
  }

  @override
  Future<NewcomerChecks> checks(String serverId) async {
    _server.check('checks of $serverId');
    return now;
  }

  @override
  Future<void> setChecks(String serverId, NewcomerChecks checks) async {
    _change('set checks ${checks.toJson()}');
    now = checks;
  }
}
