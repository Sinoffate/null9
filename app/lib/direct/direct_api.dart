import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../call/keys/messages.dart';
import '../permissions/http_permission_api.dart' show Ask;
import '../own_login/models.dart';
import '../two_factor/models.dart';

/// What the server knows about this device and the person's others.
class DirectSettings {
  DirectSettings.fromJson(Json json)
    : serverKey = base64Decode(json['server_key'] as String),
      whoMayWrite = json['who_may_write'] as String,
      knowsDirect = json.containsKey('connect_directly'),
      connectDirectly = json['connect_directly'] as bool?,
      state = json['state'] as String,
      ownConversation = json['own_conversation'] as String?,
      devices = listOf(json['devices'], ServerDevice.fromJson),
      packagesLeft = json['packages_left'] as int;

  final Uint8List serverKey;
  final String whoMayWrite;

  /// Whether this server can help devices connect directly.
  final bool knowsDirect;

  /// Null until the person chose.
  final bool? connectDirectly;

  /// Of this device: `new`, `waiting` or `approved`.
  final String state;
  final String? ownConversation;
  final List<ServerDevice> devices;
  final int packagesLeft;
}

class ServerDevice {
  ServerDevice.fromJson(Json json)
    : sessionId = json['session_id'] as String,
      name = json['name'] as String,
      state = json['state'] as String;

  final String sessionId;
  final String name;
  final String state;
}

/// A device that should be in a conversation and is not.
typedef WaitingDevice = ({String userId, String sessionId, String reason});

/// What the server says about a conversation.
class ServerConversation {
  ServerConversation.fromJson(this.json)
    : id = json['id'] as String,
      kind = ConversationKind.values.byName(json['kind'] as String),
      people = (json['people'] as List).cast<String>(),
      runBy = json['run_by'] as String?,
      state = json['state'] as String,
      groupId = json['group_id'] as String?,
      lastNumber = json['last_number'] as int,
      read = json['read'] as int,
      notifies = json['level'] != 'nothing',
      waiting = listOf(
        json['waiting'],
        (one) => (
          userId: one['user_id'] as String,
          sessionId: one['session_id'] as String,
          reason: one['reason'] as String,
        ),
      ),
      needsGroup = json['needs_group'] as bool,
      isDirect = json['direct'] == true;

  /// As it came, to keep it for when there is no connection.
  final Json json;
  final String id;
  final ConversationKind kind;

  /// Everyone, in the order in which they came.
  final List<String> people;
  final String? runBy;
  final String state;
  final String? groupId;
  final int lastNumber;
  final int read;
  final bool notifies;
  final List<WaitingDevice> waiting;
  final bool needsGroup;

  /// Whether the server helps the devices in it to connect directly.
  final bool isDirect;

  bool get isClosed => state == 'closed';

  /// The other one of a pair, or null.
  String? otherThan(String me) => kind == ConversationKind.pair
      ? people.where((id) => id != me).firstOrNull
      : null;
}

/// An entry as the server gives it.
class ServerEntry {
  const ServerEntry(this.entry, {this.sha256});

  /// Without contents if they are not on the server.
  final LineEntry entry;

  /// Of the contents that only the devices have, or null.
  final Uint8List? sha256;

  int get number => entry.number;

  /// Whether this is only the place of a message.
  bool get isPlace => sha256 != null;

  /// The session of the device that made it.
  String? get from => entry.from?.split(':').last;

  LineEntry withContents(Uint8List contents) => LineEntry(
    number: entry.number,
    kind: entry.kind,
    groupId: entry.groupId,
    epoch: entry.epoch,
    from: entry.from,
    nonce: entry.nonce,
    sentAt: entry.sentAt,
    data: contents,
  );
}

/// Sends bytes as they are.
typedef SendBytes = Future<Object?> Function(
  String method,
  String path,
  Uint8List bytes,
);

/// The locked backup as the server has it.
class ServerBackup {
  ServerBackup.fromJson(Json json)
    : version = json['version'] as int,
      index = base64Decode(json['index'] as String),
      updatedAt = DateTime.parse(json['updated_at'] as String).toLocal(),
      size = json['size'] as int;

  final int version;
  final Uint8List index;
  final DateTime updatedAt;
  final int size;
}

typedef Placed = ({int number, DateTime sentAt});

/// Everything that `docs/direct-message-interface.md` describes, apart from the contents of
/// files. Each call throws an [ApiException] when it does not work out.
class DirectApi {
  const DirectApi(this._ask, this._send);

  final Ask _ask;
  final SendBytes _send;

