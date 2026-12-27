import 'dart:convert';
import 'dart:typed_data';

import 'game_activity.dart';

/// Talks with one game, in the way that games already talk with Discord's desktop app: each
/// message is a number for its kind, the length of what follows, and that as JSON.
///
/// Nothing a game says is trusted. Only text and the size of a party come out of here. Pictures,
/// links and the secrets for joining a match are thrown away.
class GameLink {
  GameLink({required this.send, required this.close, required this.onDetails});

  final void Function(Uint8List bytes) send;

  /// Ends the connection.
  final void Function() close;

  /// What the game says now, or null when it takes that back.
  final void Function(GameDetails? details) onDetails;

  static const _hello = 0, _message = 1, _bye = 2, _ping = 3, _pong = 4;
  static const _headBytes = 8;

  /// The most in one message. Real ones have a few thousand bytes.
  static const _mostBytes = 64 * 1024;

  var _waiting = Uint8List(0);
  bool _hasGreeted = false;
  bool _isClosed = false;

  void receive(List<int> bytes) {
    if (_isClosed || bytes.isEmpty) return;
    _waiting =
        (BytesBuilder(copy: false)
              ..add(_waiting)
              ..add(bytes))
            .toBytes();
    var at = 0;
    while (!_isClosed && _waiting.length - at >= _headBytes) {
      final head = ByteData.sublistView(_waiting, at, at + _headBytes);
      final length = head.getUint32(4, Endian.little);
      if (length > _mostBytes) return _end();
      final end = at + _headBytes + length;
      if (_waiting.length < end) break;
      _take(
        head.getUint32(0, Endian.little),
        Uint8List.sublistView(_waiting, at + _headBytes, end),
      );
      at = end;
    }
    _waiting = _waiting.sublist(at);
  }

  void _take(int kind, Uint8List body) {
    if (kind == _ping) return _sendBytes(_pong, body);
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(body));
    } on FormatException {
      return _end();
    }
    switch ((kind, json)) {
      case (_hello, {'v': 1 || '1'}) when !_hasGreeted:
        _hasGreeted = true;
        _say({'cmd': 'DISPATCH', 'evt': 'READY', 'data': _ready});
      case (_message, final Map<String, Object?> message) when _hasGreeted:
        _answer(message);
      case (_bye, _):
      case _:
        _end();
    }
  }

  /// Games wait for this. The person is always the same made-up one, so that no game learns
  /// who they are here.
  static const _ready = {
    'v': 1,
    'config': {
      'cdn_host': 'localhost',
      'api_endpoint': '//localhost/api',
      'environment': 'production',
    },
    'user': {
      'id': '1',
      'username': 'Null9',
      'discriminator': '0',
      'global_name': 'Null9',
      'avatar': null,
      'bot': false,
      'flags': 0,
      'premium_type': 0,
    },
  };

  void _answer(Map<String, Object?> message) {
    final command = message['cmd'];
    final nonce = message['nonce'];
    void reply(Object? data, {String? event}) =>
        _say({'cmd': command, 'nonce': nonce, 'evt': event, 'data': data});
    switch (command) {
      case 'SET_ACTIVITY':
        final arguments = message['args'];
        final activity = arguments is Map ? arguments['activity'] : null;
        onDetails(activity is Map ? readDetails(activity) : null);
        reply(activity);
      case 'SUBSCRIBE' || 'UNSUBSCRIBE':
        // Nothing ever happens, but some games give up without this answer.
        reply({'evt': message['evt']});
      case _:
        reply(event: 'ERROR', {'code': 4002, 'message': 'Not supported'});
    }
  }

  void _say(Object json) => _sendBytes(_message, utf8.encode(jsonEncode(json)));

  void _sendBytes(int kind, Uint8List body) {
    final head = ByteData(_headBytes)
      ..setUint32(0, kind, Endian.little)
      ..setUint32(4, body.length, Endian.little);
    send(
      (BytesBuilder(copy: false)
            ..add(head.buffer.asUint8List())
            ..add(body))
          .toBytes(),
    );
  }

  void _end() {
    if (_isClosed) return;
    _isClosed = true;
    close();
  }
}

/// The part of [activity] that others may see.
GameDetails? readDetails(Map<Object?, Object?> activity) {
  final party = activity['party'];
  final found = GameDetails(
    details: tidyLine(activity['details']),
    state: tidyLine(activity['state']),
    party: switch (party is Map ? party['size'] : null) {
      [final int size, final int max]
          when size >= 1 && size <= max && max <= _largestParty =>
        (size: size, max: max),
      _ => null,
    },
  );
  return found.isEmpty ? null : found;
}

/// The server takes no larger one.
const _largestParty = 100000;
