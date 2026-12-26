import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'level_picker.dart';
import 'notification_settings.dart';

/// The page about notifications, for the settings screen.
class NotificationsPage extends StatelessWidget {
  const NotificationsPage({
    super.key,
    required this.store,
    required this.working,
    required this.servers,
  });

  final NotificationSettingsStore store;

  /// Whether the system shows our notifications. See `Notifier.working`. Null where
  /// the app has none yet.
  final ValueListenable<bool>? working;

  /// Names by server id, in the order to list them.
  final Map<String, String> servers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([store.settings, store.isLoaded, working]),
    builder: (context, _) {
      if (!store.isLoaded.value) {
        return const Center(child: Text('Loading…'));
      }
      final working = this.working;
      final settings = store.settings.value;
      return ListView(
        // Lines the text up with the title of the page.
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          if (working == null)
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('This device does not show notifications yet'),
              subtitle: Text('These choices count on your computers.'),
            )
          else if (!working.value)
            const ListTile(
              leading: Icon(Icons.warning_amber),
              title: Text('This computer did not show the last notification'),
              subtitle: Text(
                'Check that notifications are on in your system settings.',
              ),
            ),
          SwitchListTile(
            title: const Text('Do not disturb'),
            subtitle: const Text('No notifications on any of your devices'),
            value: settings.doNotDisturb,
            onChanged: (on) =>
                saveSetting(context, () => store.setDoNotDisturb(on)),
          ),
          if (working != null)
            SwitchListTile(
              title: const Text('Hide message text'),
              subtitle: const Text(
                'Notifications on this device say who wrote and where, but not what',
              ),
              value: settings.hideText,
              onChanged: (on) =>
                  saveSetting(context, () => store.setHideText(on)),
            ),
          for (final MapEntry(key: id, value: name) in servers.entries)
            ListTile(
              title: Text(name),
              trailing: ServerLevelPicker(store: store, serverId: id),
            ),
        ],
      );
    },
  );
}
