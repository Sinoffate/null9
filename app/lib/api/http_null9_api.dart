import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../badges/badge_api.dart';
import '../badges/http_badge_api.dart';
import '../ai/ai_api.dart';
import '../files/file_source.dart';
import '../friends/friends.dart';
import '../guests/http_guest_api.dart';
import '../guests/models.dart';
import '../call/check_room.dart';
import '../call/voice_sound.dart';
import '../celebrations/celebration_api.dart';
import '../celebrations/http_celebration_api.dart';
import '../game_shelf/shelf_api.dart';
import '../games_in_common/models.dart';
import '../debug_log/debug_log.dart';
import '../debug_log/network_entries.dart';
import '../events/planned_event.dart';
import '../game_servers/game_server.dart';
import '../free_times/free_times.dart';
import '../game_votes/game_vote.dart';
import '../forms/channel_form.dart';
import '../game_news/game_news_api.dart';
import '../health/machine_health.dart';
import '../notifications/notification_settings.dart';
import 'host_info.dart';
import '../direct/direct_api.dart';
import '../own_login/models.dart';
import '../permissions/http_permission_api.dart';
import '../permissions/models.dart';
import '../link_previews/link_picture.dart';
import '../gifs/gif_picture.dart' show maxGifBytes;
import '../incidents/incident_api.dart';
import '../profiles/picture_format.dart';
import '../sounds/join_sounds.dart' show maxJoinSoundBytes;
import '../permissions/permission_api.dart';
import '../predictions/prediction.dart';
import '../reports/report_api.dart';
import '../tournaments/tournament_api.dart';
import '../two_factor/models.dart';
import '../updates/server_version.dart';
import '../status/person_status.dart';
import '../rounds/round.dart';
import '../tabletop/dice.dart';
import '../tabletop/turns.dart';
import '../tasks/task_api.dart';
import '../teams/team_models.dart';
import '../timer/call_timer.dart';
import '../watch_together/shared_video.dart';
import '../welcome/models.dart';
import 'models.dart';
import 'null9_api.dart';
import 'server_address.dart';

typedef _Send = Future<HttpClientResponse> Function(
  String method,
  String path, {
  Json? body,
  Map<String, String>? query,
  _Content? content,
});

/// What an upload sends.
typedef _Content = ({int size, Stream<List<int>> parts});

class HttpNull9Api implements Null9Api, PartialFileSource {
  HttpNull9Api(this.address, {this.timeout = const Duration(seconds: 15)})
    : _client = HttpClient()..connectionTimeout = timeout;

  final ServerAddress address;
  final Duration timeout;
  final HttpClient _client;

  @override
  String? token;

  @override
  late final PermissionApi permissions = HttpPermissionApi(_ask);
  @override
  late final DirectApi direct = DirectApi(_ask, _send);

  @override
  late final ReportApi reports = HttpReportApi(_ask);

  @override
  late final TournamentApi tournaments = HttpTournamentApi(_ask);

  @override
  late final GameNewsApi gameNews = HttpGameNewsApi(_ask);

  @override
  late final TaskApi tasks = HttpTaskApi(_ask);

  @override
  late final IncidentApi incidents = HttpIncidentApi(_ask);

  @override
  late final BadgeApi badges = HttpBadgeApi(_ask);

  @override
  late final CelebrationApi celebrations = HttpCelebrationApi(_ask);

  @override
  late final ShelfApi shelf = HttpShelfApi(_ask, _send, _readAll);

  @override
  late final GuestApi guests = HttpGuestApi(
    _ask,
    (path) => _readAll(path, maxPictureBytes),
  );

  @override
  late final AiApi ai = HttpAiApi(_ask);

  @override
  void Function(ApiProblem why)? onSignedOut;

  /// Far more than the server ever sends at once.
  static const _largestAnswer = 16 * 1024 * 1024;

  /// The app asks this of servers that the person has not joined.
  static const _largestAbout = 16 * 1024;

  /// A little more than the server allows for sending a picture, a sound or a theme.
  static const _longestSend = Duration(seconds: 40);

  Future<Object?> _ask(
    String method,
    String path, {
    Json? body,
    Map<String, String>? query,
  }) async {
    final sent = token;
    final (status, text) = await _guard(
      (request) => () async {
        final response = await request(method, path, body: body, query: query);
        return (response.statusCode, await _read(response));
      }().timeout(timeout),
    );
    return _answer(status, text, sent);
  }

  /// Runs [work], which gets the way to send one request. Turns what can go wrong on
  /// the way into an [ApiException].
  Future<T> _guard<T>(Future<T> Function(_Send request) work) async {
    HttpClientRequest? request;
    var asked = (method: '', path: '');
    final since = Stopwatch()..start();
    void log({
      int? status,
      String? number,
      RequestProblem? problem,
      int? systemError,
    }) => debugLog.add(
      RequestEntry(
        method: asked.method,
        path: asked.path,
        took: since.elapsed,
        status: status,
        number: number,
        problem: problem,
        systemError: systemError,
      ),
    );
    Future<HttpClientResponse> send(
      String method,
      String path, {
      Json? body,
      Map<String, String>? query,
      _Content? content,
    }) async {
      asked = (method: method, path: path);
      since.reset();
      final opened = await _client.openUrl(method, address.api(path, query));
      request = opened;
      // A redirect could carry the token to another server.
      opened.followRedirects = false;
      if (token case final token?) {
        opened.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        opened.headers.contentType = ContentType.json;
        opened.add(utf8.encode(jsonEncode(body)));
      }
      if (content != null) {
        await _upload(opened, content);
        // How long that took says more about the file than about the server.
        since.reset();
      }
      final response = await opened.close();
      if (RequestEntry.isNews(response.statusCode, since.elapsed)) {
        log(
          status: response.statusCode,
          number: response.headers.value('x-request-id'),
        );
      }
      return response;
    }

    try {
      return await work(send);
    } on TimeoutException {
      request?.abort();
      log(problem: RequestProblem.tookTooLong);
      throw ApiException.offline;
    } on HandshakeException catch (error) {
      log(
        problem: RequestProblem.notSecure,
        systemError: error.osError?.errorCode,
      );
      throw const ApiException(
        ApiProblem.notNull9,
        'The connection to that server is not secure, so it was stopped.',
      );
    } on FileSystemException {
      rethrow;
    } on IOException catch (error) {
      log(
        problem: RequestProblem.noConnection,
        systemError: systemErrorOf(error),
      );
      throw ApiException.offline;
    } on FormatException {
      log(problem: RequestProblem.notNull9);
      throw ApiException.notNull9;
    }
  }

  /// Sends [content]. It may take long, as long as something keeps moving.
  Future<void> _upload(HttpClientRequest request, _Content content) async {
    request.contentLength = content.size;
    request.headers.contentType = ContentType.binary;
    Timer watch() => Timer(timeout, request.abort);
    var stalled = watch();
    try {
      await request.addStream(
        content.parts.map((part) {
          stalled.cancel();
          stalled = watch();
          return part;
        }),
      );
    } on Object {
      request.abort();
      rethrow;
    } finally {
      stalled.cancel();
    }
  }

