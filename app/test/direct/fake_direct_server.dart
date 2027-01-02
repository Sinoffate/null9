import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/random_id.dart';

class ServerDevice {
  ServerDevice(this.userId, this.sessionId, this.name);

  final String userId;
  final String sessionId;
  final String name;
  String state = 'new';
  final packages = <String>[];
  String? lastResort;
  final news = StreamController<Json>.broadcast(sync: true);
  bool isOnline = true;

  bool get hasPackages => packages.isNotEmpty || lastResort != null;
}

class Line {
  Line(this.id, this.kind, this.people, this.runBy);

  final String id;
  final String kind;
  final List<String> people;
  final String? runBy;
  final accepted = <String>{};
  final read = <String, int>{};
  final levels = <String, String>{};
  String groupId = '';
  String? startedWith;
  int epoch = 0;
  final entries = <Json>[];

  /// How many entries are gone.
  int before = 0;
  int get last => before + entries.length;

  /// Whether the group is lost.
  bool needsGroup = false;

  /// The sessions in the group.
  final members = <String>{};
  final welcomes = <String, Json>{};

  /// The people who said that they leave, until a commit takes them out.
  final leaving = <String>{};
}

/// Plays the parts of the Null9 server that `docs/direct-message-interface.md` describes, for
/// several devices. It can't look into the groups, so it believes what an app says about them.
class FakeBackup {
  int version = 0;

  /// As it came, in base64. Null without a backup.
  String? index;
  Set<String> parts = {};
  DateTime updatedAt = DateTime.now().toUtc();
}

class FakeDirectServer {
  /// Those whom nobody can write to now.
  final unreachable = <String>{};

  final devices = <String, ServerDevice>{};
  final lines = <String, Line>{};

  /// Whether it is older than private messages.
  bool isOld = false;

  /// Whether it can't answer yet, as right after it started.
  bool isStarting = false;

  /// Messages take until this is over to get here.
  Completer<void>? slowness;

  /// What was uploaded, by the id of the file.
  final files = <String, List<int>>{};

  /// The devices that have not said that they have a file, once its message was sent.
  final fileWaits = <String, Set<String>>{};

  /// Those that were uploaded once.
  final _uploaded = <String>{};

  /// What a device uploads. The others hear of it if the message was faster.
  void takeFile(String id, List<int> bytes) {
    files[id] = bytes;
    _uploaded.add(id);
    for (final line in lines.values) {
      if (!line.entries.any((one) => (one['file_ids'] as List).contains(id))) {
        continue;
      }
      for (final one in line.members) {
        if (devices[one] case final device?) {
          _tell(device, {
            'type': 'direct_file',
            'conversation_id': line.id,
            'file_id': id,
          });
        }
      }
    }
  }

  /// The locked backup of each person, by their id.
  final backups = <String, FakeBackup>{};

  /// The address of every request, with the session that made it.
  final log = <String>[];

  /// Who chose to connect directly, or not to.
  final direct = <String, bool>{};

  /// Whether what helps devices to connect gets lost.
  bool losesSignals = false;

  /// What `reason` says about a device that waits, by session.
  final reasons = <String, String>{};

  /// The packages handed out, and whose they are.
  final _handedOut = <String, String>{};

  ServerDevice add(String userId, {String name = 'A device'}) {
    final device = ServerDevice(userId, randomId(), name);
    return devices[device.sessionId] = device;
  }

  Never _refuse(ApiProblem problem) => throw ApiException(problem, 'No.');

  /// Answers [me] as `HttpNull9Api` would.
  Future<Object?> ask(
    ServerDevice me,
    String method,
    String path, {
    Json? body,
    Map<String, String>? query,
  }) async {
    if (!me.isOnline) throw ApiException.offline;
    if (!devices.containsKey(me.sessionId)) _refuse(ApiProblem.signedOut);
    if (isOld) _refuse(ApiProblem.notFound);
    if (isStarting) _refuse(ApiProblem.notReady);
    log.add('${me.sessionId} $method $path');
    if (method == 'POST' && path.endsWith('/messages')) await slowness?.future;
    // As it is after a journey over the network.
    final sent = jsonDecode(jsonEncode(body ?? const <String, Object?>{}));
    final answer = _answer(me, method, path, sent as Json, query ?? const {});
    return jsonDecode(jsonEncode(answer));
  }

  /// Runs once, just before an index is put in place.
  void Function()? beforeBackup;

