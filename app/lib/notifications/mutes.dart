import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../screens/menu_parts.dart';
import 'level_picker.dart';
import 'notification_settings.dart';

/// Whether a channel is muted, by itself or with all of its server. Null while nothing can
/// be muted, because the choices are not known yet or the server is older.
enum Mute {
  none,
  channel,
  server;

  static Mute? of(
    NotificationSettingsStore store, {
    required String serverId,
    String? channelId,
  }) {
    final settings = store.settings.value;
    if (!store.isLoaded.value || settings.mutes == null) return null;
    return settings.isServerMuted(serverId)
        ? server
        : channelId != null && settings.isChannelMuted(channelId)
        ? channel
        : none;
  }
}

/// Mutes or unmutes [channel]. While all are muted, that is what it offers to undo.
List<MenuAction> muteChannelActions(
  BuildContext context,
  NotificationSettingsStore store, {
  required String serverId,
  required ({String id, String name}) channel,
}) => switch (Mute.of(store, serverId: serverId, channelId: channel.id)) {
  null => const [],
  Mute.server => muteAllActions(context, store, serverId: serverId),
  final mute => [
    _action(
      context,
      isMuted: mute == Mute.channel,
      what: 'notifications',
      spoken: 'notifications of ${channel.name}',
      save: (on) => store.muteChannel(channel.id, on),
    ),
  ],
};

/// Mutes or unmutes every text channel of a server at once.
List<MenuAction> muteAllActions(
  BuildContext context,
  NotificationSettingsStore store, {
  required String serverId,
}) => switch (Mute.of(store, serverId: serverId)) {
  null => const [],
  final mute => [
    _action(
      context,
      isMuted: mute == Mute.server,
      what: 'all text channels',
      save: (on) => store.muteServer(serverId, on),
    ),
  ],
};

MenuAction _action(
  BuildContext context, {
  required bool isMuted,
  required String what,
  String? spoken,
  required Future<void> Function(bool on) save,
}) {
  final verb = isMuted ? 'Unmute' : 'Mute';
  return MenuAction(
    isMuted ? Icons.notifications_outlined : Icons.notifications_off_outlined,
    '$verb $what',
    () => unawaited(saveSetting(context, () => save(!isMuted))),
    spoken: '$verb ${spoken ?? what}',
  );
}
