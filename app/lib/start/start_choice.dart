import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../state/settings.dart';

/// A channel that Null9 goes to when the person starts it.
@immutable
class StartPlace {
  const StartPlace({
    required this.joins,
    required this.serverId,
    required this.channelId,
    required this.channelName,
  });

  /// Null for anything that this app did not write.
  static StartPlace? fromJson(Object? json) => switch (json) {
    {
      'joins': final bool joins,
      'server': final String serverId,
      'channel': final String channelId,
      'name': final String channelName,
    } =>
      StartPlace(
        joins: joins,
        serverId: serverId,
        channelId: channelId,
        channelName: channelName,
      ),
    _ => null,
  };

  /// Whether to join its call, and not only to show it.
  final bool joins;
  final String serverId;
  final String channelId;

  /// To say which one it was once it is gone.
  final String channelName;

  StartPlace named(String name) => StartPlace(
    joins: joins,
    serverId: serverId,
    channelId: channelId,
    channelName: name,
  );

  Map<String, Object> toJson() => {
    'joins': joins,
    'server': serverId,
    'channel': channelId,
    'name': channelName,
  };

  @override
  bool operator ==(Object other) =>
      other is StartPlace &&
      other.joins == joins &&
      other.serverId == serverId &&
      other.channelId == channelId &&
      other.channelName == channelName;

  @override
  int get hashCode => Object.hash(joins, serverId, channelId, channelName);
}

/// Where Null9 starts for each account. It never leaves this device.
extension StartPlaces on Settings {
  static const _place = 'start.place.';
  static const _updatedTo = 'start.updated_to';

  /// Null opens what Null9 opens by itself.
  StartPlace? startPlaceOf(String accountId) {
    try {
      return StartPlace.fromJson(
        jsonDecode(choice<String>('$_place$accountId') ?? 'null'),
      );
    } on FormatException {
      return null;
    }
  }

  void setStartPlace(String accountId, StartPlace? place) => setChoice(
    '$_place$accountId',
    place == null ? null : jsonEncode(place.toJson()),
  );

  /// To call before Null9 closes to start again as [version].
  void restartsAs(String version) => setChoice(_updatedTo, version);

  /// Whether the person started Null9 on this computer, which now is [version]. Otherwise it
  /// was an update, a link or a notification. Those two come with [arguments]. To ask once.
  bool isStartedByPerson(List<String> arguments, {required String version}) {
    final updatedTo = choice<String>(_updatedTo);
    if (updatedTo != null) setChoice(_updatedTo, null);
    return arguments.isEmpty && updatedTo != version;
  }
}