  Object? _backup(ServerDevice me, String what, Json body) {
    final now = backups[me.userId] ??= FakeBackup();
    switch (what) {
      case 'GET':
        if (now.index == null) _refuse(ApiProblem.notFound);
        return {
          'version': now.version,
          'index': now.index,
          'updated_at': now.updatedAt.toIso8601String(),
          'size': [for (final id in now.parts) files[id]!.length]
              .fold(now.index!.length, (sum, one) => sum + one),
        };
      case 'POST parts':
        return {'id': randomId()};
      case 'PUT':
        beforeBackup?.call();
        beforeBackup = null;
        if (body['replaces'] != (now.index == null ? 0 : now.version)) {
          _refuse(ApiProblem.stale);
        }
        final parts = {...(body['parts'] as List).cast<String>()};
        if (!parts.every(files.containsKey)) _refuse(ApiProblem.refused);
        now.parts.difference(parts).forEach(files.remove);
        now
          ..version += 1
          ..index = body['index'] as String
          ..parts = parts
          ..updatedAt = DateTime.now().toUtc();
        return {'version': now.version};
      case 'DELETE':
        now.parts.forEach(files.remove);
        now
          ..version += 1
          ..index = null
          ..parts = {};
        return null;
      default:
        throw StateError('No such request: $what');
    }
  }

  Object? _answer(
    ServerDevice me,
    String method,
    String path,
    Json body,
    Map<String, String> query,
  ) {
    switch ((method, path.substring(1).split('/'))) {
      case ('GET', ['me', 'direct']):
        return {
          'server_key': base64Encode(Uint8List(32)),
          'who_may_write': 'ask',
          'connect_directly': direct[me.userId],
          'state': me.state,
          'own_conversation': ownOf(me.userId)?.id,
          'devices': [
            for (final one in _of(me.userId))
              {
                'session_id': one.sessionId,
                'name': one.name,
                'state': one.state,
              },
          ],
          'packages_left': me.packages.length,
        };
      case ('PUT', ['me', 'direct']):
        if (body['connect_directly'] case final bool isOn) {
          direct[me.userId] = isOn;
          for (final line in lines.values) {
            if (line.kind == 'pair' && line.people.contains(me.userId)) {
              _changed(line);
            }
          }
        }
        return null;
      case (_, ['me', 'direct', 'backup', ...final rest]):
        if (me.state != 'approved') _refuse(ApiProblem.notApproved);
        return _backup(me, '$method ${rest.join(' ')}'.trim(), body);
      case ('PUT', ['me', 'key-packages']):
        me.packages.addAll((body['packages'] as List? ?? []).cast());
        me.lastResort = body['last_resort'] as String? ?? me.lastResort;
        return {'left': me.packages.length};
      case ('POST', ['me', 'direct', 'ask']):
        if (me.state == 'new') _setState(me, 'waiting');
        return null;
      case ('POST', ['me', 'direct', 'start']):
        final isOver = body['start_over'] == true;
        if (!isOver && _of(me.userId).any((one) => one.state == 'approved')) {
          _refuse(ApiProblem.conflict);
        }
        if (isOver) {
          lines.removeWhere(
            (_, line) => line.kind == 'own' && line.people.contains(me.userId),
          );
          for (final one in _of(me.userId)) {
            _setState(one, 'new');
            if (one == me) continue;
            _tell(one, {'type': 'direct_started_over', ..._name(me)});
          }
        }
        final line = Line(randomId(), 'own', [me.userId], null);
        lines[line.id] = line;
        _begin(line, me, body);
        _setState(me, 'approved');
        return _see(line, me);
      case ('POST', ['me', 'direct', 'devices', final id, 'approve']):
        if (me.state != 'approved') _refuse(ApiProblem.notApproved);
        _setState(devices[id]!, 'approved');
        for (final line in lines.values) {
          if (line.people.contains(me.userId)) _changed(line);
        }
        return null;
      case ('DELETE', ['me', 'sessions', final id]):
        end(id);
        return null;
      case ('GET', ['conversations']):
        return {
          'conversations': [
            for (final line in lines.values)
              if (line.people.contains(me.userId)) _see(line, me),
          ],
        };
      case ('POST', ['conversations', 'key-packages']):
        if (me.state != 'approved') _refuse(ApiProblem.notApproved);
        final users = [...(body['user_ids'] as List).cast<String>(), me.userId];
        return _hand([
          for (final id in users)
            ..._approved(id, orElse: () => _refuse(ApiProblem.notReachable)),
        ], me);
      case ('POST', ['conversations']):
        for (final line in lines.values) {
          if (line.startedWith == body['nonce']) return _see(line, me);
        }
        final users = (body['user_ids'] as List).cast<String>();
        final kind = body['kind'] as String;
        if (kind == 'pair') {
          for (final line in lines.values) {
            if (line.kind == 'pair' &&
                line.people.contains(me.userId) &&
                line.people.contains(users.single)) {
              return _see(line, me);
            }
          }
        }
        final line = Line(randomId(), kind, [
          me.userId,
          ...users,
        ], kind == 'group' ? me.userId : null)..accepted.add(me.userId);
        lines[line.id] = line;
        _begin(line, me, body);
        _changed(line);
        return _see(line, me);
      case ('POST', ['files', final id, 'have']):
        final waits = fileWaits[id];
        if (waits != null && waits.remove(me.sessionId) && waits.isEmpty) {
          files.remove(id);
        }
        return null;
      case (_, ['conversations', final id, ...final rest]):
        final line = lines[id];
        if (line == null || !line.people.contains(me.userId)) {
          _refuse(ApiProblem.notFound);
        }
        return _inLine(line, me, '$method ${rest.join('/')}', body, query);
    }
    _refuse(ApiProblem.notFound);
  }

