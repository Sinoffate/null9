import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Who is talking in the calls of each server, for people who are not in them, and what
/// this device says about itself.
///
/// Inside a call the app measures it, and does not look here.
class TalkingNews extends ChangeNotifier {
  TalkingNews(this._send);

  final void Function(Json message) _send;

  /// The server forgets it after 10 seconds, in case an app gets stuck.
  static const _repeatEvery = Duration(seconds: 4);

  /// By server, then channel.
  final _talkers = <String, Map<String, Set<String>>>{};

  /// The channel that this person talks in now.
  String? _channelId;
  Timer? _repeat;

  /// The server's word, which it has from the app of [userId].
  bool isTalking(String serverId, String channelId, String userId) =>
      _talkers[serverId]?[channelId]?.contains(userId) ?? false;

  void hear(String serverId, Map<String, Set<String>> channels) {
    if (channels.isEmpty) {
      if (_talkers.remove(serverId) == null) return;
    } else {
      _talkers[serverId] = channels;
    }
    notifyListeners();
  }

  /// To call after every new connection. The server knows nothing about this device then,
  /// and says again who is talking.
  void reconnected() {
    if (_talkers.isNotEmpty) {
      _talkers.clear();
      notifyListeners();
    }
    if (_channelId case final channelId?) _say(channelId, true);
  }

  /// Tells the server that the others in the call in [channelId] can hear this person
  /// talk, or with null that nobody can.
  void talkIn(String? channelId) {
    final before = _channelId;
    if (channelId == before) return;
    _channelId = channelId;
    _repeat?.cancel();
    if (before != null) _say(before, false);
    if (channelId == null) return;
    _say(channelId, true);
    _repeat = Timer.periodic(_repeatEvery, (_) => _say(channelId, true));
  }

  void _say(String channelId, bool isTalking) =>
      _send({'type': 'talking', 'channel_id': channelId, 'talking': isTalking});

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }
}
