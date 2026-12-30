import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// How much of a server or channel someone wants to be notified about.
enum NotifyLevel {
  all,

  /// Mentions, and replies in followed threads.
  mentions,
  nothing,
}

/// What one person has chosen. Everything but [hideText] follows them between devices.
class NotificationSettings {
  const NotificationSettings({
    this.doNotDisturb = false,
    this.hideText = false,
    this.acceptsPokes,
    this.servers = const {},
    this.channels = const {},
  });

  /// Reads the server's answer. It does not know [hideText].
  NotificationSettings.fromJson(Json json)
    : doNotDisturb = json['do_not_disturb'] as bool,
      hideText = false,
      acceptsPokes = json['accepts_pokes'] as bool?,
      servers = _levels(json['servers'] as Json),
      channels = _levels(json['channels'] as Json);

  /// Leaves out a level that only a newer app knows.
  static Map<String, NotifyLevel> _levels(Json json) => {
    for (final MapEntry(:key, :value) in json.entries)
      key: ?NotifyLevel.values.asNameMap()[value],
  };

  final bool doNotDisturb;

  /// Leaves the message text out of notifications on this device.
  final bool hideText;

  /// Whether others can poke this person. Null on a server that knows no pokes.
  final bool? acceptsPokes;

  /// Levels by server id. A server that is not listed is on [NotifyLevel.mentions].
  final Map<String, NotifyLevel> servers;

  /// Levels by channel id. A channel that is not listed follows its server.
  final Map<String, NotifyLevel> channels;

  NotifyLevel serverLevel(String serverId) =>
      servers[serverId] ?? NotifyLevel.mentions;

  NotifyLevel levelFor({required String serverId, required String channelId}) =>
      channels[channelId] ?? serverLevel(serverId);

  NotificationSettings copyWith({
    bool? doNotDisturb,
    bool? hideText,
    bool? acceptsPokes,
  }) => NotificationSettings(
    doNotDisturb: doNotDisturb ?? this.doNotDisturb,
    hideText: hideText ?? this.hideText,
    acceptsPokes: acceptsPokes ?? this.acceptsPokes,
    servers: servers,
    channels: channels,
  );

  NotificationSettings withServer(String serverId, NotifyLevel level) =>
      NotificationSettings(
        doNotDisturb: doNotDisturb,
        hideText: hideText,
        acceptsPokes: acceptsPokes,
        servers: {...servers, serverId: level},
        channels: channels,
      );

  /// A [level] of null makes the channel follow its server again.
  NotificationSettings withChannel(String channelId, NotifyLevel? level) =>
      NotificationSettings(
        doNotDisturb: doNotDisturb,
        hideText: hideText,
        acceptsPokes: acceptsPokes,
        servers: servers,
        channels: {
          for (final entry in channels.entries)
            if (entry.key != channelId) entry.key: entry.value,
          channelId: ?level,
        },
      );
}

/// Keeps the settings, and saves each change where it belongs. A save that fails
/// throws, and leaves [settings] as it was.
abstract interface class NotificationSettingsStore {
  ValueListenable<NotificationSettings> get settings;

  /// False until the person's own choices are known.
  ValueListenable<bool> get isLoaded;

  Future<void> setDoNotDisturb(bool on);

  Future<void> setHideText(bool on);

  Future<void> setAcceptsPokes(bool on);

  Future<void> setServer(String serverId, NotifyLevel level);

  /// A [level] of null makes the channel follow its server.
  Future<void> setChannel(String channelId, NotifyLevel? level);
}
