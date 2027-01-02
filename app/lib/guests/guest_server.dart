import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../ai/ai_api.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../celebrations/celebration_api.dart';
import '../direct/direct_api.dart';
import '../game_shelf/shelf_api.dart';
import '../game_news/game_news_api.dart';
import '../permissions/permission_api.dart';
import '../reports/report_api.dart';
import '../tasks/task_api.dart';
import '../tournaments/tournament_api.dart';
import '../waiting_list/waiting_list_api.dart';
import '../welcome/models.dart';
import 'models.dart';

/// Refuses everything that no guest may ask. Nothing of it ever reaches the server.
mixin _Closed {
  @override
  Object? noSuchMethod(Invocation invocation) => Future<Never>.error(
    const ApiException(ApiProblem.notFound, 'A guest can’t do that.'),
  );
}

class _NoPermissions with _Closed implements PermissionApi {}

class _NoAi with _Closed implements AiApi {}

class _NoShelf with _Closed implements ShelfApi {}

class _NoTasks with _Closed implements TaskApi {}

class _NoWaitingLists with _Closed implements WaitingListApi {}

class _NoReports with _Closed implements ReportApi {}

class _NoTournaments with _Closed implements TournamentApi {}

class _NoCelebrations with _Closed implements CelebrationApi {}

class _NoGameNews with _Closed implements GameNewsApi {}

class _NoDirect with _Closed implements DirectApi {}

/// The server of a guest's call, as the rest of the app knows a server: with one voice
/// channel, and everyone in its call as the members.
///
/// What a guest may ask stands here by name. Anything else is refused on this device, also
/// when it is new. The real server refuses it as well.
class GuestServer with _Closed implements Null9Api {
  GuestServer(this._api, {required this.pass, required this._connect});

  /// The id of the only server that a guest has here.
  static const id = 'guest';

  final Null9Api _api;
  final GuestStay pass;
  final Future<LiveSocket> Function() _connect;

  /// Everyone in the call by their id, as the server says it. Empty outside the call.
  Json _people = const {};
  bool _maySpeak = false;
  int _changes = 0;

  /// Whether nobody but guests is in the call. Not known outside of it.
  bool get isWithoutMembers =>
      _people.isNotEmpty && _people.values.every(_isGuest);

  bool get maySpeak => _maySpeak;

  /// The name of someone in the call, or null.
  String? nameOf(String userId) => switch (_people[userId]) {
    final Json person => person['display_name'] as String?,
    _ => userId == pass.userId ? pass.name : null,
  };

  static bool _isGuest(Object? person) => (person! as Json)['is_guest'] == true;

  @override
  String? get token => _api.token;
  @override
  set token(String? token) => _api.token = token;
  @override
  void Function(ApiProblem why)? get onSignedOut => _api.onSignedOut;
  @override
  set onSignedOut(void Function(ApiProblem why)? tell) =>
      _api.onSignedOut = tell;
  @override
  GuestApi get guests => _api.guests;
  @override
  final PermissionApi permissions = _NoPermissions();
  @override
  final ShelfApi shelf = _NoShelf();
  @override
  final TaskApi tasks = _NoTasks();
  @override
  final WaitingListApi waitingLists = _NoWaitingLists();
  @override
  final AiApi ai = _NoAi();
  @override
  final ReportApi reports = _NoReports();
  @override
  final TournamentApi tournaments = _NoTournaments();
  @override
  final CelebrationApi celebrations = _NoCelebrations();
  @override
  final GameNewsApi gameNews = _NoGameNews();
  @override
  final DirectApi direct = _NoDirect();
  @override
  void close() => _api.close();

  @override
  Future<Account> me() async => Account(
    id: pass.userId,
    username: '',
    displayName: pass.name,
    hasJoinSounds: false,
    hasStatuses: false,
  );

  @override
  Future<String> sessionId() async => pass.sessionId;

  /// Not for guests. Without this, the app would ask again and again.
  @override
  Future<Welcome?> welcome(String serverId) async => null;

  @override
  Future<List<ServerSummary>> servers() async => [_server];

  @override
  Future<ServerDetails> server(String serverId) async => _server;

