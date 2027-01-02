import '../api/null9_api.dart' show readAnswer;
import '../permissions/http_permission_api.dart' show Ask;
import 'celebration.dart';
import 'celebration_api.dart';

class HttpCelebrationApi implements CelebrationApi {
  const HttpCelebrationApi(this._ask);

  final Ask _ask;

  @override
  Future<OwnCelebrations> of(String serverId) => readAnswer(
    _ask('GET', '/servers/$serverId/celebrations'),
    OwnCelebrations.fromJson,
  );

  @override
  Future<void> addDay(
    String serverId, {
    required int month,
    required int day,
    required String words,
  }) => _ask(
    'POST',
    '/servers/$serverId/celebrations/days',
    body: {'month': month, 'day': day, 'words': words},
  );

  @override
  Future<void> removeDay(String serverId, String dayId) =>
      _ask('DELETE', '/servers/$serverId/celebrations/days/$dayId');

  @override
  Future<void> celebrateYears(String serverId, {required bool isOn}) =>
      _ask('PUT', '/servers/$serverId/celebrations/years', body: {'on': isOn});

  @override
  Future<void> takeOut(String messageId) =>
      _ask('DELETE', '/messages/$messageId/celebration');
}