  Object? _inLine(
    Line line,
    ServerDevice me,
    String what,
    Json body,
    Map<String, String> query,
  ) {
    switch (what) {
      case 'GET ':
        return _see(line, me);
      case 'POST key-packages':
        final users = (body['user_ids'] as List).cast<String>();
        if (users.any(line.people.contains)) _refuse(ApiProblem.refused);
        return _hand([
          ..._waiting(line),
          for (final id in users) ..._approved(id),
        ], me);
      case 'POST accept':
        line.accepted.add(me.userId);
        _changed(line);
      case 'POST decline':
        line.people.remove(me.userId);
        _changed(line);
        _tellAll(me.userId, line);
      case 'PUT read':
        line.read[me.userId] = body['number'] as int;
        for (final one in _of(me.userId)) {
          _tell(one, {
            'type': 'direct_read',
            'conversation_id': line.id,
            'number': body['number'],
          });
        }
      case 'PUT notifications':
        line.levels[me.userId] = body['level'] as String;
        _changed(line);
      case 'GET entries':
        final after = int.parse(query['after']!);
        final all = line.members.contains(me.sessionId)
            ? line.entries.where((one) => one['number'] as int > after)
            : const <Json>[];
        return {
          'entries': [...all.take(200)],
          'has_more': all.length > 200,
        };
      case 'GET welcome':
        return line.welcomes[me.sessionId] ?? _refuse(ApiProblem.notFound);
      case 'POST have':
        return null;
      case 'POST group':
        if (!line.needsGroup) _refuse(ApiProblem.stale);
        line.needsGroup = false;
        _begin(line, me, body);
        _changed(line);
      case 'POST files':
        return {'id': randomId()};
      case 'POST signal':
        final to = devices[body['to']];
        if (_isDirect(line) && to != null && to != me && !losesSignals) {
          _tell(to, {
            'type': 'direct_signal',
            'conversation_id': line.id,
            'from': me.sessionId,
            'connection': body['connection'],
            'data': body['data'],
          });
        }
      case 'POST messages':
        if (line.people.any(unreachable.contains)) {
          _refuse(ApiProblem.notReachable);
        }
        if (!line.accepted.containsAll(line.people) &&
            line.kind == 'pair' &&
            body['quiet'] != true &&
            line.entries.where((one) => one['quiet'] == false).length >= 3) {
          _refuse(ApiProblem.notAccepted);
        }
        if (body['message'] == null && !_isDirect(line)) {
          _refuse(ApiProblem.stale);
        }
        return _place(line, me, body, 'message', body['message'] as String?);
      case 'POST commits':
        final taken = (body['taken_out'] as List).cast<String>();
        return _commit(line, me, body, taken);
      case 'POST leave':
        final placed = _place(
          line,
          me,
          body,
          'proposal',
          body['proposal'] as String,
        );
        line.leaving.add(me.userId);
        line.people.remove(me.userId);
        _changed(line);
        _tellAll(me.userId, line);
        return placed;
      default:
        _refuse(ApiProblem.notFound);
    }
    return null;
  }

  Line? ownOf(String userId) => lines.values
      .where((line) => line.kind == 'own' && line.people.contains(userId))
      .firstOrNull;

