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
    this.eventReminders,
    this.servers = const {},
    this.channels = const {},
    this.mutes,
    this.streamFollows,
  });

  /// Reads the server's answer. It does not know [hideText].
  NotificationSettings.fromJson(Json json)
    : doNotDisturb = json['do_not_disturb'] as bool,
      hideText = false,
      acceptsPokes = json['accepts_pokes'] as bool?,
      eventReminders = json['event_reminders'] as bool?,
      servers = _levels(json['servers'] as Json),
      channels = _levels(json['channels'] as Json),
      mutes = switch ((json['muted_servers'], json['muted_channels'])) {
        (final List<Object?> servers, final List<Object?> channels) => (
          servers: servers.cast<String>().toSet(),
          channels: channels.cast<String>().toSet(),
        ),
        _ => null,
      },
      streamFollows = (json['stream_follows'] as List<Object?>?)
          ?.cast<String>()
          .toSet();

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

  /// Whether this person is reminded of events that they come to. Null on a server that
  /// knows no events.
  final bool? eventReminders;

  /// Levels by server id. A server that is not listed is on [NotifyLevel.mentions].
  final Map<String, NotifyLevel> servers;

  /// Levels by channel id. A channel that is not listed follows its server.
  final Map<String, NotifyLevel> channels;

  /// Ids of what notifies about nothing, whatever its level. Null on a server that knows no
  /// mutes.
  final ({Set<String> servers, Set<String> channels})? mutes;

  /// Ids of the people whose streams the person wants to hear about. Null on a server that
  /// can't tell of them.
  final Set<String>? streamFollows;

  /// Whether every channel of a server is muted at once.
  bool isServerMuted(String serverId) =>
      mutes?.servers.contains(serverId) ?? false;

  /// Whether a channel is muted by itself.
  bool isChannelMuted(String channelId) =>
      mutes?.channels.contains(channelId) ?? false;

  NotifyLevel serverLevel(String serverId) =>
      servers[serverId] ?? NotifyLevel.mentions;

  NotifyLevel levelFor({required String serverId, required String channelId}) =>
      isServerMuted(serverId) || isChannelMuted(channelId)
      ? NotifyLevel.nothing
      : channels[channelId] ?? serverLevel(serverId);

  NotificationSettings copyWith({
    bool? doNotDisturb,
    bool? hideText,
    bool? acceptsPokes,
    bool? eventReminders,
    Map<String, NotifyLevel>? servers,
    Map<String, NotifyLevel>? channels,
    ({Set<String> servers, Set<String> channels})? mutes,
    Set<String>? streamFollows,
  }) => NotificationSettings(
    doNotDisturb: doNotDisturb ?? this.doNotDisturb,
    hideText: hideText ?? this.hideText,
    acceptsPokes: acceptsPokes ?? this.acceptsPokes,
    eventReminders: eventReminders ?? this.eventReminders,
    servers: servers ?? this.servers,
    channels: channels ?? this.channels,
    mutes: mutes ?? this.mutes,
    streamFollows: streamFollows ?? this.streamFollows,
  );

  NotificationSettings withServerMuted(String serverId, bool on) => copyWith(
    mutes: (
      servers: _toggled(mutes?.servers, serverId, on),
      channels: mutes?.channels ?? const {},
    ),
  );

  NotificationSettings withChannelMuted(String channelId, bool on) => copyWith(
    mutes: (
      servers: mutes?.servers ?? const {},
      channels: _toggled(mutes?.channels, channelId, on),
    ),
  );

  NotificationSettings withStreamFollow(String userId, bool on) =>
      copyWith(streamFollows: _toggled(streamFollows, userId, on));

  static Set<String> _toggled(Set<String>? old, String id, bool on) => {
    for (final other in old ?? const <String>{})
      if (other != id) other,
    if (on) id,
  };

  NotificationSettings withServer(String serverId, NotifyLevel level) =>
      copyWith(servers: {...servers, serverId: level});

  /// A [level] of null makes the channel follow its server again.
  NotificationSettings withChannel(String channelId, NotifyLevel? level) =>
      copyWith(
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

  Future<void> setEventReminders(bool on);

  Future<void> setServer(String serverId, NotifyLevel level);

  /// A [level] of null makes the channel follow its server.
  Future<void> setChannel(String channelId, NotifyLevel? level);

  /// Mutes every channel of a server at once, also those with a level of their own.
  Future<void> muteServer(String serverId, bool on);

  Future<void> muteChannel(String channelId, bool on);

  /// Whether to be told when [userId] starts to stream.
  Future<void> followStreams(String userId, bool on);
}