  /// What the server said, or an [ApiException] if it refused.
  ///
  /// [sent] is the token that the request had. What the server says about it says nothing
  /// about a newer one.
  Object? _answer(int status, String text, String? sent) {
    if (status == HttpStatus.noContent) return null;
    final Object? answer;
    try {
      answer = jsonDecode(text);
    } on FormatException {
      // A proxy answers by itself when the server behind it is down.
      if (status >= 500) throw ApiException.offline;
      throw ApiException.notNull9;
    }
    if (status case >= 200 && < 300) return answer;
    if (answer case {
      'error':
          {'code': final String code, 'message': final String message} &&
          final Json error,
    }) {
      final problem = switch (code) {
        'unauthorized' => ApiProblem.signedOut,
        'forbidden' => ApiProblem.forbidden,
        'not_found' || 'gone' || 'no_login_service' => ApiProblem.notFound,
        'too_many_requests' => ApiProblem.tooFast,
        'slow_mode' => ApiProblem.slowMode,
        'joining_paused' => ApiProblem.joiningPaused,
        'conflict' => ApiProblem.conflict,
        'answer_changed' => ApiProblem.answerChanged,
        'form_changed' => ApiProblem.formChanged,
        'two_factor_needed' => ApiProblem.codeNeeded,
        'two_factor_wrong' => ApiProblem.codeWrong,
        'security_key_wrong' => ApiProblem.keyWrong,
        'certificate_wrong' => ApiProblem.cardWrong,
        'not_approved' => ApiProblem.notApproved,
        'not_reachable' => ApiProblem.notReachable,
        'not_accepted' => ApiProblem.notAccepted,
        'stale' => ApiProblem.stale,
        'needs_group' => ApiProblem.needsGroup,
        'unavailable' => ApiProblem.notReady,
        'login_service_ended' => ApiProblem.loginEnded,
        'account_tied' => ApiProblem.accountTied,
        'login_service_changed' => ApiProblem.loginChanged,
        'session_resting' => ApiProblem.resting,
        'sign_in_over' => ApiProblem.loginOver,
        'no_account' => ApiProblem.noAccount,
        'wrong_code' => ApiProblem.hostCodeWrong,
        'username_taken' => ApiProblem.usernameTaken,
        'login_has_account' => ApiProblem.loginHasAccount,
        'login_service_down' => ApiProblem.loginDown,
        'someone_else' => ApiProblem.someoneElse,
        'fresh_sign_in_needed' => ApiProblem.loginNeeded,
        'guest_pass_not_valid' => ApiProblem.passNotValid,
        'guests_off' => ApiProblem.guestsOff,
        'nobody_there' => ApiProblem.nobodyThere,
        'too_many_guests' => ApiProblem.tooManyGuests,
        'name_in_use' => ApiProblem.nameInUse,
        _ => ApiProblem.refused,
      };
      if (sent != null &&
          sent == token &&
          (problem.endsSession || problem == ApiProblem.resting)) {
        onSignedOut?.call(problem);
      }
      throw ApiException(
        problem,
        message,
        roleId: _idIn(error, 'role_id'),
        userId: _idIn(error, 'user_id'),
        secondStep: _secondStepIn(error),
        code: code,
        waitSeconds: switch (error['wait_seconds']) {
          final int seconds => seconds,
          _ => null,
        },
        fields: _fieldsIn(error),
      );
    }
    throw ApiException.notNull9;
  }

  static SecondStep? _secondStepIn(Json error) {
    try {
      return SecondStep.read(error['second_step']);
    } on TypeError {
      throw ApiException.notNull9;
    }
  }

  static Map<String, String> _fieldsIn(Json error) => {
    if (error['fields'] case final List<Object?> fields)
      for (final field in fields)
        if (field case {
          'field_id': final String id,
          'problem': final String problem,
        })
          id: problem,
  };

  static String? _idIn(Json error, String name) => switch (error[name]) {
    final String id => id,
    _ => null,
  };

  static Future<String> _read(
    HttpClientResponse response, {
    int limit = _largestAnswer,
  }) async {
    final bytes = BytesBuilder(copy: false);
    await for (final part in response) {
      bytes.add(part);
      if (bytes.length > limit) throw ApiException.notNull9;
    }
    return utf8.decode(bytes.takeBytes());
  }

  static String get _deviceName => switch (Platform.operatingSystem) {
    'linux' => 'Linux',
    'windows' => 'Windows',
    'android' => 'Android',
    final other => other,
  };

  @override
  Future<bool> hasInvitePage() async {
    HttpClientRequest? request;
    try {
      return await () async {
        final opened = request = await _client.getUrl(address.invitePage);
        opened.followRedirects = false;
        final response = await opened.close();
        final isPage =
            response.statusCode == HttpStatus.ok &&
            response.headers.contentType?.mimeType == ContentType.html.mimeType;
        // What it says does not matter.
        await response.listen((_) {}).cancel();
        return isPage;
      }().timeout(timeout);
    } on Exception {
      request?.abort();
      return false;
    }
  }

  @override
  Future<HostInfo> about() async {
    final sent = token;
    final (status, text) = await _guard(
      (request) => () async {
        final response = await request('GET', '/about');
        final status = response.statusCode;
        try {
          return (status, await _read(response, limit: _largestAbout));
        } on ApiException {
          return (status, '');
        } on FormatException {
          return (status, '');
        }
      }().timeout(timeout),
    );
    // Those may work a little later.
    if (status == HttpStatus.tooManyRequests || status >= 500) {
      _answer(status, text, sent);
    }
    if (status != HttpStatus.ok) return HostInfo.nothing;
    try {
      return HostInfo.read(jsonDecode(text));
    } on FormatException {
      return HostInfo.nothing;
    }
  }

  @override
  Future<SignedIn> signIn({
    required String username,
    required String password,
    Proof? proof,
  }) => readAnswer(
    _ask(
      'POST',
      '/sign-in',
      body: {
        'username': username,
        'password': password,
        ...?proof?.toJson(),
        'device_name': _deviceName,
      },
    ),
    SignedIn.fromJson,
  );

  @override
  Future<SignedIn> setUp({
    required String code,
    required String username,
    required String password,
    String? displayName,
  }) => readAnswer(
    _ask(
      'POST',
      '/setup',
      body: {
        'code': code,
        'username': username,
        'password': password,
        'display_name': ?displayName,
        'device_name': _deviceName,
      },
    ),
    SignedIn.fromJson,
  );

  @override
  Future<SignedIn> register({
    required String invite,
    required String username,
    required String password,
    String? displayName,
  }) => readAnswer(
    _ask(
      'POST',
      '/register',
      body: {
        'invite': invite,
        'username': username,
        'password': password,
        'display_name': ?displayName,
        'device_name': _deviceName,
      },
    ),
    SignedIn.fromJson,
  );

  static String get _loginDevice => 'Null9 on $_deviceName';

  @override
  Future<StartedLogin> startLogin(
    String secretHash,
    WayBack back, {
    Newcomer? newcomer,
  }) => _startLogin('/own-login/attempts', secretHash, back, {
    'newcomer': ?newcomer?.toJson(),
  });

  Future<StartedLogin> _startLogin(
    String path,
    String secretHash,
    WayBack back,
    Json more,
  ) => readAnswer(
    _ask(
      'POST',
      path,
      body: {
        'secret_hash': secretHash,
        'back': back.toJson(),
        'device_name': _loginDevice,
        ...more,
      },
    ),
    StartedLogin.fromJson,
  );

  @override
  Future<SignedIn> signInWithLogin(
    FinishedLogin login, {
    Newcomer? newcomer,
    String? code,
    Proof? proof,
  }) => readAnswer(
    _ask(
      'POST',
      '/own-login/sign-in',
      body: {
        ...login.toJson(),
        'newcomer': ?newcomer?.toJson(),
        'tie_code': ?code,
        ...?proof?.toJson(),
      },
    ),
    SignedIn.fromJson,
  );

  @override
  Future<StartedLogin> startOwnLogin(
    String secretHash,
    WayBack back,
    LoginAim aim,
  ) => _startLogin('/me/own-login/attempts', secretHash, back, {'aim': aim});

  @override
  Future<void> confirmLogin(FinishedLogin login, LoginAim aim) => _ask(
    'POST',
    '/me/own-login/confirm',
    body: {...login.toJson(), 'aim': aim},
  );

  @override
  Future<String> tieAccount(
    FinishedLogin login, {
    required String password,
    Proof? proof,
  }) => readAnswer(
    _ask(
      'POST',
      '/me/own-login/tie',
      body: {...login.toJson(), 'password': password, ...?proof?.toJson()},
    ),
    (json) => json['token'] as String,
  );

