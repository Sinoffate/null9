import 'package:null9/api/null9_api.dart';
import 'package:null9/celebrations/celebration.dart';
import 'package:null9/celebrations/celebration_api.dart';

import '../fake_null9_api.dart';

/// What Ann wants celebrated, by server.
class FakeCelebrationApi implements CelebrationApi {
  FakeCelebrationApi(this._server);

  final FakeNull9Api _server;
  final Map<String, OwnCelebrations> own = {};

  void _change(String serverId, {List<OwnDay>? days, bool? celebratesYears}) {
    final old = own[serverId] ?? const OwnCelebrations();
    own[serverId] = OwnCelebrations(
      days: days ?? old.days,
      celebratesYears: celebratesYears ?? old.celebratesYears,
      isOn: old.isOn,
      channelId: old.channelId,
    );
  }

  @override
  Future<OwnCelebrations> of(String serverId) async {
    _server.check('own celebrations on $serverId');
    return own[serverId] ?? const OwnCelebrations();
  }

  @override
  Future<void> addDay(
    String serverId, {
    required int month,
    required int day,
    required String words,
  }) async {
    _server.check('add day $day.$month. to $serverId: $words');
    final days = own[serverId]?.days ?? const [];
    if (days.length >= OwnCelebrations.mostDays) {
      throw const ApiException(ApiProblem.conflict, 'You have 5 days already.');
    }
    _change(
      serverId,
      days: [
        ...days,
        OwnDay(id: 'new${days.length}', month: month, day: day, words: words),
      ],
    );
  }

  @override
  Future<void> removeDay(String serverId, String dayId) async {
    _server.check('remove day $dayId from $serverId');
    _change(
      serverId,
      days: [
        for (final day in own[serverId]!.days)
          if (day.id != dayId) day,
      ],
    );
  }

  @override
  Future<void> celebrateYears(String serverId, {required bool isOn}) async {
    _server.check('celebrate years on $serverId $isOn');
    _change(serverId, celebratesYears: isOn);
  }

  @override
  Future<void> takeOut(String messageId) async =>
      _server.check('take out of $messageId');
}
