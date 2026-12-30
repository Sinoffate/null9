import 'package:material_ui/material_ui.dart';

import '../screens/menu_parts.dart';
import 'mutes.dart';
import 'notification_settings.dart';

String _label(NotifyLevel level) => switch (level) {
  NotifyLevel.all => 'All messages',
  NotifyLevel.mentions => 'Mentions only',
  NotifyLevel.nothing => 'Nothing',
};

/// How much of a whole server to be notified about.
class ServerLevelPicker extends StatelessWidget {
  const ServerLevelPicker({
    super.key,
    required this.store,
    required this.serverId,
  });

  final NotificationSettingsStore store;
  final String serverId;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: store.settings,
    builder: (context, settings, _) => _Menu(
      current: _label(settings.serverLevel(serverId)),
      button: (label, onPressed) =>
          OutlinedButton(onPressed: onPressed, child: Text(label)),
      choices: {
        for (final level in NotifyLevel.values)
          _label(level): () => store.setServer(serverId, level),
      },
    ),
  );
}

/// How much of one channel to be notified about. A small button for its header, which
/// is not there until the settings are known.
class ChannelLevelPicker extends StatelessWidget {
  const ChannelLevelPicker({
    super.key,
    required this.store,
    required this.serverId,
    required this.channelId,
    required this.channelName,
  });

  final NotificationSettingsStore store;
  final String serverId;
  final String channelId;
  final String channelName;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([store.settings, store.isLoaded]),
    builder: (context, _) {
      if (!store.isLoaded.value) return const SizedBox.shrink();
      final settings = store.settings.value;
      final own = settings.channels[channelId];
      final server = _label(settings.serverLevel(serverId));
      final follow = 'Same as the server ($server)';
      final mute = Mute.of(store, serverId: serverId, channelId: channelId);
      return _Menu(
        current: own == null ? follow : _label(own),
        button: (label, onPressed) => IconButton(
          tooltip: switch (mute) {
            Mute.server => 'Notifications: all text channels are muted',
            Mute.channel => 'Notifications: muted',
            _ => 'Notifications: $label',
          },
          onPressed: onPressed,
          icon: Icon(
            settings.levelFor(serverId: serverId, channelId: channelId) ==
                    NotifyLevel.nothing
                ? Icons.notifications_off_outlined
                : Icons.notifications_outlined,
          ),
        ),
        choices: {
          follow: () => store.setChannel(channelId, null),
          for (final level in NotifyLevel.values)
            _label(level): () => store.setChannel(channelId, level),
        },
        more: [
          if (mute != Mute.server)
            ...muteChannelActions(
              context,
              store,
              serverId: serverId,
              channel: (id: channelId, name: channelName),
            ),
          ...muteAllActions(context, store, serverId: serverId),
        ],
      );
    },
  );
}

class _Menu extends StatelessWidget {
  const _Menu({
    required this.current,
    required this.button,
    required this.choices,
    this.more = const [],
  });

  final String current;
  final Widget Function(String current, VoidCallback onPressed) button;
  final Map<String, Future<void> Function()> choices;

  /// Below the choices.
  final List<MenuAction> more;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: menuGroups([
      [
        for (final MapEntry(key: label, value: save) in choices.entries)
          MenuItemButton(
            leadingIcon: Icon(label == current ? Icons.check : null),
            onPressed: () => saveSetting(context, save),
            child: Text(label),
          ),
      ],
      [for (final action in more) MenuRow.of(action)],
    ]),
    builder: (context, menu, _) =>
        button(current, () => menu.isOpen ? menu.close() : menu.open()),
  );
}

/// Runs [save], and says so when it fails.
Future<void> saveSetting(
  BuildContext context,
  Future<void> Function() save,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await save();
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Could not save that. Try again.')),
    );
  }
}
