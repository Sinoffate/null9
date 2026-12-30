import 'package:material_ui/material_ui.dart';

import '../activity/activity_page.dart';
import '../direct/direct_page.dart';
import '../files/file_settings.dart';
import '../notifications/app_notifications.dart';
import '../notifications/notifications_page.dart';
import '../profiles/profile_page.dart';
import '../soundboard/soundboard_page.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../status/status_page.dart';
import '../streamer_mode/streamer_page.dart';
import '../theme/palette.dart';
import '../updates/updates_view.dart';
import '../whispers/whispers_page.dart';
import 'account_page.dart';
import 'channel_list.dart';
import 'look_page.dart';
import 'streams_page.dart';
import 'verified_page.dart';
import 'voice_pages.dart';
import 'window_page.dart';

/// One page of the settings.
class SettingsPage {
  const SettingsPage(this.title, this.icon, this.build);

  final String title;
  final IconData icon;
  final Widget Function(
    Settings settings,
    Session session,
    AppNotifications notifications,
  )
  build;
}

/// Only where the app can watch keys.
final hotkeysPage = SettingsPage(
  'Hotkeys',
  Icons.keyboard_outlined,
  (settings, _, _) => HotkeysPage(settings: settings),
);

/// Only where the app can decode streams on the graphics card.
final streamsPage = SettingsPage(
  'Streams',
  Icons.live_tv_outlined,
  (settings, _, _) => StreamsPage(settings: settings),
);

final streamerPage = SettingsPage(
  'Streamer mode',
  Icons.visibility_off_outlined,
  (settings, _, _) => StreamerPage(settings: settings),
);

/// Only where the app can see which games run.
final activityPage = SettingsPage(
  'Activity',
  Icons.sports_esports_outlined,
  (_, session, _) => ActivityPage(games: session.games!),
);

/// Only where the window can hide in the tray.
final windowPage = SettingsPage(
  'Window',
  Icons.web_asset,
  (settings, _, _) => WindowPage(settings: settings),
);

final verifiedPage = SettingsPage(
  'Verified people',
  Icons.verified_user_outlined,
  (_, session, _) => VerifiedPage(session: session),
);

final updatesPage = SettingsPage(
  'Updates',
  Icons.system_update_outlined,
  (settings, _, _) => UpdatesView(settings: settings),
);

final soundPage = SettingsPage(
  'Voice and sound',
  Icons.mic_none,
  (settings, _, _) => SoundPage(settings: settings),
);

/// Only for who sees what comes in the next release, on a server that knows a status.
final statusPage = SettingsPage(
  'Status',
  Icons.sentiment_satisfied_outlined,
  (settings, _, _) => StatusPage(settings: settings),
);

/// Only for who sees what comes after the next release.
final profilePage = SettingsPage(
  'Profile',
  Icons.badge_outlined,
  (_, session, _) => ProfilePage(session: session),
);

/// Only where the app can play sounds into a call.
final soundboardPage = SettingsPage(
  'Soundboard',
  Icons.play_circle_outline,
  (_, _, _) => const SoundboardPage(),
);

/// Only where a key can be held.
final whispersPage = SettingsPage(
  'Whispers',
  Icons.sms_outlined,
  (_, session, _) => WhispersPage(session: session),
);

/// Only with private conversations, which are coming in 0.5.0.
final directPage = SettingsPage(
  'Direct messages',
  Icons.mail_outline,
  (_, session, _) => DirectPage(session: session),
);

/// Every page of the settings. Add one here to show it.
final settingsPages = [
  SettingsPage(
    'Account',
    Icons.person_outline,
    (settings, session, _) => AccountPage(session: session, settings: settings),
  ),
  profilePage,
  statusPage,
  SettingsPage(
    'Look',
    Icons.palette_outlined,
    (settings, session, _) => LookPage(settings: settings, session: session),
  ),
  SettingsPage(
    'Notifications',
    Icons.notifications_outlined,
    (_, session, notifications) => NotificationsPage(
      store: notifications.store,
      working: notifications.working,
      phone: notifications.phone,
      servers: {for (final server in session.servers) server.id: server.name},
    ),
  ),
  directPage,
  SettingsPage(
    'Files',
    Icons.image_outlined,
    (settings, _, _) => FilesPage(settings: settings),
  ),
  soundPage,
  soundboardPage,
  streamsPage,
  streamerPage,
  hotkeysPage,
  whispersPage,
  activityPage,
  windowPage,
  verifiedPage,
  updatesPage,
];

/// The pages to choose from, in place of the channels.
class SettingsList extends StatelessWidget {
  const SettingsList({
    super.key,
    required this.onSelected,
    required this.hasHotkeys,
    required this.hasSoundboard,
    required this.hasWhispers,
    required this.hasGames,
    required this.hasCardDecoding,
    required this.hasTray,
    required this.hasDirect,
    required this.hasStatuses,
    required this.hasLooks,
    this.selected,
  });

  final bool hasHotkeys;
  final bool hasSoundboard;
  final bool hasWhispers;
  final bool hasGames;
  final bool hasCardDecoding;
  final bool hasTray;
  final bool hasDirect;
  final bool hasStatuses;
  final bool hasLooks;
  final SettingsPage? selected;
  final void Function(SettingsPage page) onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
      children: [
        Semantics(
          header: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
            child: Text(
              'Null9 settings',
              style: palette.heading(20, colour: palette.listText),
            ),
          ),
        ),
        for (final page in settingsPages)
          if ((page != hotkeysPage || hasHotkeys) &&
              (page != whispersPage || hasWhispers) &&
              (page != soundboardPage || hasSoundboard) &&
              (page != activityPage || hasGames) &&
              (page != streamsPage || hasCardDecoding) &&
              (page != statusPage || hasStatuses) &&
              (page != profilePage || hasLooks) &&
              (page != windowPage || hasTray) &&
              (page != directPage || hasDirect))
            ListButton(
              icon: page.icon,
              text: page.title,
              colour: page == selected ? palette.listText : palette.listMuted,
              isBold: page == selected,
              isSelected: page == selected,
              onTap: () => onSelected(page),
            ),
      ],
    );
  }
}