  /// As after a backup was restored, in which [people] were in [line].
  void restore(Line line, List<String> people) {
    line
      ..before = line.last + 1000000
      ..needsGroup = true
      ..groupId = ''
      ..epoch = 0
      ..people.replaceRange(0, line.people.length, people)
      ..accepted.addAll(people)
      ..entries.clear()
      ..members.clear()
      ..welcomes.clear();
    _changed(line);
  }

  /// Ends the sign-in of a device.
  void end(String sessionId) {
    final device = devices.remove(sessionId);
    if (device == null) return;
    for (final one in _of(device.userId)) {
      _tell(one, {'type': 'direct_device', ..._name(device)});
    }
  }

  List<ServerDevice> _of(String userId) => [
    ...devices.values.where((one) => one.userId == userId),
  ];

  List<ServerDevice> _approved(
    String userId, {
    List<ServerDevice> Function()? orElse,
  }) {
    final all = [
      for (final one in _of(userId))
        if (one.state == 'approved' && one.hasPackages) one,
    ];
    return all.isEmpty && orElse != null ? orElse() : all;
  }

  List<ServerDevice> _waiting(Line line) => [
    for (final id in line.people)
      for (final one in _of(id))
        if (!line.members.contains(one.sessionId) &&
            one.hasPackages &&
            (one.state == 'approved' ||
                line.kind == 'own' && one.state == 'waiting'))
          one,
  ];

  Json _hand(List<ServerDevice> all, ServerDevice to) => {
    'devices': [
      for (final one in all)
        if (one != to)
          {
            'user_id': one.userId,
            'session_id': one.sessionId,
            'key_package': _package(one),
          },
    ],
  };

  String _package(ServerDevice device) {
    final package = device.packages.isEmpty
        ? device.lastResort!
        : device.packages.removeLast();
    _handedOut[package] = device.sessionId;
    return package;
  }

  Json _see(Line line, ServerDevice me) => {
    'id': line.id,
    'kind': line.kind,
    'people': line.people,
    'run_by': line.runBy,
    'state': line.kind == 'pair' && line.people.length < 2
        ? 'closed'
        : line.kind == 'own' || line.accepted.contains(me.userId)
        ? 'open'
        : 'request',
    'group_id': line.groupId,
    'epoch': line.epoch,
    'last_number': line.last,
    'last_message': 0,
    'read': line.read[me.userId] ?? 0,
    'level': line.levels[me.userId] ?? 'all',
    'waiting': [
      for (final one in _waiting(line))
        {
          'user_id': one.userId,
          'session_id': one.sessionId,
          'reason': reasons[one.sessionId] ?? 'new',
        },
    ],
    'needs_group': line.needsGroup,
    'direct': _isDirect(line),
  };

  void _begin(Line line, ServerDevice me, Json body) {
    final group = body['group'] as Json;
    line
      ..startedWith = body['nonce'] as String
      ..groupId = group['group_id'] as String
      ..members.add(me.sessionId);
    if (group['commit'] == null) return;
    _commit(line, me, {...group, 'epoch': 0, 'nonce': body['nonce']}, const []);
  }

  Json _commit(Line line, ServerDevice me, Json body, List<String> taken) {
    final known = _known(line, me, body);
    if (known != null) return known;
    final commit = base64Decode(body['commit'] as String);
    final text = latin1.decode(commit);
    final epoch = body['epoch'] as int;
    final placed = _place(line, me, body, 'commit', body['commit'] as String);
    line
      ..epoch = epoch + 1
      ..people.removeWhere(taken.contains);
    // The apps take out what is gone.
    line.members.removeWhere((id) {
      final user = devices[id]?.userId;
      return user == null ||
          taken.contains(user) ||
          line.leaving.contains(user) && !line.people.contains(user);
    });
    line.leaving.clear();
    for (final MapEntry(key: package, value: session) in _handedOut.entries) {
      // Without the sign in front of it that it is a key package.
      final bytes = base64Decode(package).sublist(4);
      if (!text.contains(latin1.decode(bytes))) continue;
      line.members.add(session);
      final user = devices[session]!.userId;
      if (!line.people.contains(user)) line.people.add(user);
      line.welcomes[session] = {
        'group_id': line.groupId,
        'epoch': epoch + 1,
        // It stands in front of the tag of the membership, which is as long.
        'confirmation_tag': base64Encode(
          commit.sublist(commit.length - 66, commit.length - 33),
        ),
        'welcome': body['welcome'],
        'number': placed['number'],
      };
    }
    _changed(line);
    for (final user in taken) {
      _tellAll(user, line);
    }
    return placed;
  }

