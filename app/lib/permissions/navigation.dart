import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../guests/passes.dart';
import '../state/session.dart';
import 'models.dart';
import 'names.dart';
import 'ranks.dart';

/// Something in the server's settings that can be opened.
@immutable
sealed class ServerPlace {
  const ServerPlace();
}

class OverviewPlace extends ServerPlace {
  const OverviewPlace();
}

/// What takes up space there, and clearing old files.
class SpacePlace extends ServerPlace {
  const SpacePlace();
}

class RolesPlace extends ServerPlace {
  const RolesPlace([this.roleId]);
  final String? roleId;
}

/// The permissions in one channel or group, or in the first one if that is not
/// said.
class ChannelsPlace extends ServerPlace {
  const ChannelsPlace([this.place, this.subject]) : held = null;

  /// Someone with a role only there.
  const ChannelsPlace.held(Place this.place, PlaceRole this.held)
    : subject = null;
  final Place? place;

  /// Whose permissions there are open.
  final Subject? subject;
  final PlaceRole? held;
}

/// Why someone can or cannot do each thing in a channel.
class WhyPlace extends ServerPlace {
  const WhyPlace({this.userId, this.channelId});
  final String? userId;
  final String? channelId;
}

class PreviewPlace extends ServerPlace {
  const PreviewPlace(this.subject, {this.heldIn});
  final Subject subject;

  /// For a role, as if someone held it only there.
  final Place? heldIn;
}

class PeoplePlace extends ServerPlace {
  const PeoplePlace([this.userId]);

  /// Whom the keyboard starts at.
  final String? userId;
}

/// What moderators did about one person, and the reports about them.
class HistoryPlace extends ServerPlace {
  const HistoryPlace(this.userId, {this.name});
  final String userId;

  /// For someone who is not on the server.
  final String? name;
}

class EmojiPlace extends ServerPlace {
  const EmojiPlace();
}

class WelcomePlace extends ServerPlace {
  const WelcomePlace();
}

class InvitesPlace extends ServerPlace {
  const InvitesPlace();
}

class BadgesPlace extends ServerPlace {
  const BadgesPlace();
}

class LogPlace extends ServerPlace {
  const LogPlace();
}

/// What people reported.
class ReportsPlace extends ServerPlace {
  const ReportsPlace([this.code]) : isClosed = false;
  const ReportsPlace.closed(String this.code) : isClosed = true;

  /// The one to open.
  final String? code;
  final bool isClosed;
}

/// The games whose news the server posts.
class GameNewsPlace extends ServerPlace {
  const GameNewsPlace();
}

/// How the machine of the server does, for the people who run it.
class HealthPlace extends ServerPlace {
  const HealthPlace({this.showsWeek = false});

  /// Whether a phone shows the charts, which have a page of their own there.
  final bool showsWeek;
}

/// Who signs in at the login service of the server, for the people who run it.
class AccountsPlace extends ServerPlace {
  const AccountsPlace();
}

/// Which game servers of the host's list the server shows.
class GameServersPlace extends ServerPlace {
  const GameServersPlace();
}

/// Which version the server runs, for the people who run it.
class UpdatesPlace extends ServerPlace {
  const UpdatesPlace();
}

/// Lets anything below it open a part of the server's settings.
class ServerNavigation extends InheritedWidget {
  const ServerNavigation({
    super.key,
    required this.open,
    this.openMessage,
    this.openShortCommands,
    this.openOwnDays,
    required super.child,
  });

  final void Function(ServerPlace place) open;

  /// Shows a message where it was written.
  final Future<void> Function(Message message)? openMessage;

  /// Shows the page of the person's short commands.
  final void Function()? openShortCommands;

  /// Shows the page with the days that the person wants celebrated.
  final void Function()? openOwnDays;

  static void Function(ServerPlace place) of(BuildContext context) =>
      maybeOf(context)!;

  /// Null in the window of a stream, which has none of these places.
  static void Function(ServerPlace place)? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ServerNavigation>()?.open;

  static Future<void> Function(Message message)? openMessageOf(
    BuildContext context,
  ) => context.getInheritedWidgetOfExactType<ServerNavigation>()?.openMessage;

  static void Function()? openShortCommandsOf(BuildContext context) => context
      .getInheritedWidgetOfExactType<ServerNavigation>()
      ?.openShortCommands;

  static void Function()? openOwnDaysOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ServerNavigation>()?.openOwnDays;

  @override
  bool updateShouldNotify(ServerNavigation old) => false;
}

extension Openable on Session {
  /// The channels and groups whose permissions the person may change.
  List<Place> get manageablePlaces => _placesWith('change_channel_permissions');

  /// Those where they may ask why someone can do something.
  List<Place> get explainablePlaces => _placesWith('explain_access');

  /// Every channel and group that the person can see.
  List<Place> get visiblePlaces => _placesWith('view_channel');

  List<Place> _placesWith(String permission) {
    bool isMine(Set<String> held) => held.contains(permission);
    final server = this.server;
    if (server == null) return const [];
    List<Channel> channelsIn(String? groupId) => [
      for (final channel in server.channels)
        if (channel.groupId == groupId && isMine(channel.permissions)) channel,
    ];
    return [
      for (final channel in channelsIn(null)) Place.channel(channel.id),
      for (final group in server.groups) ...[
        // Someone can manage a group without being let into it.
        if (isMine(group.permissions) &&
            group.permissions.contains('view_channel'))
          Place.group(group.id),
        for (final channel in channelsIn(group.id)) Place.channel(channel.id),
      ],
    ];
  }

