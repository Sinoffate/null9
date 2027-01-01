import 'package:null9/api/null9_api.dart';
import 'package:null9/stand_ins/models.dart';
import 'package:null9/stand_ins/stand_in_api.dart';
import 'package:null9/two_factor/models.dart';

import '../fake_null9_api.dart';

/// Answers with what a test sets here, and notes each change in the same log.
class FakeStandInApi implements StandInApi {
  FakeStandInApi(this._server);

  final FakeNull9Api _server;

  StandInList list = const StandInList();
  List<SignedInDevice> signedIn = const [];

  /// How often the app said that someone uses it. Not in the log, because any tap can do it.
  int timesHere = 0;

  /// Thrown instead of taking in that someone is here, or instead of [list].
  ApiException? unreachable;

  /// Thrown by the next change only.
  ApiException? refusal;

  void _change(String what, [String? password, Proof? proof]) {
    _server.check(
      [what, ?password, if (proof != null) '${proof.toJson()}'].join(' '),
    );
    if (refusal case final refusal?) {
      this.refusal = null;
      throw refusal;
    }
  }

  @override
  Future<StandInList> mine() async {
    if (unreachable case final problem?) throw problem;
    return list;
  }

  @override
  Future<void> sayHere() async {
    timesHere++;
    if (unreachable case final problem?) throw problem;
  }

  @override
  Future<List<SignedInDevice>> devices() async => signedIn;

  @override
  Future<void> ask(
    String serverId,
    String userId,
    String password, {
    required int days,
    Proof? proof,
  }) async =>
      _change('ask $userId to stand in after $days days', password, proof);

  @override
  Future<void> accept(String serverId, String password, {Proof? proof}) async =>
      _change('accept standing in on $serverId', password, proof);

  @override
  Future<void> end(String serverId) async =>
      _change('end the stand-in on $serverId');

  @override
  Future<void> stepIn(String serverId, String password, {Proof? proof}) async =>
      _change('step in on $serverId', password, proof);

  @override
  Future<void> callOff(String serverId) async =>
      _change('call off stepping in on $serverId');

  @override
  Future<void> seen(String serverId) async =>
      _change('saw the stand-in on $serverId');

  @override
  Future<void> takeBack(
    String serverId,
    String password, {
    Proof? proof,
  }) async => _change('take back $serverId', password, proof);
}
