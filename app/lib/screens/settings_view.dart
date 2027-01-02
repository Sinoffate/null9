import 'package:material_ui/material_ui.dart';

import '../activity/activity_page.dart';
import '../control/control_page.dart';
import '../direct/direct_page.dart';
import '../files/file_settings.dart';
import '../finding/find_box.dart';
import '../finding/found.dart';
import '../finding/mark.dart';
import '../help/help_in_list.dart';
import '../notifications/app_notifications.dart';
import '../notifications/notifications_page.dart';
import '../read_aloud/read_aloud_settings.dart';
import '../short_commands/short_commands.dart';
import '../short_commands/short_commands_page.dart';
import '../soundboard/soundboard_page.dart';
import '../start/start_settings.dart';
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

/// Only on a computer, for who sees what comes after the next release.
final controlPage = SettingsPage(
  'Control pad',
  Icons.grid_view_outlined,
  (_, _, _) => const ControlPage(),
);

/// Only where the window can hide in the tray.
final windowPage = SettingsPage(
  'Window',
  Icons.web_asset,
  (settings, _, _) => WindowPage(settings: settings),
);

/// The same page, for who can choose where Null9 starts.
final startAndWindowPage = SettingsPage(
  'Start and window',
  Icons.web_asset,
  _buildStart,
);

/// The same without a window, as on a phone.
final startPage = SettingsPage(
  'Start',
  Icons.rocket_launch_outlined,
  _buildStart,
);

Widget _buildStart(
  Settings settings,
  Session session,
  AppNotifications notifications,
) => WindowPage(
  settings: settings,
  start: StartSettings(settings: settings, session: session),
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
  (settings, session, _) => SoundPage(settings: settings, session: session),
);

/// Only for who sees what comes in the next release, on a server that knows a status.
final statusPage = SettingsPage(
  'Status',
  Icons.sentiment_satisfied_outlined,
  (settings, _, _) => StatusPage(settings: settings),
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

/// Only for who sees what comes after the next release.
final shortCommandsPage = SettingsPage(
  'Short commands',
  Icons.short_text,
  (settings, _, _) => ShortCommandsPage(commands: ShortCommands(settings)),
);

final accountPage = SettingsPage(
  'Account',
  Icons.person_outline,
  (settings, session, _) => AccountPage(session: session, settings: settings),
);

final lookPage = SettingsPage(
  'Look',
  Icons.palette_outlined,
  (settings, session, _) => LookPage(settings: settings, session: session),
);

final notificationsPage = SettingsPage(
  'Notifications',
  Icons.notifications_outlined,
  (settings, session, notifications) => NotificationsPage(
    store: notifications.store,
    working: notifications.working,
    phone: notifications.phone,
    homeScreen: notifications.phone == null ? null : settings,
    showsEvents: session.triesLater,
    findFollowed: settings.triesLater ? session.findPerson : null,
    servers: {for (final server in session.servers) server.id: server.name},
    readAloud: switch (notifications.readAloud) {
      final readAloud? => ReadAloudSettings(
        readAloud: readAloud,
        session: session,
      ),
      null => null,
    },
  ),
);

final filesPage = SettingsPage(
  'Files',
  Icons.image_outlined,
  (settings, _, _) => FilesPage(settings: settings),
);

/// Every page of the settings under its heading. Add one here to show it. Which page a new
/// setting joins is in docs/design/where-things-go.md.
final settingsHeadings = <(String, List<SettingsPage>)>[
  (
    'You',
    [accountPage, statusPage, directPage, verifiedPage, shortCommandsPage],
  ),
  ('Talking', [soundPage, soundboardPage, whispersPage]),
  (
    'Playing and streaming',
    [activityPage, streamsPage, streamerPage, controlPage],
  ),
  (
    'The app',
    [
      lookPage,
      notificationsPage,
      hotkeysPage,
      filesPage,
      windowPage,
      startAndWindowPage,
      startPage,
      updatesPage,
    ],
  ),
];

/// The same without the headings. The first one opens with the settings.
final settingsPages = [for (final (_, pages) in settingsHeadings) ...pages];

/// The pages to choose from, in place of the channels.
class SettingsList extends StatelessWidget {
  const SettingsList({
    super.key,
    required this.onSelected,
    required this.onClose,
    required this.finding,
    required this.help,
    required this.settings,
    required this.serverName,
    required this.hasHotkeys,
    required this.hasSoundboard,
    required this.hasWhispers,
    required this.hasGames,
    required this.hasCardDecoding,
    required this.hasTray,
    required this.hasStart,
    required this.hasDirect,
    required this.hasStatuses,
    required this.hasControl,
    required this.hasShortCommands,
    this.selected,
  });

  final bool hasHotkeys;
  final bool hasSoundboard;
  final bool hasWhispers;
  final bool hasGames;
  final bool hasCardDecoding;
  final bool hasTray;
  final bool hasStart;
  final bool hasDirect;
  final bool hasStatuses;
  final bool hasControl;
  final bool hasShortCommands;
  final SettingsPage? selected;

  /// Opens a page, and shows where the setting of [SettingMark] is.
  final void Function(SettingsPage page, [SettingMark? mark]) onSelected;
  final VoidCallback onClose;
  final Finding finding;
  final HelpInList help;
  final Settings settings;

  /// The open server, which can be too old for a page. Null without one.
  final String? serverName;

  bool _isThere(SettingsPage page) =>
      (page != hotkeysPage || hasHotkeys) &&
      (page != whispersPage || hasWhispers) &&
      (page != soundboardPage || hasSoundboard) &&
      (page != activityPage || hasGames) &&
      (page != streamsPage || hasCardDecoding) &&
      (page != statusPage || hasStatuses) &&
      (page != controlPage || hasControl) &&
      (page != shortCommandsPage || hasShortCommands) &&
      (page != windowPage || hasTray && !hasStart) &&
      (page != startAndWindowPage || hasTray && hasStart) &&
      (page != startPage || hasStart && !hasTray) &&
      (page != directPage || hasDirect);

  /// Every page and setting, for the search and for the buttons of the help.
  List<Found> found(
    void Function(SettingsPage page, [SettingMark? mark]) open,
  ) => foundInApp(
    settings: settings,
    serverName: serverName,
    isThere: _isThere,
    open: open,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return FindList(
      title: 'Null9 settings',
      finding: finding,
      all: () => [...found(onSelected), ...help.found],
      onClose: onClose,
      below: HelpEntry(help),
      whereNothing: help.whereNothing(finding),
      pages: [
        for (final (heading, pages) in settingsHeadings)
          ...underHeading(heading, [
            for (final page in pages)
              if (_isThere(page))
                ListButton(
                  icon: page.icon,
                  text: page.title,
                  colour: page == selected
                      ? palette.listText
                      : palette.listMuted,
                  isBold: page == selected,
                  isSelected: page == selected,
                  onTap: () => onSelected(page),
                ),
          ]),
      ],
    );
  }
}