  bool _mayAny(Set<String> permissions) =>
      server?.permissions.any(permissions.contains) ?? false;

  bool mayOpen(ServerPlace place) => switch (place) {
    OverviewPlace() => _mayAny(const {
      'manage_server',
      'limit_shares',
      'switch_recording',
      'set_away_channel',
    }),
    SpacePlace() =>
      triesLater &&
          (server?.hasClearing ?? false) &&
          server!.channels.any(
            (channel) => channel.permissions.contains('manage_messages'),
          ),
    RolesPlace() => _mayAny(const {'manage_roles'}),
    PreviewPlace() => _mayAny(const {'explain_access'}),
    PeoplePlace() =>
      _mayAny(const {
            'give_roles',
            'time_out_members',
            'kick_members',
            'ban_members',
            'view_bans',
          }) ||
          (server?.roles.any(mayGive) ?? false),
    HistoryPlace(:final userId) =>
      triesNext &&
          (server?.hasHistory ?? false) &&
          _mayAny(const {'time_out_members'}) &&
          // The server knows how high someone ranked who left.
          userId != account.id &&
          (memberOf(userId) == null || outranks(Subject.person(userId))),
    // Older servers have none, whatever someone may do there.
    EmojiPlace() =>
      _mayAny(const {'manage_emoji'}) && emojiOf(serverId) != null,
    WelcomePlace() =>
      _mayAny(const {'edit_welcome'}) && welcomes.of(serverId) != null,
    InvitesPlace() =>
      _mayAny(const {'create_invites'}) || channelsForGuests.isNotEmpty,
    BadgesPlace() => mayGiveBadges,
    LogPlace() => _mayAny(const {'view_log'}),
    ReportsPlace() => triesNext && _mayAny(const {handleReports}),
    // Nothing to choose from while the host has it off, unless there are games from before.
    GameNewsPlace() =>
      _mayAny(const {'manage_server'}) && gameNews.isUsedOn(serverId),
    // No role gives this: it is about the installation and every server on it.
    UpdatesPlace() => account.isAdmin,
    HealthPlace() || AccountsPlace() => account.isAdmin && triesLater,
    GameServersPlace() => triesLater && _mayAny(const {'manage_server'}),
    ChannelsPlace() => manageablePlaces.isNotEmpty,
    WhyPlace() => explainablePlaces.isNotEmpty,
  };

  String titleOf(ServerPlace place) => switch (place) {
    OverviewPlace() => 'Server',
    SpacePlace() => 'What takes up space',
    RolesPlace() => 'Roles',
    ChannelsPlace() => 'Channel permissions',
    WhyPlace() => 'Why can they do this?',
    PreviewPlace(:final subject) => 'Preview as ${nameOfSubject(subject)}',
    PeoplePlace() => 'People',
    HistoryPlace(:final userId, :final name) =>
      memberOf(userId)?.displayName ?? name ?? 'Someone who left',
    EmojiPlace() => 'Emoji and GIFs',
    WelcomePlace() => 'Welcome',
    InvitesPlace() => 'Invites',
    BadgesPlace() => 'Badges',
    LogPlace() => 'Log',
    ReportsPlace() => 'Reports',
    GameNewsPlace() => 'Game news',
    HealthPlace(:final showsWeek) => showsWeek ? 'The last 7 days' : 'Health',
    AccountsPlace() => 'Accounts',
    GameServersPlace() => 'Game servers',
    UpdatesPlace() => 'Updates',
  };

  String detailOf(ServerPlace place) => switch (place) {
    OverviewPlace() =>
      'Its name, limits for shared screens, and the away channel.',
    SpacePlace() => 'The files in the channels where you may delete messages.',
    RolesPlace() => 'A role higher in the list outranks those below it.',
    ChannelsPlace() => 'What roles and people can do in one place.',
    WhyPlace() =>
      'Every permission, and the one setting that decided it. Channels you '
          "can't see are not listed.",
    PreviewPlace() => "Channels you can't see are not listed.",
    PeoplePlace() => peopleText(memberCount),
    HistoryPlace() => 'Only moderators see this page',
    EmojiPlace() =>
      'Pictures for messages and reactions, and GIFs for everyone here to send. '
          'The limits are about space on the disk of the server, and whoever '
          'runs it can change them.',
    WelcomePlace() => 'What people read when they open the server.',
    InvitesPlace() => 'Ways to join that still work.',
    BadgesPlace() =>
      'Badges that your group makes up. Give one from the menu of a person. '
          'Null9 never gives any by itself.',
    ReportsPlace() => "You don't see who sent a report.",
    GameNewsPlace() =>
      'When a game gets an update, a post in a channel says so.',
    HealthPlace() ||
    AccountsPlace() ||
    UpdatesPlace() => 'Only people who run this Null9 server see this.',
    GameServersPlace() =>
      'The ones in the list on the machine that runs Null9. The list can only be '
          'changed there, so nobody who gets into an account can point Null9 at '
          'something else.',
    LogPlace() =>
      'Who changed what. Nobody can edit it, and entries are deleted after 90 '
          "days. Entries about channels you can't see are not listed.",
  };
}
