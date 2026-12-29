import 'dart:async';

import 'package:flutter/foundation.dart';

import '../random_id.dart';

/// That someone records the call on their own device.
@immutable
class RecordingSign {
  const RecordingSign({required this.id, required this.personId});

  /// A new one each time that someone starts.
  final String id;

  /// `<user id>:<session id>`, as in the call.
  final String personId;

  String get userId => personId.split(':').first;

  @override
  bool operator ==(Object other) =>
      other is RecordingSign && other.id == id && other.personId == personId;

  @override
  int get hashCode => Object.hash(id, personId);
}

/// Why a recording did not start, or did not go on.
enum RecordingEnd {
  /// The owner of the server asks people not to record.
  notAllowed,

  /// The Null9 server can't pass on the sign now.
  noServer,

  /// The server took the sign away.
  endedByServer,
}

/// Keeps the sign that a call is recorded, through the Null9 server. Nothing here records.
///
/// Our own recording may go on only while [mine] is set, and may hold only those in [seen].
class RecordingAgreement {
  RecordingAgreement({
    required this._channelId,
    required this._send,
    required this._onChanged,
    required this._onEnded,
    required this._isConnected,
  });

  final String _channelId;
  final void Function(Map<String, Object?> message) _send;
  final void Function() _onChanged;

  /// Runs when our recording must stop, before anything else happens.
  final void Function(RecordingEnd why) _onEnded;
  final bool Function() _isConnected;

  /// The server ends a recording that it has not heard about for 15 seconds.
  static const _askEvery = Duration(seconds: 3);
  static const _patience = Duration(seconds: 8);

  /// Everyone who records now, as the server said last.
  List<RecordingSign> get signs => _signs;
  List<RecordingSign> _signs = const [];

  /// Those that this app shows to the person.
  final _shown = <String>{};

  /// Our own recording, once the server has passed on the sign.
  String? get mine => _isPassedOn ? _asked : null;
  String? _asked;
  bool _isPassedOn = false;
  Completer<RecordingEnd?>? _answer;
  Timer? _keepAsking;
  Timer? _giveUp;

  /// Whose apps show our sign. Everyone else must be left out.
  Set<String> get seen => _seen;
  Set<String> _seen = const {};

  void receive(Map<String, Object?> message) {
    if (message['channel_id'] != _channelId) return;
    switch (message) {
      case {'type': 'call_recordings', 'recordings': final List<Object?> all}:
        _signs = [
          for (final one in all)
            if (one case {
              'recording_id': final String id,
              'user_id': final String user,
              'session_id': final String session,
            })
              RecordingSign(id: id, personId: '$user:$session'),
        ];
        _shown.retainAll(_signs.map((sign) => sign.id));
        // We joined anew, or have a new connection.
        _shown.forEach(_confirm);
        if (_isPassedOn && !_signs.any((sign) => sign.id == _asked)) {
          _end(RecordingEnd.endedByServer);
        }
        _onChanged();
      case {
            'type': 'call_record_seen',
            'recording_id': final String id,
            'seen': final List<Object?> seen,
          }
          when id == _asked:
        _seen = {...seen.whereType<String>()};
        _isPassedOn = true;
        _waitForNext();
        _finish(null);
        _onChanged();
      case {'type': 'call_refused', 'about': 'call_record', 'code': final code}
          when _asked != null:
        // It hears about us too often, but nothing is wrong.
        if (code == 'slow_down' && _isPassedOn) return;
        _end(
          code == 'forbidden' ? RecordingEnd.notAllowed : RecordingEnd.noServer,
        );
    }
  }

  /// Puts up the sign. Answers null once the server has passed it on, or why not.
  Future<RecordingEnd?> start() {
    if (_answer case final answer?) return answer.future;
    if (_asked != null) return Future.value();
    if (!_isConnected()) return Future.value(RecordingEnd.noServer);
    final answer = _answer = Completer();
    final id = _asked = randomId();
    _seen = const {};
    _say('call_record', id);
    _keepAsking = Timer.periodic(_askEvery, (_) => _say('call_record', id));
    _waitForNext();
    return answer.future;
  }

  /// Takes the sign away. Close the file first.
  void stop() {
    if (_asked case final id?) _say('call_record_stop', id);
    _forget();
    _finish(RecordingEnd.endedByServer);
  }

  /// The app shows the sign of [id] now, and the start of the recording was heard.
  void confirm(String id) {
    if (!_signs.any((sign) => sign.id == id) || !_shown.add(id)) return;
    _confirm(id);
  }

  void disconnected() {
    if (_asked != null) _end(RecordingEnd.noServer);
  }

  void close() {
    _forget();
    _finish(RecordingEnd.noServer);
  }

  void _confirm(String id) => _say('call_record_seen', id);

  void _say(String type, String id) =>
      _send({'type': type, 'channel_id': _channelId, 'recording_id': id});

  void _waitForNext() {
    _giveUp?.cancel();
    _giveUp = Timer(_patience, () => _end(RecordingEnd.noServer));
  }

  void _end(RecordingEnd why) {
    final wasOn = _isPassedOn;
    final id = _asked;
    _forget();
    if (wasOn) _onEnded(why);
    // The server may think that it goes on.
    if (id != null) _say('call_record_stop', id);
    _finish(why);
    _onChanged();
  }

  void _forget() {
    _keepAsking?.cancel();
    _giveUp?.cancel();
    _asked = null;
    _isPassedOn = false;
    _seen = const {};
  }

  void _finish(RecordingEnd? why) {
    final answer = _answer;
    _answer = null;
    answer?.complete(why);
  }
}