  Json? _known(Line line, ServerDevice me, Json body) {
    for (final one in line.entries) {
      if (one['kind'] != 'ended' &&
          one['nonce'] == body['nonce'] &&
          (one['from'] as Json)['session_id'] == me.sessionId) {
        return {'number': one['number'], 'sent_at': one['sent_at']};
      }
    }
    return null;
  }

  bool _isDirect(Line line) =>
      line.kind == 'pair' &&
      line.people.length == 2 &&
      line.people.every(
        (one) => line.accepted.contains(one) && (direct[one] ?? false),
      );

  /// Takes the contents for a place.
  Future<Object?> fill(ServerDevice me, String path, List<int> bytes) async {
    if (!me.isOnline) throw ApiException.offline;
    log.add('${me.sessionId} PUT $path');
    final [_, _, id, _, number, _] = path.split('/');
    final line = lines[id]!;
    final entry = line.entries.firstWhere(
      (one) => '${one['number']}' == number,
    );
    if (entry['kind'] == 'ended') _refuse(ApiProblem.stale);
    if (entry['sha256'] != base64Encode(sha256.convert(bytes).bytes)) {
      _refuse(ApiProblem.refused);
    }
    if (entry['data'] == null) {
      entry['data'] = base64Encode(bytes);
      _tellEntry(line, entry);
    }
    return null;
  }

  /// Ends the places that are still empty, as after 30 seconds.
  void endPlaces(Line line) {
    for (final entry in line.entries) {
      if (entry['kind'] != 'message' || entry['data'] != null) continue;
      entry['kind'] = 'ended';
      entry.remove('sha256');
      _tellEntry(line, entry);
    }
  }

  void _tellEntry(Line line, Json entry) {
    for (final id in line.members) {
      if (devices[id] case final device?) {
        _tell(device, {
          'type': 'direct_entry',
          'conversation_id': line.id,
          'entry': entry,
        });
      }
    }
  }

  Json _place(
    Line line,
    ServerDevice me,
    Json body,
    String kind,
    String? data,
  ) {
    final known = _known(line, me, body);
    if (known != null) return known;
    if (!line.members.contains(me.sessionId)) _refuse(ApiProblem.forbidden);
    if (body['group_id'] != line.groupId ||
        body['epoch'] != line.epoch ||
        kind == 'message' && line.leaving.isNotEmpty) {
      _refuse(ApiProblem.stale);
    }
    final entry = {
      'number': line.last + 1,
      'kind': kind,
      'group_id': line.groupId,
      'epoch': line.epoch,
      'from': {'user_id': me.userId, 'session_id': me.sessionId},
      'nonce': body['nonce'],
      'sent_at': DateTime.now().toUtc().toIso8601String(),
      'data': data,
      if (data == null) ...{'sha256': body['sha256'], 'size': body['size']},
      if (kind == 'message') 'quiet': body['quiet'] == true,
      'file_ids': body['file_ids'] ?? const <String>[],
    };
    for (final id in (entry['file_ids']! as List).cast<String>()) {
      if (data != null && !_uploaded.contains(id)) _refuse(ApiProblem.refused);
      fileWaits[id] = {...line.members}..remove(me.sessionId);
    }
    // Nobody can hold up a change with a place.
    if (kind == 'commit') endPlaces(line);
    line.entries.add(entry);
    _tellEntry(line, entry);
    return {'number': entry['number'], 'sent_at': entry['sent_at']};
  }

  void _setState(ServerDevice device, String state) {
    device.state = state;
    for (final one in _of(device.userId)) {
      _tell(one, {'type': 'direct_device', ..._name(device)});
    }
  }

  static Json _name(ServerDevice device) => {
    'session_id': device.sessionId,
    'name': device.name,
    'state': device.state,
  };

  void _changed(Line line) {
    for (final id in [...line.people]) {
      _tellAll(id, line);
    }
  }

  void _tellAll(String userId, Line line) {
    for (final one in _of(userId)) {
      _tell(one, {'type': 'direct_changed', 'conversation_id': line.id});
    }
  }

  void _tell(ServerDevice device, Json news) {
    if (!device.isOnline) return;
    final sent = jsonDecode(jsonEncode(news)) as Json;
    scheduleMicrotask(() => device.news.add(sent));
  }
}