  /// Null where the server has no such thing.
  static Future<T?> _ifThere<T>(Future<T> answer) async {
    try {
      return await answer;
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<OwnLogin?> ownLogin() =>
      _ifThere(readAnswer(_ask('GET', '/me/own-login'), OwnLogin.fromJson));

  @override
  Future<List<TiedAccount>?> tiedAccounts() => _ifThere(
    readAnswers(_ask('GET', '/own-login/accounts'), TiedAccount.fromJson),
  );

  @override
  Future<void> signOut() => _ask('POST', '/sign-out');

  @override
  Future<Account> me() => readAnswer(_ask('GET', '/me'), Account.fromJson);

  @override
  Future<Account> updateMe({String? displayName, String? about}) => readAnswer(
    _ask('PATCH', '/me', body: {'display_name': ?displayName, 'about': ?about}),
    Account.fromJson,
  );

  @override
  Future<Account> setPicture(Uint8List picture) =>
      readAnswer(_send('PUT', '/me/picture', picture), Account.fromJson);

  /// Sends a small file as it is.
  Future<Object?> _send(String method, String path, Uint8List file) async {
    final sent = token;
    final (status, text) = await _guard((request) async {
      final response = await request(
        method,
        path,
        content: (size: file.length, parts: Stream.value(file)),
      ).timeout(_longestSend);
      return (response.statusCode, await _read(response).timeout(timeout));
    });
    return _answer(status, text, sent);
  }

  @override
  Future<Account> removePicture() =>
      readAnswer(_ask('DELETE', '/me/picture'), Account.fromJson);

  @override
  Future<Profile> profile(String userId) =>
      readAnswer(_ask('GET', '/users/$userId'), Profile.fromJson);

  @override
  Future<ServerVersion?> serverVersion() async {
    try {
      return await readAnswer(_ask('GET', '/version'), ServerVersion.fromJson);
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<MachineHealth?> machineHealth() async {
    try {
      return await readAnswer(_ask('GET', '/health'), MachineHealth.fromJson);
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<List<HealthRow>> healthHistory() =>
      readAnswers(_ask('GET', '/health/history'), HealthRow.fromJson);

  @override
  Future<void> updateServer(Identity who, {Proof? proof}) =>
      _ask('POST', '/version/update', body: _proven(who, proof));

  @override
  Future<void> deleteAccount(Identity who, {Proof? proof}) =>
      _ask('POST', '/me/delete', body: _proven(who, proof));

  @override
  Future<TwoFactorStatus> twoFactor() =>
      readAnswer(_ask('GET', '/me/two-factor'), TwoFactorStatus.fromJson);

  /// The body of a change to the second step.
  static Json _proven(Identity who, Proof? proof) => {
    ...who.toJson(),
    ...?proof?.toJson(),
  };

  @override
  Future<AuthenticatorKey> startTwoFactor(Identity who, {Proof? proof}) =>
      readAnswer(
        _ask('POST', '/me/two-factor', body: _proven(who, proof)),
        AuthenticatorKey.fromJson,
      );

  @override
  Future<List<String>> confirmTwoFactor(
    String code, {
    required bool signOutOthers,
  }) => readAnswer(
    _ask(
      'POST',
      '/me/two-factor/confirm',
      body: {'code': code, 'sign_out_others': signOutOthers},
    ),
    readRecoveryCodes,
  );

  @override
  Future<List<String>> newRecoveryCodes(Identity who, {Proof? proof}) =>
      readAnswer(
        _ask(
          'POST',
          '/me/two-factor/recovery-codes',
          body: _proven(who, proof),
        ),
        readRecoveryCodes,
      );

  @override
  Future<void> turnOffTwoFactor(Identity who, {Proof? proof}) =>
      _ask('POST', '/me/two-factor/off', body: _proven(who, proof));

  @override
  Future<void> removeAuthenticatorApp(Identity who, {Proof? proof}) =>
      _ask('POST', '/me/two-factor/app/remove', body: _proven(who, proof));

  @override
  Future<KeyChallenge> startSecurityKey(Identity who, {Proof? proof}) =>
      readAnswer(
        _ask('POST', '/me/two-factor/security-keys', body: _proven(who, proof)),
        KeyChallenge.fromJson,
      );

  @override
  Future<List<String>> confirmSecurityKey(
    KeyProof answer, {
    required String name,
    required bool signOutOthers,
  }) => readAnswer(
    _ask(
      'POST',
      '/me/two-factor/security-keys/confirm',
      body: {
        'challenge_id': answer.challengeId,
        'credential': answer.credential,
        'name': name,
        'sign_out_others': signOutOthers,
      },
    ),
    readRecoveryCodes,
  );

  @override
  Future<void> removeSecurityKey(String keyId, Identity who, {Proof? proof}) =>
      _ask(
        'POST',
        '/me/two-factor/security-keys/$keyId/remove',
        body: _proven(who, proof),
      );

  @override
  Future<CardChallenge> startCard(Identity who, {Proof? proof}) => readAnswer(
    _ask('POST', '/me/two-factor/certificates', body: _proven(who, proof)),
    CardChallenge.fromJson,
  );

  @override
  Future<List<String>> confirmCard(
    NewCard answer, {
    required String name,
    required bool signOutOthers,
  }) => readAnswer(
    _ask(
      'POST',
      '/me/two-factor/certificates/confirm',
      body: {
        ...answer.toJson(),
        'name': name,
        'sign_out_others': signOutOthers,
      },
    ),
    readRecoveryCodes,
  );

  @override
  Future<void> removeCard(String cardId, Identity who, {Proof? proof}) => _ask(
    'POST',
    '/me/two-factor/certificates/$cardId/remove',
    body: _proven(who, proof),
  );

  @override
  Future<List<ServerSummary>> servers() =>
      readAnswers(_ask('GET', '/servers'), ServerSummary.fromJson);

  @override
  Future<ServerDetails> server(String serverId) =>
      readAnswer(_ask('GET', '/servers/$serverId'), ServerDetails.fromJson);

  @override
  Future<List<ServerTheme>?> serverThemes(String serverId) async {
    try {
      return await readAnswers(
        _ask('GET', '/servers/$serverId/themes'),
        ServerTheme.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<ServerTheme> shareTheme(String serverId, Uint8List theme) =>
      readAnswer(
        _send('POST', '/servers/$serverId/themes', theme),
        ServerTheme.fromJson,
      );

  @override
  Future<Uint8List> readServerTheme(
    String serverId,
    String themeId, {
    required int limit,
  }) => _readAll('/servers/$serverId/themes/$themeId', limit);

  @override
  Future<void> removeServerTheme(String serverId, String themeId) =>
      _ask('DELETE', '/servers/$serverId/themes/$themeId');

  @override
  Future<EmojiList?> serverEmoji(String serverId) async {
    try {
      return await readAnswer(
        _ask('GET', '/servers/$serverId/emoji'),
        EmojiList.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<ServerEmoji> addEmoji(
    String serverId,
    String name,
    Uint8List picture,
  ) => readAnswer(
    _send(
      'POST',
      '/servers/$serverId/emoji',
      utf8.encode(jsonEncode({'name': name, 'image': base64.encode(picture)})),
    ),
    ServerEmoji.fromJson,
  );

  @override
  Future<void> addLinkPreview(
    String messageId,
    String url,
    FoundPreview preview,
  ) => _send(
    'POST',
    '/messages/$messageId/previews',
    utf8.encode(
      jsonEncode({
        'url': url,
        'title': preview.title,
        'description': preview.description,
        if (preview.picture case final picture?)
          'picture': base64.encode(picture),
      }),
    ),
  );

  @override
  Future<void> removeLinkPreview(String messageId, String previewId) =>
      _ask('DELETE', '/messages/$messageId/previews/$previewId');

  @override
  Future<Uint8List> readLinkPicture(String previewId) =>
      _readAll('/link-previews/$previewId', maxLinkPictureBytes);

  @override
  Future<void> renameEmoji(String serverId, String emojiId, String name) =>
      _ask('PATCH', '/servers/$serverId/emoji/$emojiId', body: {'name': name});

  @override
  Future<void> removeEmoji(String serverId, String emojiId) =>
      _ask('DELETE', '/servers/$serverId/emoji/$emojiId');

  @override
  Future<Uint8List> readEmoji(String emojiId) =>
      _readAll('/emoji/$emojiId', maxEmojiBytes);

  @override
  Future<GifList?> serverGifs(String serverId) async {
    try {
      return await readAnswer(
        _ask('GET', '/servers/$serverId/gifs'),
        GifList.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<ServerGif> addGif(String serverId, String name, Uint8List gif) =>
      readAnswer(
        _send(
          'POST',
          '/servers/$serverId/gifs',
          utf8.encode(jsonEncode({'name': name, 'file': base64.encode(gif)})),
        ),
        ServerGif.fromJson,
      );

  @override
  Future<void> renameGif(String serverId, String gifId, String name) =>
      _ask('PATCH', '/servers/$serverId/gifs/$gifId', body: {'name': name});

  @override
  Future<void> removeGif(String serverId, String gifId) =>
      _ask('DELETE', '/servers/$serverId/gifs/$gifId');

  @override
  Future<Uint8List> readGif(String gifId) =>
      _readAll('/gifs/$gifId', maxGifBytes);

  @override
  Future<String> shareGif(String channelId, String gifId) => readAnswer(
    _ask('POST', '/channels/$channelId/gifs', body: {'gif_id': gifId}),
    (json) => json['id'] as String,
  );

  @override
  Future<List<ServerSoundPack>?> serverSoundPacks(String serverId) async {
    try {
      return await readAnswers(
        _ask('GET', '/servers/$serverId/sound-packs'),
        ServerSoundPack.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<ServerSoundPack> shareSoundPack(String serverId, Uint8List pack) =>
      readAnswer(
        _send('POST', '/servers/$serverId/sound-packs', pack),
        ServerSoundPack.fromJson,
      );

  @override
  Future<Uint8List> readServerSoundPack(
    String serverId,
    String packId, {
    required int limit,
  }) => _readAll('/servers/$serverId/sound-packs/$packId', limit);

  @override
  Future<void> removeServerSoundPack(String serverId, String packId) =>
      _ask('DELETE', '/servers/$serverId/sound-packs/$packId');

  @override
  Future<Welcome?> welcome(String serverId) async {
    try {
      return await readAnswer(
        _ask('GET', '/servers/$serverId/welcome'),
        Welcome.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<void> setDailyMessage(
    String serverId, {
    required String heading,
    required String text,
    DateTime? endsAt,
  }) => _ask(
    'PUT',
    '/servers/$serverId/daily-message',
    body: {
      'heading': heading,
      'text': text,
      'ends_at': endsAt?.toUtc().toIso8601String(),
    },
  );

  @override
  Future<void> removeDailyMessage(String serverId) =>
      _ask('DELETE', '/servers/$serverId/daily-message');

  @override
  Future<void> dailyMessageSeen(String serverId, String messageId) => _ask(
    'PUT',
    '/servers/$serverId/daily-message/seen',
    body: {'id': messageId},
  );

  @override
  Future<Set<String>> viewers(String channelId) => readAnswer(
    _ask('GET', '/channels/$channelId/people').then((ids) => {'ids': ids}),
    (json) => {for (final id in json['ids'] as List) id as String},
  );

  @override
  Future<List<Member>> members(String serverId) async {
    const pageSize = 200;
    final all = <Member>[];
    while (true) {
      final page = await readAnswers(
        _ask(
          'GET',
          '/servers/$serverId/members',
          query: {if (all.isNotEmpty) 'after': all.last.id},
        ),
        Member.fromJson,
      );
      all.addAll(page);
      if (page.length < pageSize) return all;
    }
  }

  @override
  Future<ServerSummary> createServer(String name, {Json? moveIn}) => readAnswer(
    _ask('POST', '/servers', body: {'name': name, 'move_in': ?moveIn}),
    ServerSummary.fromJson,
  );

  @override
  Future<List<String>> moveIn(String serverId, Json moveIn) => readAnswer(
    _ask('POST', '/servers/$serverId/move-in', body: moveIn),
    (json) => (json['roles'] as List).cast<String>().toList(),
  );

  @override
  Future<void> handOver(
    String serverId,
    String userId,
    Identity who, {
    Proof? proof,
  }) => _ask(
    'PUT',
    '/servers/$serverId/owner',
    body: {'user_id': userId, ..._proven(who, proof)},
  );

  @override
  Future<void> deleteServer(String serverId, Identity who, {Proof? proof}) =>
      _ask('POST', '/servers/$serverId/delete', body: _proven(who, proof));

  @override
  Future<String> createInvite(
    String serverId, {
    required int maxUses,
    required int expiresInHours,
    String? roleId,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/invites',
      body: {
        'max_uses': maxUses,
        'expires_in_hours': expiresInHours,
        'role_id': ?roleId,
      },
    ),
    (json) => json['code'] as String,
  );

  @override
  Future<String> acceptInvite(String code) => readAnswer(
    _ask('POST', '/invites/accept', body: {'code': code}),
    (json) => json['server_id'] as String,
  );

  @override
  Future<String> createChannel(
    String serverId, {
    required String name,
    required ChannelKind kind,
    String? groupId,
    List<PermissionOverride> overrides = const [],
    VoiceSound? sound,
    bool addsToGroup = false,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/channels',
      body: {
        'name': name,
        'kind': kind.name,
        'group_id': ?groupId,
        if (overrides.isNotEmpty)
          'overrides': [
            for (final entry in overrides)
              {...entry.toJson(), 'knows_parts': true},
          ],
        'sound': ?sound?.toJson(),
        // A server that can't do this refuses, so the channel is never too open.
        if (addsToGroup) 'follows_group': true,
      },
    ),
    (json) => json['id'] as String,
  );

  @override
  Future<String> makeTemporaryChannel(
    String serverId, {
    required String groupId,
    required String name,
    int? maxPeople,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/channels',
      body: {
        'name': name,
        'kind': ChannelKind.voice.name,
        'group_id': groupId,
        'temporary': {'max_people': maxPeople},
      },
    ),
    (json) => json['id'] as String,
  );

  @override
  Future<void> renameTemporaryChannel(String channelId, String name) =>
      _ask('PATCH', '/channels/$channelId/temporary', body: {'name': name});

  @override
  Future<void> limitTemporaryChannel(String channelId, int? maxPeople) => _ask(
    'PATCH',
    '/channels/$channelId/temporary',
    body: {'max_people': maxPeople},
  );

  @override
  Future<List<BoardDetails>> boards(String channelId) => readAnswers(
    _ask('GET', '/channels/$channelId/boards'),
    BoardDetails.fromJson,
  );

  @override
  Future<(BoardDetails, List<Json>)> board(String boardId) => readAnswer(
    _ask('GET', '/boards/$boardId'),
    (json) => (
      BoardDetails.fromJson(json['board'] as Json),
      [for (final shape in json['shapes'] as List) shape as Json],
    ),
  );

  @override
  Future<BoardDetails> makeBoard(String channelId, String name) => readAnswer(
    _ask('POST', '/channels/$channelId/boards', body: {'name': name}),
    BoardDetails.fromJson,
  );

  @override
  Future<void> changeBoard(String boardId, {String? name, bool? hasGrid}) =>
      _ask(
        'PATCH',
        '/boards/$boardId',
        body: {'name': ?name, 'grid': ?hasGrid},
      );

  @override
  Future<void> keepBoard(String boardId) =>
      _ask('PATCH', '/boards/$boardId', body: {'kept': true});

  @override
  Future<void> setBoardBackground(String boardId, String? fileId) =>
      fileId == null
      ? _ask('DELETE', '/boards/$boardId/background')
      : _ask('PUT', '/boards/$boardId/background', body: {'file_id': fileId});

  @override
  Future<BoardDetails> openBoard(String boardId) =>
      readAnswer(_ask('POST', '/boards/$boardId/open'), BoardDetails.fromJson);

  @override
  Future<void> closeBoard(String boardId) =>
      _ask('POST', '/boards/$boardId/close');

  @override
  Future<void> deleteBoard(String boardId) =>
      _ask('DELETE', '/boards/$boardId');

  @override
  Future<Message> message(String messageId) =>
      readAnswer(_ask('GET', '/messages/$messageId'), Message.fromJson);

  @override
  Future<MessagePage> messages(
    String channelId, {
    int? before,
    int? after,
    int? limit,
  }) => readAnswer(
    _ask(
      'GET',
      '/channels/$channelId/messages',
      query: {
        if (before != null) 'before': '$before',
        if (after != null) 'after': '$after',
        if (limit != null) 'limit': '$limit',
      },
    ),
    MessagePage.fromJson,
  );

  @override
  Future<MessagePage> replies(
    String rootId, {
    int? before,
    int? after,
    int? limit,
  }) => readAnswer(
    _ask(
      'GET',
      '/messages/$rootId/replies',
      query: {
        if (before != null) 'before': '$before',
        if (after != null) 'after': '$after',
        if (limit != null) 'limit': '$limit',
      },
    ),
    MessagePage.fromJson,
  );

  @override
  Future<MessagePage> search(String serverId, String query, {int? before}) =>
      readAnswer(
        _ask(
          'POST',
          '/servers/$serverId/search',
          body: {'query': query, 'before': ?before},
        ),
        MessagePage.fromJson,
      );

  @override
  Future<ThreadPage> threads(String serverId, {int? before}) => readAnswer(
    _ask(
      'GET',
      '/servers/$serverId/threads',
      query: {if (before != null) 'before': '$before'},
    ),
    ThreadPage.fromJson,
  );

  @override
  Future<StreamList> streams(String serverId, {int? before}) => readAnswer(
    _ask(
      'GET',
      '/servers/$serverId/streams',
      query: {if (before != null) 'before': '$before'},
    ),
    StreamList.fromJson,
  );

  @override
  Future<StartedStream> startStream(
    String channelId, {
    required String title,
    required String nonce,
    bool tellFollowers = false,
    bool isPlanned = true,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/streams',
      body: {
        'title': title,
        'nonce': nonce,
        if (tellFollowers) 'tell_followers': true,
        if (!isPlanned) 'is_planned': false,
      },
    ),
    StartedStream.fromJson,
  );

  @override
  Future<void> endStream(String streamId) =>
      _ask('POST', '/streams/$streamId/end');

  @override
  Future<Message> startVideo(
    String channelId, {
    required String title,
    required String nonce,
    required String youtubeId,
    required Duration position,
    required bool viewersControl,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/videos',
      body: {
        'title': title,
        'nonce': nonce,
        'youtube_id': youtubeId,
        'position_ms': position.inMilliseconds,
        'viewers_control': viewersControl,
      },
    ),
    Message.fromJson,
  );

  static SharedVideo _readVideo(Json json) =>
      SharedVideo.read(json) ?? (throw const FormatException('No such video'));

  @override
  Future<SharedVideo> video(String videoId) =>
      readAnswer(_ask('GET', '/videos/$videoId'), _readVideo);

  @override
  Future<SharedVideo> setPlayback(
    String videoId, {
    required int revision,
    required bool isPlaying,
    required Duration position,
  }) => readAnswer(
    _ask(
      'PUT',
      '/videos/$videoId/playback',
      body: {
        'revision': revision,
        'playing': isPlaying,
        'position_ms': position.inMilliseconds,
      },
    ),
    _readVideo,
  );

  @override
  Future<void> letViewersControl(String videoId, {required bool mayThey}) =>
      _ask(
        'PUT',
        '/videos/$videoId/control',
        body: {'viewers_control': mayThey},
      );

  @override
  Future<List<Counter>> counters(String channelId) => readAnswer(
    _ask('GET', '/channels/$channelId/counters'),
    (json) => listOf(json['counters'], Counter.fromJson),
  );

  @override
  Future<Counter> addCounter(
    String channelId, {
    required String name,
    int number = 0,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/counters',
      body: {'name': name, 'number': number},
    ),
    Counter.fromJson,
  );

  @override
  Future<void> count(String counterId, CounterStep step) =>
      _ask('POST', '/counters/$counterId/count', body: {'step': step.name});

  @override
  Future<void> changeCounter(String counterId, {String? name, int? number}) =>
      _ask(
        'PATCH',
        '/counters/$counterId',
        body: {'name': ?name, 'number': ?number},
      );

  @override
  Future<void> removeCounter(String counterId) =>
      _ask('DELETE', '/counters/$counterId');

  @override
  Future<Message> showCounter(
    String streamId,
    String counterId,
    CounterCorner corner,
  ) => readAnswer(
    _ask(
      'PUT',
      '/streams/$streamId/counter',
      body: {'counter_id': counterId, 'corner': corner.id},
    ),
    Message.fromJson,
  );

  @override
  Future<Message> hideCounter(String streamId) => readAnswer(
    _ask('DELETE', '/streams/$streamId/counter'),
    Message.fromJson,
  );

  @override
  Future<void> follow(String rootId, {required bool isFollowing}) =>
      _ask('PUT', '/messages/$rootId/follow', body: {'following': isFollowing});

  @override
  Future<Message> send(
    String channelId, {
    required String body,
    required String nonce,
    String? threadRootId,
    List<String> fileIds = const [],
    NewPoll? poll,
    List<AskedDay>? freeTimes,
    NewGameVote? gameVote,
    FilledIn? form,
    bool asksAi = false,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/messages',
      body: {
        'body': body,
        'nonce': nonce,
        'thread_root_id': ?threadRootId,
        if (fileIds.isNotEmpty) 'file_ids': fileIds,
        if (poll case (:final answers, :final several, :final minutes))
          'poll': {'answers': answers, 'several': several, 'minutes': minutes},
        if (freeTimes != null)
          'free_times': {
            'days': [for (final day in freeTimes) day.toJson()],
          },
        'game_vote': ?gameVote?.toJson(),
        if (form case (:final id, :final version, :final answers))
          'form': {
            'id': id,
            'version': version,
            'answers': [
              for (final MapEntry(:key, :value) in answers.entries)
                {'field_id': key, 'value': value},
            ],
          },
        if (asksAi) 'ask_ai': true,
      },
    ),
    Message.fromJson,
  );

  @override
  Future<Message> sendRoll(
    String channelId, {
    required String dice,
    required String nonce,
    String? threadRootId,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/messages',
      body: {'roll': dice, 'nonce': nonce, 'thread_root_id': ?threadRootId},
    ),
    Message.fromJson,
  );

  @override
  Future<FreeTimes> freeTimes(String messageId) => readAnswer(
    _ask('GET', '/messages/$messageId/free-times'),
    FreeTimes.fromJson,
  );

  @override
  Future<FreeTimes> answerFreeTimes(
    String messageId,
    Marks? marks, {
    required String? insteadOf,
  }) => readAnswer(
    _ask(
      'PUT',
      '/messages/$messageId/free-times',
      body: {
        'days': marks == null ? const <String>[] : writeMarks(marks),
        'instead_of': insteadOf,
      },
    ),
    FreeTimes.fromJson,
  );

  @override
  Future<List<ChannelForm>> forms(String channelId) => readAnswer(
    _ask('GET', '/channels/$channelId/forms'),
    (json) => listOf(json['forms'], ChannelForm.fromJson),
  );

  @override
  Future<ChannelForm> createForm(String channelId, ChannelForm form) =>
      readAnswer(
        _ask('POST', '/channels/$channelId/forms', body: form.toJson()),
        ChannelForm.fromJson,
      );

  @override
  Future<ChannelForm> changeForm(ChannelForm form) => readAnswer(
    _ask('PUT', '/forms/${form.id}', body: form.toJson()),
    ChannelForm.fromJson,
  );

  @override
  Future<void> deleteForm(String formId) => _ask('DELETE', '/forms/$formId');

  @override
  Future<Message> vote(String messageId, Set<int> answers) => readAnswer(
    _ask(
      'PUT',
      '/messages/$messageId/vote',
      body: {'answers': answers.toList()},
    ),
    Message.fromJson,
  );

  @override
  Future<Poll> votes(String messageId) =>
      readAnswer(_ask('GET', '/messages/$messageId/votes'), Poll.fromJson);

  @override
  Future<Message> endPoll(String messageId) => readAnswer(
    _ask('POST', '/messages/$messageId/poll/end'),
    Message.fromJson,
  );

  @override
  Future<Message> voteOnGames(String messageId, VoteChoice choice) =>
      readAnswer(
        _ask(
          'PUT',
          '/messages/$messageId/game-vote',
          body: {
            'games': choice.games.toList(),
            'times': choice.times.toList(),
          },
        ),
        Message.fromJson,
      );

  @override
  Future<GameVote> gameVote(String messageId) => readAnswer(
    _ask('GET', '/messages/$messageId/game-vote'),
    GameVote.fromJson,
  );

  @override
  Future<Message> endGameVote(String messageId) => readAnswer(
    _ask('POST', '/messages/$messageId/game-vote/end'),
    Message.fromJson,
  );

  @override
  Future<Message> decideGameVote(
    String messageId, {
    required int? game,
    required int? time,
  }) => readAnswer(
    _ask(
      'POST',
      '/messages/$messageId/game-vote/decide',
      body: {'game': ?game, 'time': ?time},
    ),
    Message.fromJson,
  );

  @override
  Future<Message> edit(String messageId, String body) => readAnswer(
    _ask('PATCH', '/messages/$messageId', body: {'body': body}),
    Message.fromJson,
  );

  @override
  Future<void> delete(String messageId) =>
      _ask('DELETE', '/messages/$messageId');

  @override
  Future<Message> react(
    String messageId,
    String emoji, {
    required bool reacted,
    String? customId,
    String? userId,
  }) => readAnswer(
    _ask(
      'PUT',
      '/messages/$messageId/reactions',
      body: {
        'emoji': emoji,
        'custom_id': ?customId,
        'reacted': reacted,
        'user_id': ?userId,
      },
    ),
    Message.fromJson,
  );

  @override
  Future<List<Reaction>> reactions(String messageId) => readAnswers(
    _ask('GET', '/messages/$messageId/reactions'),
    Reaction.fromJson,
  );

  @override
  Future<List<Pin>> pins(String channelId) => readAnswer(
    _ask('GET', '/channels/$channelId/pins'),
    (json) => listOf(json['pins'], Pin.fromJson),
  );

  @override
  Future<SharedPage> sharedIn(
    String channelId, {
    SharedKind? kind,
    String? authorId,
    String name = '',
    String? before,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/shared',
      body: {
        'kind': ?kind?.id,
        'author_id': ?authorId,
        if (name.isNotEmpty) 'name': name,
        'before': ?before,
      },
    ),
    SharedPage.fromJson,
  );

  @override
  Future<List<SharedBy>> sharedBy(String channelId) => readAnswer(
    _ask('GET', '/channels/$channelId/shared/people'),
    (json) => listOf(json['people'], SharedBy.fromJson),
  );

  @override
  Future<ServerSpace> space(String serverId) =>
      readAnswer(_ask('GET', '/servers/$serverId/space'), ServerSpace.fromJson);

  @override
  Future<(List<OldFile>, bool)> oldFiles(
    String serverId, {
    required int largerThan,
    required int olderThan,
    String? channelId,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/space/files',
      body: {
        'larger_than': largerThan,
        'older_than': olderThan,
        'channel_id': ?channelId,
      },
    ),
    (json) =>
        (listOf(json['files'], OldFile.fromJson), json['has_more'] as bool),
  );

  @override
  Future<FilesTotal> clearFiles(
    String serverId,
    List<String> ids, {
    List<String> pinnedIds = const [],
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/space/clearings',
      body: {'file_ids': ids, 'pinned_file_ids': pinnedIds},
    ),
    FilesTotal.fromJson,
  );

  @override
  Future<FilesTotal> bringBack(String serverId, String clearingId) =>
      readAnswer(
        _ask('DELETE', '/servers/$serverId/space/clearings/$clearingId'),
        FilesTotal.fromJson,
      );

  @override
  Future<MachineSpace> machineSpace() =>
      readAnswer(_ask('GET', '/space'), MachineSpace.fromJson);

  @override
  Future<FilesTotal> freeCleared(String upTo) => readAnswer(
    _ask('POST', '/space/free', body: {'up_to': upTo}),
    FilesTotal.fromJson,
  );

  @override
  Future<Message> pin(String messageId, {required bool pinned}) => readAnswer(
    _ask(pinned ? 'PUT' : 'DELETE', '/messages/$messageId/pin'),
    Message.fromJson,
  );

  @override
  Future<CopySize> copySize(
    String channelId, {
    DateTime? since,
    DateTime? until,
    int? largest,
  }) => readAnswer(
    _ask(
      'GET',
      '/channels/$channelId/copy',
      query: {
        'since': ?since?.toUtc().toIso8601String(),
        'until': ?until?.toUtc().toIso8601String(),
        if (largest != null) 'largest': '$largest',
      },
    ),
    CopySize.fromJson,
  );

  @override
  Future<Message> announceCopy(String channelId, {required String nonce}) =>
      readAnswer(
        _ask('POST', '/channels/$channelId/copy', body: {'nonce': nonce}),
        Message.fromJson,
      );

  @override
  Future<DecisionPage> decisions(String channelId, {int? before}) => readAnswer(
    _ask(
      'GET',
      '/channels/$channelId/decisions',
      query: {'limit': '100', 'before': ?before?.toString()},
    ),
    DecisionPage.fromJson,
  );

  @override
  Future<Decision> decide(
    String messageId, {
    required String line,
    String? replaces,
  }) => readAnswer(
    _ask(
      'PUT',
      '/messages/$messageId/decision',
      body: {'line': line, 'replaces': replaces},
    ),
    Decision.fromJson,
  );

  @override
  Future<void> removeDecision(String decisionId) =>
      _ask('DELETE', '/decisions/$decisionId');

  @override
  Future<void> markRead(String channelId, int seq) =>
      _ask('PUT', '/channels/$channelId/read', body: {'seq': seq});

  @override
  Future<void> markThreadRead(String rootId, int seq) =>
      _ask('PUT', '/messages/$rootId/read', body: {'seq': seq});

  @override
  Future<String> announceFile(
    String channelId, {
    required String name,
    required int size,
    PictureShape? spoiler,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/files',
      body: {
        'name': name,
        'size': size,
        if (spoiler case (:final width, :final height))
          'spoiler': {'width': width, 'height': height},
      },
    ),
    (json) => json['id'] as String,
  );

  /// How long the answer to an upload may take once everything was handed to the
  /// system, which can still hold a few megabytes that are on their way.
  static const _lastPart = Duration(minutes: 2);

  @override
  Future<void> uploadFile(String fileId, int size, Stream<List<int>> content) =>
      _uploadTo('/files/$fileId/content', size, content);

  @override
  Future<void> uploadBackupPart(
    String partId,
    int size,
    Stream<List<int>> content,
  ) => _uploadTo('/me/direct/backup/parts/$partId/content', size, content);

  Future<void> _uploadTo(
    String path,
    int size,
    Stream<List<int>> content,
  ) async {
    const changed = FileSystemException('The file changed');
    var read = 0;
    final isRead = Completer<void>();
    final sent = token;
    final (status, text) = await _guard((request) async {
      final response = request(
        'PUT',
        path,
        content: (
          size: size,
          parts: content.transform(
            StreamTransformer.fromHandlers(
              handleData: (part, sink) {
                read += part.length;
                read > size ? sink.addError(changed) : sink.add(part);
              },
              handleDone: (sink) {
                if (read < size) sink.addError(changed);
                if (!isRead.isCompleted) isRead.complete();
                sink.close();
              },
            ),
          ),
        ),
      );
      final answer = await Future.any([
        response,
        isRead.future.then((_) => response.timeout(_lastPart)),
      ]);
      return (answer.statusCode, await _read(answer).timeout(timeout));
    });
    _answer(status, text, sent);
  }

  @override
  Future<void> setPictureWords(String fileId, String words) =>
      _ask('PUT', '/files/$fileId/words', body: {'words': words});

  @override
  Future<String> pictureWords(String fileId) => readAnswer(
    _ask('GET', '/files/$fileId/words'),
    (json) => json['words'] as String,
  );

  @override
  Future<void> removePictureWords(String fileId) =>
      _ask('DELETE', '/files/$fileId/words');

  @override
  Future<void> cancelFile(String fileId) => _ask('DELETE', '/files/$fileId');

  @override
  Future<Uint8List> readFile(String fileId, {required int limit}) =>
      _readAll('/files/$fileId', limit);

  @override
  Future<Uint8List> readStart(String fileId, {required int bytes}) async {
    final start = BytesBuilder(copy: false);
    await _receive('/files/$fileId', (parts) async {
      await for (final part in parts) {
        start.add(part);
        if (start.length >= bytes) break;
      }
    });
    final all = start.takeBytes();
    return all.length > bytes ? all.sublist(0, bytes) : all;
  }

  @override
  Future<Uint8List> readPicture(String pictureId) =>
      _readAll('/pictures/$pictureId', maxPictureBytes);

  @override
  Future<Account> setStatus(PersonStatus status) => readAnswer(
    _ask('PUT', '/me/status', body: status.toJson()),
    Account.fromJson,
  );

  @override
  Future<Account> setLook({
    required String? nameEffect,
    required String? frame,
  }) => readAnswer(
    _ask('PUT', '/me/look', body: {'name_effect': nameEffect, 'frame': frame}),
    Account.fromJson,
  );

  @override
  Future<Account> setBanner(Uint8List banner) =>
      readAnswer(_send('PUT', '/me/banner', banner), Account.fromJson);

  @override
  Future<Account> removeBanner() =>
      readAnswer(_ask('DELETE', '/me/banner'), Account.fromJson);

  @override
  Future<Uint8List> readBanner(String bannerId) =>
      _readAll('/banners/$bannerId', maxBannerBytes);

  @override
  Future<List<SharedGame>> myGames() => readAnswer(
    _ask('GET', '/me/games'),
    (json) => [
      for (final game in json['games'] as List)
        SharedGame.fromJson(game as Json),
    ],
  );

  @override
  Future<void> changeMyGames({
    List<SharedGame> add = const [],
    List<String> remove = const [],
  }) => _ask(
    'PATCH',
    '/me/games',
    body: {
      'add': [for (final game in add) game.toJson()],
      'remove': remove,
    },
  );

  @override
  Future<void> stopSharingGames() => _ask('DELETE', '/me/games');

  @override
  Future<GameComparison> compareGames(String serverId, Set<String> userIds) =>
      readAnswer(
        _ask(
          'POST',
          '/servers/$serverId/games/compare',
          body: {
            'user_ids': [...userIds],
          },
        ),
        GameComparison.fromJson,
      );

  @override
  Future<Account> setJoinSound(Uint8List sound) =>
      readAnswer(_send('PUT', '/me/join-sound', sound), Account.fromJson);

  @override
  Future<Account> removeJoinSound() =>
      readAnswer(_ask('DELETE', '/me/join-sound'), Account.fromJson);

  @override
  Future<Uint8List> readJoinSound(String soundId) =>
      _readAll('/join-sounds/$soundId', maxJoinSoundBytes);

  Future<Uint8List> _readAll(String path, int limit) async {
    final bytes = BytesBuilder(copy: false);
    await _receive(path, (parts) async {
      await for (final part in parts) {
        bytes.add(part);
        if (bytes.length > limit) {
          throw const ApiException(
            ApiProblem.refused,
            'That file is too large to show.',
          );
        }
      }
    });
    return bytes.takeBytes();
  }

  @override
  Future<void> downloadFile(
    String fileId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  }) => _download('/files/$fileId', target, size, onProgress);

  @override
  Future<void> downloadBackupPart(
    String partId,
    File target, {
    required int size,
    void Function(int received)? onProgress,
  }) => _download(
    '/me/direct/backup/parts/$partId/content',
    target,
    size,
    onProgress,
  );

  Future<void> _download(
    String path,
    File target,
    int size,
    void Function(int received)? onProgress,
  ) => _receive(path, (parts) async {
    var received = 0;
    final file = await target.open(mode: FileMode.write);
    try {
      await for (final part in parts) {
        received += part.length;
        // Or a server could fill the disk.
        if (received > size) {
          throw const ApiException(
            ApiProblem.refused,
            'The file is larger than the server said.',
          );
        }
        await file.writeFrom(part);
        onProgress?.call(received);
      }
    } finally {
      await file.close();
    }
  });

  /// Has [take] receive a file. It may take long, as long as something keeps
  /// coming.
  Future<void> _receive(
    String path,
    Future<void> Function(Stream<List<int>> parts) take,
  ) => _guard((request) async {
    final sent = token;
    final response = await request('GET', path).timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      final text = await _read(response).timeout(timeout);
      _answer(response.statusCode, text, sent);
      throw ApiException.notNull9;
    }
    await take(response.timeout(timeout));
  });

  @override
  Future<CallGrant> joinCall(String channelId) =>
      readAnswer(_ask('POST', '/channels/$channelId/call'), CallGrant.fromJson);

  @override
  Future<Map<String, MoveResult>> splitCall(
    String channelId,
    List<Team> teams,
  ) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/teams',
      body: {
        'teams': [for (final team in teams) team.target],
      },
    ),
    (json) => MoveResult.readAll(json['people'] as List),
  );

  @override
  Future<Map<String, MoveResult>> endTeams(String channelId) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/teams/end',
    ).then((people) => {'people': people}),
    (json) => MoveResult.readAll(json['people'] as List),
  );

  @override
  Future<void> answerTeams(String channelId, {required bool go}) =>
      _ask('POST', '/channels/$channelId/teams/answer', body: {'go': go});

  @override
  Future<void> showTeams(String channelId, List<Team> teams) => _ask(
    'PUT',
    '/channels/$channelId/teams/shown',
    body: {
      'teams': [for (final team in teams) team.shown],
    },
  );

  @override
  Future<void> hideTeams(String channelId) =>
      _ask('DELETE', '/channels/$channelId/teams/shown');

  @override
  Future<void> setPrioritySpeaker(String channelId, {required bool on}) =>
      _ask(on ? 'PUT' : 'DELETE', '/channels/$channelId/call/priority');

  @override
  Future<TableDetails> table(String channelId) =>
      readAnswer(_ask('GET', '/channels/$channelId/table'), readTable);

  @override
  Future<DiceRoll> rollDice(
    String channelId,
    String dice, {
    bool hidden = false,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/table/rolls',
      body: {'dice': dice, if (hidden) 'hidden': true},
    ),
    DiceRoll.fromJson,
  );

  @override
  Future<void> setGameMaster(String channelId, {required bool on}) =>
      _ask(on ? 'PUT' : 'DELETE', '/channels/$channelId/table/game-master');

  @override
  Future<TurnList> setTurns(String channelId, TurnList turns) => readAnswer(
    _ask('PUT', '/channels/$channelId/table/turns', body: turns.toJson()),
    TurnList.fromJson,
  );

  @override
  Future<TurnList> nextTurn(String channelId, {required int revision}) =>
      readAnswer(
        _ask(
          'POST',
          '/channels/$channelId/table/turns/next',
          body: {'revision': revision},
        ),
        TurnList.fromJson,
      );

  @override
  Future<void> setHand(String channelId, {required bool isUp}) =>
      _ask(isUp ? 'PUT' : 'DELETE', '/channels/$channelId/call/hand');

  @override
  Future<void> lowerHand(String channelId, String userId) =>
      _ask('DELETE', '/channels/$channelId/call/members/$userId/hand');

  @override
  Future<void> setBreak(String channelId, {required bool isOn}) =>
      _ask(isOn ? 'PUT' : 'DELETE', '/channels/$channelId/call/break');

  @override
  Future<Round?> round(String channelId) => readAnswer(
    _ask('GET', '/channels/$channelId/round').then((round) => {'round': round}),
    (json) => switch (json['round']) {
      final round? => Round.fromJson(round as Json),
      null => null,
    },
  );

  @override
  Future<Round> startReadyCheck(String channelId) => readAnswer(
    _ask('POST', '/channels/$channelId/round/ready-check'),
    Round.fromJson,
  );

  @override
  Future<void> sayReady(
    String channelId,
    String roundId, {
    required bool isReady,
  }) => _ask(
    isReady ? 'PUT' : 'DELETE',
    '/channels/$channelId/rounds/$roundId/ready',
  );

  @override
  Future<void> stopRound(String channelId, String roundId) =>
      _ask('DELETE', '/channels/$channelId/rounds/$roundId');

  @override
  Future<void> setCallLine(String channelId, String text) =>
      _ask('PUT', '/channels/$channelId/call/line', body: {'text': text});

  @override
  Future<void> removeCallLine(String channelId) =>
      _ask('DELETE', '/channels/$channelId/call/line');

  @override
  Future<int> serverTime() =>
      readAnswer(_ask('GET', '/clock'), (json) => json['now'] as int);

  @override
  Future<void> startTimer(String channelId, TimerPlan plan) =>
      _ask('PUT', '/channels/$channelId/timer', body: plan.toJson());

  @override
  Future<void> stopTimer(String channelId) =>
      _ask('DELETE', '/channels/$channelId/timer');

  @override
  Future<void> knock(String channelId, {String message = ''}) => _ask(
    'PUT',
    '/channels/$channelId/call/knock',
    body: {'message': message},
  );

  @override
  Future<void> takeKnockBack(String channelId) =>
      _ask('DELETE', '/channels/$channelId/call/knock');

  @override
  Future<OwnKnockNews?> ownKnock(String channelId) async {
    try {
      return await readAnswer(
        _ask('GET', '/channels/$channelId/call/knock'),
        (json) => (
          letInBy: json['let_in_by'] as String?,
          secondsLeft: json['seconds_left'] as int,
        ),
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<List<Knock>> knocks(String channelId) => readAnswers(
    _ask('GET', '/channels/$channelId/call/knocks'),
    Knock.fromJson,
  );

  @override
  Future<void> letIn(String channelId, String userId) =>
      _ask('POST', '/channels/$channelId/call/knocks/$userId/let-in');

  @override
  Future<void> poke(String serverId, String userId, {String message = ''}) =>
      _ask(
        'POST',
        '/servers/$serverId/members/$userId/poke',
        body: {'message': message},
      );

  @override
  Future<void> setAcceptsPokes(bool on) =>
      _ask('PUT', '/me/pokes', body: {'on': on});

  @override
  Future<GameServerPanel> gameServers(String serverId) => readAnswer(
    _ask('GET', '/servers/$serverId/game-servers'),
    GameServerPanel.fromJson,
  );

  @override
  Future<List<GameServerChoice>?> gameServerChoices(String serverId) =>
      readAnswer(
        _ask('GET', '/servers/$serverId/game-servers/choices'),
        readGameServerChoices,
      );

  @override
  Future<void> chooseGameServers(String serverId, List<String> ids) => _ask(
    'PUT',
    '/servers/$serverId/game-servers/choices',
    body: {'ids': ids},
  );

  @override
  Future<void> restartGameServer(String serverId, String id) => _ask(
    'POST',
    '/servers/$serverId/game-servers/${Uri.encodeComponent(id)}/restart',
  );

  @override
  Future<List<PlannedEvent>> plannedEvents(String serverId) => readAnswers(
    _ask('GET', '/servers/$serverId/events'),
    PlannedEvent.fromJson,
  );

  @override
  Future<PlannedEvent> planEvent(
    String serverId,
    EventPlan plan, {
    required String nonce,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/events',
      body: {...plan.toJson(), 'nonce': nonce},
    ),
    PlannedEvent.fromJson,
  );

  @override
  Future<PlannedEvent> changeEvent(String eventId, EventPlan plan) =>
      readAnswer(
        _ask('PUT', '/events/$eventId', body: plan.toJson()),
        PlannedEvent.fromJson,
      );

  @override
  Future<void> callOffEvent(String eventId) =>
      _ask('DELETE', '/events/$eventId');

  @override
  Future<void> removeEventPost(String eventId) =>
      _ask('DELETE', '/events/$eventId/post');

  @override
  Future<PlannedEvent> answerEvent(String eventId, {required bool isComing}) =>
      readAnswer(
        _ask('PUT', '/events/$eventId/answer', body: {'coming': isComing}),
        PlannedEvent.fromJson,
      );

  @override
  Future<PlannedEvent> setEventReminder(String eventId, {required bool on}) =>
      readAnswer(
        _ask('PUT', '/events/$eventId/reminder', body: {'on': on}),
        PlannedEvent.fromJson,
      );

  @override
  Future<void> setEventReminders(bool on) =>
      _ask('PUT', '/me/event-reminders', body: {'on': on});

  @override
  Future<List<Prediction>> predictions(String channelId) async {
    final found = await readAnswers(
      _ask('GET', '/channels/$channelId/predictions'),
      (json) =>
          (prediction: Prediction.fromJson(json, heardAt: DateTime.now())),
    );
    return [for (final one in found) ?one.prediction];
  }

  @override
  Future<void> askPrediction(String channelId, NewPrediction asked) =>
      _ask('POST', '/channels/$channelId/predictions', body: asked.toJson());

  @override
  Future<void> guess(
    String channelId,
    String predictionId, {
    required int answer,
    required int points,
  }) => _ask(
    'PUT',
    '/channels/$channelId/predictions/$predictionId/guess',
    body: {'answer': answer, 'points': points},
  );

  @override
  Future<void> closePrediction(String channelId, String predictionId) =>
      _ask('POST', '/channels/$channelId/predictions/$predictionId/close');

  @override
  Future<void> settlePrediction(
    String channelId,
    String predictionId,
    int answer,
  ) => _ask(
    'POST',
    '/channels/$channelId/predictions/$predictionId/result',
    body: {'answer': answer},
  );

  @override
  Future<void> callOffPrediction(String channelId, String predictionId) =>
      _ask('DELETE', '/channels/$channelId/predictions/$predictionId');

  @override
  Future<WhisperChoices> whisperChoices() =>
      readAnswer(_ask('GET', '/me/whispers'), WhisperChoices.fromJson);

  @override
  Future<void> setWhispersOn({required bool on}) =>
      _ask('PUT', '/me/whispers', body: {'on': on});

  @override
  Future<void> setWhispersBlocked(String userId, {required bool blocked}) =>
      _ask(blocked ? 'PUT' : 'DELETE', '/me/whispers/blocked/$userId');

  @override
  Future<FriendLists> friends() =>
      readAnswer(_ask('GET', '/me/friends'), FriendLists.fromJson);

  @override
  Future<void> addFriend(String userId) => _ask('PUT', '/me/friends/$userId');

  @override
  Future<void> removeFriend(String userId) =>
      _ask('DELETE', '/me/friends/$userId');

  @override
  Future<WhisperGrant> whisperTo(String channelId) => readAnswer(
    _ask('POST', '/channels/$channelId/whisper'),
    WhisperGrant.fromJson,
  );

  @override
  Future<ShareGrant> shareInCall(String channelId, {bool withSound = false}) =>
      readAnswer(
        _ask(
          'POST',
          '/channels/$channelId/share',
          query: withSound ? {'sound': 'true'} : null,
        ),
        ShareGrant.fromJson,
      );

  @override
  Future<ShareGrant> watchCall(String channelId) => readAnswer(
    _ask('POST', '/channels/$channelId/watch'),
    ShareGrant.fromJson,
  );

  @override
  Future<ShareGrant> speakToViewers(String channelId) => readAnswer(
    _ask('POST', '/channels/$channelId/share-voice'),
    ShareGrant.fromJson,
  );

  @override
  Future<String> sessionId() async {
    final all = await readAnswers(
      _ask('GET', '/me/sessions'),
      (json) => (id: json['id'] as String, isThis: json['current'] == true),
    );
    final here = all.where((one) => one.isThis).firstOrNull;
    return here?.id ?? (throw ApiException.notNull9);
  }

  @override
  Future<void> testUpload(
    int size,
    Stream<List<int>> content, {
    required Future<void> stopped,
  }) async {
    final sent = token;
    final (status, text) = await _guard(
      (request) => Future.any([
        () async {
          final response = await request(
            'POST',
            '/me/upload-test',
            content: (size: size, parts: content),
          );
          return (response.statusCode, await _read(response));
        }(),
        // Ends the request too.
        stopped.then((_) => throw TimeoutException(null)),
      ]),
    );
    _answer(status, text, sent);
  }

  @override
  Future<CheckPlace?> startSoundCheck() async {
    try {
      return await readAnswer(
        _ask('POST', '/me/sound-check'),
        CheckPlace.fromJson,
      );
    } on ApiException catch (error) {
      if (const {
        ApiProblem.offline,
        ApiProblem.notNull9,
        ApiProblem.signedOut,
      }.contains(error.problem)) {
        rethrow;
      }
      return null;
    }
  }

  @override
  Future<void> endSoundCheck() => _ask('DELETE', '/me/sound-check');

  @override
  Future<NotificationSettings> notificationSettings() => readAnswer(
    _ask('GET', '/me/notifications'),
    NotificationSettings.fromJson,
  );

  @override
  Future<void> setDoNotDisturb(bool on) =>
      _ask('PUT', '/me/do-not-disturb', body: {'on': on});

  @override
  Future<void> setServerNotifications(String serverId, NotifyLevel level) =>
      _ask(
        'PUT',
        '/servers/$serverId/notifications',
        body: {'level': level.name},
      );

  @override
  Future<void> setChannelNotifications(String channelId, NotifyLevel? level) =>
      _ask(
        'PUT',
        '/channels/$channelId/notifications',
        body: {'level': level?.name},
      );

  @override
  Future<Map<String, Object?>> sharedSettings() => readAnswer(
    _ask('GET', '/me/settings'),
    (json) => json['settings'] as Json,
  );

  @override
  Future<void> changeSharedSettings(Map<String, Object?> settings) =>
      _ask('PATCH', '/me/settings', body: {'settings': settings});

  @override
  Future<void> muteServer(String serverId, bool on) =>
      _ask('PUT', '/servers/$serverId/notifications/mute', body: {'on': on});

  @override
  Future<void> muteChannel(String channelId, bool on) =>
      _ask('PUT', '/channels/$channelId/notifications/mute', body: {'on': on});

  @override
  Future<void> followStreams(String userId, bool on) =>
      _ask(on ? 'PUT' : 'DELETE', '/me/stream-follows/$userId');

  @override
  void close() => _client.close(force: true);
}
