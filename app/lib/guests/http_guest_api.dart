import 'dart:typed_data';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'models.dart';

class HttpGuestApi implements GuestApi {
  const HttpGuestApi(this._ask, this._readPicture);

  final Ask _ask;
  final Future<Uint8List> Function(String path) _readPicture;

  @override
  Future<GuestOffer> look(String code) => readAnswer(
    _ask('POST', '/guest/look', body: {'code': code}),
    GuestOffer.fromJson,
  );

  @override
  Future<GuestEntry> join(String code, String name) => readAnswer(
    _ask('POST', '/guest/join', body: {'code': code, 'name': name}),
    (json) => (
      token: json['token'] as String,
      userId: json['user_id'] as String,
      sessionId: json['session_id'] as String,
      channelId: json['channel_id'] as String,
      expiresAt: DateTime.parse(json['expires_at'] as String).toLocal(),
    ),
  );

  @override
  Future<CallGrant> call() => readAnswer(
    _ask('POST', '/guest/call'),
    (json) =>
        CallGrant(url: json['url'] as String, token: json['token'] as String),
  );

  @override
  Future<Uint8List> readPicture(String pictureId) =>
      _readPicture('/guest/pictures/$pictureId');

  @override
  Future<void> leave() => _ask('POST', '/guest/leave');
}