  /// Null for a server that is older than private messages.
  Future<DirectSettings?> settings() async {
    try {
      return await readAnswer(
        _ask('GET', '/me/direct'),
        DirectSettings.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  /// Null without one.
  Future<ServerBackup?> backup() async {
    try {
      return await readAnswer(
        _ask('GET', '/me/direct/backup'),
        ServerBackup.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  /// Answers the id under which the part can be uploaded.
  Future<String> announceBackupPart(int size) => readAnswer(
    _ask('POST', '/me/direct/backup/parts', body: {'size': size}),
    (json) => json['id'] as String,
  );

  /// Puts [backup] in place of the version [replaces], or of none if that is 0.
  Future<void> replaceBackup(SealedIndex backup, {required int replaces}) =>
      _ask(
        'PUT',
        '/me/direct/backup',
        body: {
          'replaces': replaces,
          'index': base64Encode(backup.index),
          'parts': backup.parts,
        },
      );

  Future<void> deleteBackup() => _ask('DELETE', '/me/direct/backup');

  Future<void> setWhoMayWrite(String choice) =>
      _ask('PUT', '/me/direct', body: {'who_may_write': choice});

  Future<void> setConnectDirectly(bool isOn) =>
      _ask('PUT', '/me/direct', body: {'connect_directly': isOn});

  Future<void> sendPackages(NewPackages packages) => _ask(
    'PUT',
    '/me/key-packages',
    body: {
      'packages': [for (final one in packages.packages) base64Encode(one)],
      if (packages.lastResort case final last?)
        'last_resort': base64Encode(last),
    },
  );

  Future<void> askToBeApproved() => _ask('POST', '/me/direct/ask');

  Future<void> approve(String sessionId) =>
      _ask('POST', '/me/direct/devices/$sessionId/approve');

  /// Ends the sign-in of another device. It is fine if that has ended already.
  Future<void> endSession(String sessionId) async {
    try {
      await _ask('DELETE', '/me/sessions/$sessionId');
    } on ApiException catch (error) {
      if (error.problem != ApiProblem.notFound) rethrow;
    }
  }

  Future<ServerConversation> start(
    StartedGroup group, {
    Identity? who,
    Proof? proof,
  }) => readAnswer(
    _ask(
      'POST',
      '/me/direct/start',
      body: {
        'group': _group(group),
        'nonce': group.nonce,
        if (who != null) ...{'start_over': true, ...who.toJson()},
        ...?proof?.toJson(),
      },
    ),
    ServerConversation.fromJson,
  );

  Future<List<ServerConversation>> conversations() => readAnswer(
    _ask('GET', '/conversations'),
    (json) => listOf(json['conversations'], ServerConversation.fromJson),
  );

  /// Null for one that this device can't see, or that is gone.
  Future<ServerConversation?> conversation(String id) async {
    try {
      return await readAnswer(
        _ask('GET', '/conversations/$id'),
        ServerConversation.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  Future<List<OfferedDevice>> packagesForNew(Set<String> userIds) => readAnswer(
    _ask(
      'POST',
      '/conversations/key-packages',
      body: {
        'user_ids': [...userIds],
      },
    ),
    _devices,
  );

  /// Those of the devices that wait here, and of the new people [userIds].
  Future<List<OfferedDevice>> packages(
    String id, [
    Set<String> userIds = const {},
  ]) => readAnswer(
    _ask(
      'POST',
      '/conversations/$id/key-packages',
      body: {
        'user_ids': [...userIds],
      },
    ),
    _devices,
  );

  static List<OfferedDevice> _devices(Json json) => listOf(
    json['devices'],
    (one) => OfferedDevice(
      identity: '${one['user_id'] as String}:${one['session_id'] as String}',
      keyPackage: base64Decode(one['key_package'] as String),
    ),
  );

  Future<ServerConversation> create(
    ConversationKind kind,
    Set<String> userIds,
    StartedGroup group,
  ) => readAnswer(
    _ask(
      'POST',
      '/conversations',
      body: {
        'kind': kind.name,
        'user_ids': [...userIds],
        'group': _group(group),
        'nonce': group.nonce,
      },
    ),
    ServerConversation.fromJson,
  );

  Future<void> startGroup(String id, StartedGroup group) => _ask(
    'POST',
    '/conversations/$id/group',
    body: {'group': _group(group), 'nonce': group.nonce},
  );

  static Json _group(StartedGroup group) => {
    'group_id': group.groupId,
    'group_info': base64Encode(group.groupInfo),
    if (group.commit case final commit?) 'commit': base64Encode(commit),
    if (group.welcome case final welcome?) 'welcome': base64Encode(welcome),
  };

  Future<void> accept(String id) => _ask('POST', '/conversations/$id/accept');
  Future<void> decline(String id) => _ask('POST', '/conversations/$id/decline');

  Future<void> setRead(String id, int number) =>
      _ask('PUT', '/conversations/$id/read', body: {'number': number});

  Future<void> setNotifies(String id, {required bool notifies}) => _ask(
    'PUT',
    '/conversations/$id/notifications',
    body: {'level': notifies ? 'all' : 'nothing'},
  );

  Future<({List<ServerEntry> entries, bool hasMore})> entries(
    String id, {
    required int after,
  }) => readAnswer(
    _ask('GET', '/conversations/$id/entries', query: {'after': '$after'}),
    (json) => (
      entries: listOf(json['entries'], readEntry),
      hasMore: json['has_more'] as bool,
    ),
  );

  static ServerEntry readEntry(Json json) => ServerEntry(
    _entry(json),
    sha256: switch (json) {
      {'kind': 'message', 'data': null, 'sha256': final String hash} =>
        base64Decode(hash),
      _ => null,
    },
  );

  static LineEntry _entry(Json json) => LineEntry(
    number: json['number'] as int,
    kind: LineKind.values.byName(json['kind'] as String),
    groupId: json['group_id'] as String,
    epoch: json['epoch'] as int,
    from: switch (json['from']) {
      final Json from =>
        '${from['user_id'] as String}:${from['session_id'] as String}',
      _ => null,
    },
    nonce: json['nonce'] as String?,
    sentAt: DateTime.parse(json['sent_at'] as String).millisecondsSinceEpoch,
    data: switch (json['data']) {
      final String data => base64Decode(data),
      _ => Uint8List(0),
    },
  );

  /// Null while nobody has added this device.
  Future<ReceivedWelcome?> welcome(String id) async {
    try {
      return await readAnswer(
        _ask('GET', '/conversations/$id/welcome'),
        (json) => ReceivedWelcome(
          groupId: json['group_id'] as String,
          epoch: json['epoch'] as int,
          confirmationTag: base64Decode(json['confirmation_tag'] as String),
          welcome: base64Decode(json['welcome'] as String),
          number: json['number'] as int,
        ),
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  /// Sends what the library made: a message, a commit, or the wish to leave. With
  /// [isDirect], a message only gets its place, and its contents don't go to the server.
  Future<Placed> post(String id, NextStep step, {bool isDirect = false}) {
    final data = base64Encode(step.data);
    final (path, more) = switch (step.kind) {
      NextKind.message => (
        'messages',
        {
          if (isDirect) ...{
            'sha256': base64Encode(sha256.convert(step.data).bytes),
            'size': step.data.length,
          } else
            'message': data,
          'quiet': step.quiet,
          'file_ids': step.fileIds,
        },
      ),
      NextKind.commit => (
        'commits',
        {
          'commit': data,
          if (step.welcome case final welcome?)
            'welcome': base64Encode(welcome),
          'taken_out': step.takenOut,
        },
      ),
      NextKind.leave => ('leave', {'proposal': data}),
      _ => throw ArgumentError.value(step.kind),
    };
    return _placed(
      _ask(
        'POST',
        '/conversations/$id/$path',
        body: {
          'nonce': step.nonce,
          'group_id': step.groupId,
          'epoch': step.epoch,
          ...more,
        },
      ),
    );
  }

  /// Brings the contents of a message that has only its place there. The server refuses them
  /// with [ApiProblem.stale] once the place has ended.
  Future<void> fill(String id, int number, Uint8List sealed) =>
      _send('PUT', '/conversations/$id/entries/$number/message', sealed);

  /// Passes something to the device [to] that helps to connect directly. The answer never
  /// says whether it got there.
  Future<void> signal(
    String id, {
    required String to,
    required String connection,
    required String data,
  }) => _ask(
    'POST',
    '/conversations/$id/signal',
    body: {'to': to, 'connection': connection, 'data': data},
  );

  /// Leaves a conversation that none of the person's devices is in any more.
  Future<void> leaveLost(String id, String nonce) =>
      _ask('POST', '/conversations/$id/leave', body: {'nonce': nonce});

  static Future<Placed> _placed(Future<Object?> answer) => readAnswer(
    answer,
    (json) => (
      number: json['number'] as int,
      sentAt: DateTime.parse(json['sent_at'] as String),
    ),
  );

  Future<void> have(String id, int number) =>
      _ask('POST', '/conversations/$id/have', body: {'number': number});

  Future<void> putBack(
    String id, {
    required String groupId,
    required int number,
  }) => _ask(
    'POST',
    '/conversations/$id/put-back',
    body: {'group_id': groupId, 'number': number},
  );

  /// [size] is that of the sealed file.
  Future<String> announceFile(String id, int size) => readAnswer(
    _ask('POST', '/conversations/$id/files', body: {'size': size}),
    (json) => json['id'] as String,
  );

  /// This device has a file, or doesn't want it. The server deletes it after the last one.
  Future<void> haveFile(String id) => _ask('POST', '/files/$id/have');
}
