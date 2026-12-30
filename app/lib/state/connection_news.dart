import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../call/call_details.dart';

/// How the connections of the people in the calls of each server do, which the server tells
/// only its owner and administrators, and what this device says about its own.
class ConnectionNews extends ChangeNotifier {
  ConnectionNews(this._send);

  final void Function(Json message) _send;

  /// The server forgets it after 15 seconds.
  static const _every = Duration(seconds: 5);

  /// By server, then channel, then user.
  final _all = <String, Map<String, Map<String, CallDetails>>>{};

  /// The channel that this device spoke about last, and until when it says no more about it.
  String? _channelId;
  Timer? _pause;

  /// Null for someone whose app says nothing, and for everyone if this person is no
  /// administrator.
  CallDetails? of(String serverId, String channelId, String userId) =>
      _all[serverId]?[channelId]?[userId];

  void hear(String serverId, Map<String, Map<String, CallDetails>> channels) {
    if (channels.isEmpty) {
      if (_all.remove(serverId) == null) return;
    } else {
      _all[serverId] = channels;
    }
    notifyListeners();
  }

  /// To call after every new connection to the server. It says again what it knows.
  void reconnected() {
    _pause?.cancel();
    if (_all.isEmpty) return;
    _all.clear();
    notifyListeners();
  }

  /// To call with every new measurement in the call in [channelId]. It sends one now and then,
  /// and only the numbers that the panel about one's own connection names. They are rounded,
  /// because an exact ping hints at how far away someone is.
  void measured(String channelId, CallDetails details) {
    if (channelId == _channelId && (_pause?.isActive ?? false)) return;
    int? percent(double? part) => part == null ? null : (part * 100).round();
    final numbers = {
      if (details.ping case final ping?)
        'ping': max(1, (ping.inMilliseconds / 10).round()) * 10,
      'lost_sent': ?percent(details.sent.lost),
      'lost_received': ?percent(details.received.lost),
    };
    if (numbers.isEmpty) return;
    _channelId = channelId;
    _pause?.cancel();
    _pause = Timer(_every, () {});
    _send({'type': 'connection', 'channel_id': channelId, ...numbers});
  }

  /// What another app sent with [measured].
  static CallDetails read(Json json) {
    double? part(String name) => switch (json[name]) {
      final int percent => percent / 100,
      _ => null,
    };
    return CallDetails(
      ping: switch (json['ping']) {
        final int ping => Duration(milliseconds: ping),
        _ => null,
      },
      sent: VoiceWay(lost: part('lost_sent')),
      received: VoiceWay(lost: part('lost_received')),
    );
  }

  @override
  void dispose() {
    _pause?.cancel();
    super.dispose();
  }
}
