import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'models.dart';

/// Everything the app asks of a Null9 server about waiting lists.
///
/// Each call throws an [ApiException] when it does not work out. With a `step` that is not the
/// newest one, that is [ApiProblem.conflict]: someone else pressed first.
abstract interface class WaitingListApi {
  /// Null if the channel has none.
  Future<WaitingList?> show(String channelId);

  /// Puts only this person on the new list.
  Future<WaitingList> start(
    String channelId, {
    required int seats,
    required int change,
  });

  Future<void> resize(
    String channelId, {
    required String step,
    required int seats,
    required int change,
  });

  /// Deletes it for everyone.
  Future<void> end(String channelId);

  Future<void> join(String channelId);
  Future<void> leave(String channelId);

  /// Says that this person plays the round that they came in for.
  Future<void> sayIn(String channelId);

  /// Passes this person over, or ends that.
  Future<void> sitOut(String channelId, {required bool on});

  Future<void> endRound(String channelId, {required String step});

  /// Brings back how it was before the last step.
  Future<void> takeBack(String channelId, {required String step});

  /// Takes the next person in place of someone who plays and says nothing.
  Future<void> replace(String channelId, String userId, {required String step});
}

class HttpWaitingListApi implements WaitingListApi {
  const HttpWaitingListApi(this._ask);

  final Ask _ask;

  static String _at(String channelId) => '/channels/$channelId/waiting-list';

  @override
  Future<WaitingList?> show(String channelId) => readAnswer(
    _ask('GET', _at(channelId)).then((list) => {'list': list}),
    (json) => switch (json['list']) {
      null => null,
      final list => WaitingList.fromJson(list as Map<String, Object?>),
    },
  );

  @override
  Future<WaitingList> start(
    String channelId, {
    required int seats,
    required int change,
  }) => readAnswer(
    _ask('POST', _at(channelId), body: {'seats': seats, 'change': change}),
    WaitingList.fromJson,
  );

  @override
  Future<void> resize(
    String channelId, {
    required String step,
    required int seats,
    required int change,
  }) => _ask(
    'PATCH',
    _at(channelId),
    body: {'step': step, 'seats': seats, 'change': change},
  );

  @override
  Future<void> end(String channelId) => _ask('DELETE', _at(channelId));

  @override
  Future<void> join(String channelId) => _ask('PUT', '${_at(channelId)}/me');

  @override
  Future<void> leave(String channelId) =>
      _ask('DELETE', '${_at(channelId)}/me');

  @override
  Future<void> sayIn(String channelId) =>
      _ask('PUT', '${_at(channelId)}/me/in');

  @override
  Future<void> sitOut(String channelId, {required bool on}) =>
      _ask(on ? 'PUT' : 'DELETE', '${_at(channelId)}/me/sit-out');

  @override
  Future<void> endRound(String channelId, {required String step}) =>
      _ask('POST', '${_at(channelId)}/round-over', body: {'step': step});

  @override
  Future<void> takeBack(String channelId, {required String step}) =>
      _ask('POST', '${_at(channelId)}/take-back', body: {'step': step});

  @override
  Future<void> replace(
    String channelId,
    String userId, {
    required String step,
  }) => _ask(
    'POST',
    '${_at(channelId)}/people/$userId/replace',
    body: {'step': step},
  );
}