  ServerDetails get _server => ServerDetails(
    id: id,
    name: pass.serverName,
    seq: _changes,
    isRecordingAllowed: false,
    // So that the cameras of others show. A guest has no permission for their own.
    cameraLimits: const CameraLimits(maxCameras: 0),
    channels: [
      Channel(
        id: pass.channelId,
        name: pass.channelName,
        kind: ChannelKind.voice,
        permissions: {'view_channel', 'connect', if (_maySpeak) 'speak'},
      ),
    ],
  );

  @override
  Future<ThreadPage> threads(String serverId, {int? before}) async =>
      const ThreadPage([]);

  @override
  Future<List<Member>> members(String serverId) async => [
    for (final MapEntry(key: userId, :value) in _people.entries)
      if (!_isGuest(value))
        Member(
          id: userId,
          username: '',
          displayName: (value! as Json)['display_name'] as String,
          picture: (value as Json)['picture'] as String?,
        ),
  ];

  @override
  Future<CallGrant> joinCall(String channelId) => guests.call();

  @override
  Future<Uint8List> readPicture(String pictureId) =>
      guests.readPicture(pictureId);

  /// The live connection of a guest, with what it says in the words of a member's.
  Future<LiveSocket> connect() async => _GuestSocket(this, await _connect());

  /// Each message of the server, as those that a member would get for it.
  Iterable<Json> _translate(Json message) => switch (message['type']) {
    'ready' => [
      {
        'type': 'ready',
        'cursors': {id: 0},
      },
    ],
    'people' => _onPeople(message),
    'talking' => [
      {
        'type': 'talking',
        'server_id': id,
        'channels': {pass.channelId: message['people']},
      },
    ],
    final String type
        when type.startsWith('call_') || type.startsWith('watch_') =>
      [message],
    // It may be new, and this app may not know that it is for guests.
    _ => const [],
  };

  List<Json> _onPeople(Json message) {
    final before = _people;
    final couldSpeak = _maySpeak;
    final people = _people = message['people']! as Json;
    _maySpeak = message['may_speak']! as bool;
    Object? look(Json from, String id) => switch (from[id]) {
      final Json person => (person['display_name'], person['picture']),
      _ => null,
    };
    final areNamesSame =
        before.length == people.length &&
        people.keys.every((id) => look(before, id) == look(people, id));
    return [
      if (couldSpeak != _maySpeak)
        _event('access_changed')
      else if (!areNamesSame)
        _event('member_updated'),
      {
        'type': 'presence',
        'server_id': id,
        'online': [
          for (final MapEntry(key: userId, :value) in people.entries)
            if (!_isGuest(value)) userId,
        ],
        'calls': {if (people.isNotEmpty) pass.channelId: people},
        'guests': {
          pass.channelId: {
            for (final MapEntry(key: userId, :value) in people.entries)
              if (_isGuest(value))
                userId: {
                  'name': (value! as Json)['display_name'],
                  'guest_of': (value as Json)['guest_of'],
                  if (userId == pass.userId)
                    'expires_at': pass.expiresAt.toUtc().toIso8601String(),
                },
          },
        },
      },
    ];
  }

  Json _event(String kind) => {
    'type': 'event',
    'server_id': id,
    'seq': ++_changes,
    'kind': kind,
  };

  /// Whether the server takes this from a guest.
  static bool _isForServer(Object? type) => switch (type) {
    'talking' || 'voice_state' => true,
    final String type => type.startsWith('call_') || type.startsWith('watch_'),
    _ => false,
  };
}

class _GuestSocket implements LiveSocket {
  _GuestSocket(this._server, this._socket);

  /// What the server closes with when a pass ends.
  static const _passEnded = 4003;

  final GuestServer _server;
  final LiveSocket _socket;

  @override
  late final Stream<String> messages = _socket.messages.expand((text) {
    try {
      final all = _server._translate(jsonDecode(text) as Json);
      return all.map(jsonEncode).toList();
    } on Object {
      // Whoever reads this finds out that it is broken, and connects again.
      return const ['{}'];
    }
  });

  @override
  int? get closeCode => _socket.closeCode == _passEnded
      ? LiveUpdates.sessionEnded
      : _socket.closeCode;

  @override
  void send(String message) {
    if (GuestServer._isForServer((jsonDecode(message) as Json)['type'])) {
      _socket.send(message);
    }
  }

  @override
  void close() => _socket.close();
}
