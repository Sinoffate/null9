import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../live_alerts/follow_list.dart';
import '../state/settings.dart';
import '../voice_widgets/voice_widgets.dart';
import 'level_picker.dart';
import 'notification_settings.dart';
import 'phone_notifications.dart';

/// The page about notifications, for the settings screen.
class NotificationsPage extends StatelessWidget {
  const NotificationsPage({
    super.key,
    required this.store,
    required this.working,
    required this.servers,
    this.phone,
    this.homeScreen,
    this.findFollowed,
    this.showsEvents = false,
    this.readAloud,
  });

  final NotificationSettingsStore store;

  /// Whether the system shows our notifications. See `Notifier.working`. Null where
  /// the app has none yet.
  final ValueListenable<bool>? working;

  /// Null on a computer.
  final PhoneNotifications? phone;

  /// Holds the choice for the widgets on the home screen. Null on a computer.
  final Settings? homeScreen;

  /// Says who someone is that the person follows. Null where nobody can be followed.
  final FollowedPerson? Function(String userId)? findFollowed;

  /// Whether the app shows events that people plan.
  final bool showsEvents;

  /// The choices about reading messages out loud. They belong to this device only.
  final Widget? readAloud;

  /// Names by server id, in the order to list them.
  final Map<String, String> servers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      store.settings,
      store.isLoaded,
      working,
      phone,
      homeScreen,
    ]),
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
          else if (phone case final phone?)
            ..._phoneChoices(phone)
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
          if (homeScreen case final device? when device.triesLater)
            SwitchListTile(
              title: const Text('Show numbers on your home screen, not names'),
              subtitle: const Text(
                'For the Null9 widget with your voice channels. Others may see your '
                'home screen',
              ),
              value: VoiceWidgets.showsNumbersIn(device),
              onChanged: (on) => VoiceWidgets.setShowsNumbers(device, on),
            ),
          if (settings.acceptsPokes case final acceptsPokes?)
            SwitchListTile(
              title: const Text('Let people poke you'),
              subtitle: const Text(
                'A poke opens a window in Null9 and flashes it on the taskbar. '
                'With do not disturb on, it only opens the window',
              ),
              value: acceptsPokes,
              onChanged: (on) =>
                  saveSetting(context, () => store.setAcceptsPokes(on)),
            ),
          if (settings.eventReminders case final reminders? when showsEvents)
            SwitchListTile(
              title: const Text('Remind me of events'),
              subtitle: const Text(
                '15 minutes before an event that you said you come to. You can also '
                'turn it off for one event',
              ),
              value: reminders,
              onChanged: (on) =>
                  saveSetting(context, () => store.setEventReminders(on)),
            ),
          for (final MapEntry(key: id, value: name) in servers.entries) ...[
            ListTile(
              title: Text(name),
              trailing: ServerLevelPicker(store: store, serverId: id),
            ),
            if (settings.mutes != null)
              SwitchListTile(
                title: Text('Mute all text channels in $name'),
                subtitle: const Text(
                  'Not even mentions notify you. Your choices for each channel come '
                  'back when you turn this off',
                ),
                value: settings.isServerMuted(id),
                onChanged: (on) =>
                    saveSetting(context, () => store.muteServer(id, on)),
              ),
          ],
          if (findFollowed case final find? when settings.streamFollows != null)
            FollowList(store: store, find: find),
          ?readAloud,
        ],
      );
    },
  );

  List<Widget> _phoneChoices(PhoneNotifications phone) => [
    SwitchListTile(
      title: const Text('Notifications on this phone'),
      subtitle: const Text(
        'Null9 stays connected while it is closed. Android shows that it is running, '
        'because no other company passes your notifications on.',
      ),
      value: phone.isOn,
      onChanged: (on) => unawaited(phone.setOn(on)),
    ),
    if (phone.isOn) ...[
      if (phone.state?.mayNotify == false)
        ListTile(
          leading: const Icon(Icons.warning_amber),
          title: const Text('Android does not let Null9 show notifications'),
          subtitle: const Text('Allow them in the phone\'s settings.'),
          trailing: TextButton(
            onPressed: phone.openNotificationSettings,
            child: const Text('Open'),
          ),
        )
      else if (phone.hasStopped)
        const ListTile(
          leading: Icon(Icons.warning_amber),
          title: Text('Android stopped Null9 in the background'),
          subtitle: Text(
            'Notifications only come while the app is open. Turn them off and on '
            'to try again.',
          ),
        ),
      if (phone.state?.mayUseBattery == false)
        ListTile(
          leading: const Icon(Icons.battery_alert_outlined),
          title: const Text('Battery saving can hold notifications back'),
          subtitle: const Text(
            'Find Null9 in the list of all apps, and choose not to optimize it.',
          ),
          trailing: TextButton(
            onPressed: phone.openBatterySettings,
            child: const Text('Open'),
          ),
        ),
      SwitchListTile(
        title: const Text('Show names and text on the lock screen'),
        subtitle: const Text(
          'Otherwise a locked phone only shows that there is a new message',
        ),
        value: phone.showsWhenLocked,
        onChanged: phone.setShowsWhenLocked,
      ),
    ],
  ];
}
