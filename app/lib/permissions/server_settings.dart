import 'package:material_ui/material_ui.dart';

import '../badges/badge_parts.dart';
import '../badges/badges_page.dart';
import '../game_servers/game_server_words.dart' show gameServersIcon;
import '../game_servers/game_servers_page.dart';
import '../gifs/emoji_and_gifs_page.dart';
import '../game_news/game_news_page.dart';
import '../game_news/news_post.dart' show newsIcon;
import '../health/health_page.dart';
import '../own_login/accounts_page.dart';
import '../reports/reports_page.dart';
import '../screens/channel_list.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../updates/server_updates.dart';
import '../welcome/welcome_settings.dart';
import 'channels_page.dart';
import 'history_page.dart';
import 'invites_page.dart';
import 'log_view.dart';
import 'navigation.dart';
import 'people_page.dart';
import 'preview_page.dart';
import 'roles_page.dart';
import 'server_page.dart';
import 'space_page.dart';
import 'why_page.dart';

/// The parts of the server's settings, as the list names them, under their headings. Which
/// part a new setting joins is in docs/design/where-things-go.md.
const _headings = <(String, List<(String, IconData, ServerPlace)>)>[
  (
    'Server',
    [
      ('Server', Icons.dns_outlined, OverviewPlace()),
      ('What takes up space', Icons.pie_chart_outline, SpacePlace()),
      ('Welcome', Icons.waving_hand_outlined, WelcomePlace()),
      ('Emoji and GIFs', Icons.emoji_emotions_outlined, EmojiPlace()),
    ],
  ),
  (
    'People',
    [
      ('People', Icons.people_outline, PeoplePlace()),
      ('Roles', Icons.shield_outlined, RolesPlace()),
      ('Channel permissions', Icons.key_outlined, ChannelsPlace()),
      ('Invites', Icons.person_add_alt, InvitesPlace()),
      ('Badges', badgeIcon, BadgesPlace()),
    ],
  ),
  (
    'Safety',
    [
      ('Reports', Icons.flag_outlined, ReportsPlace()),
      ('Log', Icons.history, LogPlace()),
    ],
  ),
  (
    'Connections',
    [
      ('Game servers', gameServersIcon, GameServersPlace()),
      ('Game news', newsIcon, GameNewsPlace()),
    ],
  ),
  (
    'This machine',
    [
      ('Accounts', Icons.badge_outlined, AccountsPlace()),
      ('Health', Icons.monitor_heart_outlined, HealthPlace()),
      ('Updates', Icons.download_outlined, UpdatesPlace()),
    ],
  ),
];

extension ServerSettings on Session {
  /// Whether [place] stands in the list itself. What takes up space is behind "Server" for whoever
  /// may open that.
  bool _lists(ServerPlace place) =>
      mayOpen(place) &&
      !(place is SpacePlace && mayOpen(const OverviewPlace()));

  /// What the person may open, the first of it on top.
  List<ServerPlace> get serverPlaces => [
    for (final (_, parts) in _headings)
      for (final (_, _, place) in parts)
        if (_lists(place)) place,
  ];
}

/// Whether [place] is found under [part] of the list.
bool _isIn(ServerPlace part, ServerPlace? place) => switch (place) {
  SpacePlace() => part is OverviewPlace || part is SpacePlace,
  WhyPlace() || PreviewPlace() => part is ChannelsPlace,
  HistoryPlace() => part is PeoplePlace,
  null => false,
  _ => part.runtimeType == place.runtimeType,
};

/// The parts to choose from, in place of the channels.
class ServerSettingsList extends StatelessWidget {
  const ServerSettingsList({super.key, required this.session, this.open});

  final Session session;
  final ServerPlace? open;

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
              '${session.server?.name ?? 'Server'} settings',
              style: palette.heading(20, colour: palette.listText),
            ),
          ),
        ),
        for (final (heading, parts) in _headings)
          ...underHeading(heading, [
            for (final (title, icon, place) in parts)
              if (session._lists(place))
                ListButton(
                  icon: icon,
                  text: title,
                  colour: _isIn(place, open)
                      ? palette.listText
                      : palette.listMuted,
                  isBold: _isIn(place, open),
                  isSelected: _isIn(place, open),
                  trailing: place is ReportsPlace
                      ? _NewReports(session: session)
                      : null,
                  onTap: () => ServerNavigation.of(context)(place),
                ),
          ]),
      ],
    );
  }
}

/// How many reports nobody has taken yet.
class _NewReports extends StatelessWidget {
  const _NewReports({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final serverId = session.serverId!;
    session.reports.follow(serverId);
    return ListenableBuilder(
      listenable: session.reports,
      builder: (context, _) => switch (session.reports.newOn(serverId)) {
        0 => const SizedBox.shrink(),
        final count => CountBadge(count),
      },
    );
  }
}

/// One part of the server's settings.
class ServerSettingsView extends StatelessWidget {
  const ServerSettingsView({
    super.key,
    required this.session,
    required this.place,
  });

  final Session session;
  final ServerPlace place;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    // Another part starts at its top.
    key: ValueKey((
      session.serverId,
      place.runtimeType,
      switch (place) {
        HealthPlace(:final showsWeek) => showsWeek,
        HistoryPlace(:final userId) => userId,
        _ => false,
      },
    )),
    padding: context.palette.page(top: 8),
    child: Material(
      type: MaterialType.transparency,
      child: !session.mayOpen(place)
          ? const Text(
              'You may no longer open this. Someone changed what you can do '
              'here.',
              style: TextStyle(fontSize: 16),
            )
          : switch (place) {
              SpacePlace() => SpacePage(session: session),
              OverviewPlace() => ServerPage(session: session),
              RolesPlace(:final roleId) => RolesPage(
                session: session,
                roleId: roleId,
              ),
              ChannelsPlace(:final place, :final subject, :final held) =>
                ChannelsPage(
                  session: session,
                  place: place,
                  subject: subject,
                  held: held,
                ),
              WhyPlace(:final userId, :final channelId) => WhyPage(
                session: session,
                userId: userId,
                channelId: channelId,
              ),
              PreviewPlace(:final subject, :final heldIn) => PreviewPage(
                session: session,
                subject: subject,
                heldIn: heldIn,
              ),
              PeoplePlace(:final userId) => PeoplePage(
                session: session,
                userId: userId,
              ),
              HistoryPlace(:final userId, :final name) => PersonHistory(
                session: session,
                userId: userId,
                name: name,
              ),
              EmojiPlace() => EmojiAndGifsPage(session: session),
              WelcomePlace() => WelcomeSettings(session: session),
              InvitesPlace() => InvitesPage(session: session),
              BadgesPlace() => BadgesPage(session: session),
              ReportsPlace(:final code, :final isClosed) => ReportsPage(
                session: session,
                code: code,
                isClosed: isClosed,
              ),
              LogPlace() => LogView(session: session),
              GameNewsPlace() => GameNewsPage(session: session),
              HealthPlace(:final showsWeek) => HealthPage(
                session: session,
                showsWeek: showsWeek,
              ),
              GameServersPlace() => GameServersPage(session: session),
              AccountsPlace() => AccountsPage(session: session),
              UpdatesPlace() => ServerUpdatesPage(session: session),
            },
    ),
  );
}
