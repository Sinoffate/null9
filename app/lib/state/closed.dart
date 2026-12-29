import '../api/models.dart';

/// What someone closed for themselves in a call. Whoever hears nothing is muted too.
enum Closed { nothing, microphone, everything }

/// Tells the server what this person closed in their call, for others to see.
class ClosedNews {
  ClosedNews(this._send);

  final void Function(Json message) _send;

  /// The channel of the call, or null outside one.
  String? _channelId;
  Closed _closed = Closed.nothing;

  /// To call with every change. [channelId] is null outside a call.
  void show(String? channelId, Closed closed) {
    final before = _channelId;
    if (channelId == before && closed == _closed) return;
    // The server keeps only the last word, so the next call needs no end of this one.
    if (channelId == null && before != null && _closed != Closed.nothing) {
      _say(before, Closed.nothing);
    }
    _channelId = channelId;
    _closed = closed;
    if (channelId != null) _say(channelId, closed);
  }

  /// To call after every new connection. The server knows nothing about this device then.
  void reconnected() {
    if (_channelId case final channelId?) _say(channelId, _closed);
  }

  void _say(String channelId, Closed closed) => _send({
    'type': 'voice_state',
    'channel_id': channelId,
    'muted': closed != Closed.nothing,
    'deafened': closed == Closed.everything,
  });
}
