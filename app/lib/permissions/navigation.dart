import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import 'models.dart';
import 'ranks.dart';

/// Something in the server's settings that can be opened.
@immutable
sealed class ServerPlace {
  const ServerPlace();
}

class RolesPlace extends ServerPlace {
  const RolesPlace([this.roleId]);
  final String? roleId;
}

/// The permissions in one channel or group, or in the first one if that is not
/// said.
class ChannelsPlace extends ServerPlace {
  const ChannelsPlace([this.place, this.subject]);
  final Place? place;

  /// Whose permissions there are open.
  final Subject? subject;
}

/// Why someone can or cannot do each thing in a channel.
class WhyPlace extends ServerPlace {
  const WhyPlace({this.userId, this.channelId});
  final String? userId;
  final String? channelId;
}

class PreviewPlace extends ServerPlace {
  const PreviewPlace(this.subject);
  final Subject subject;
}

/// Lets anything below it open a part of the server's settings.
class ServerNavigation extends InheritedWidget {
  const ServerNavigation({super.key, required this.open, required super.child});

  final void Function(ServerPlace place) open;

  static void Function(ServerPlace place) of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ServerNavigation>()!.open;

  @override
  bool updateShouldNotify(ServerNavigation old) => false;
}

extension Openable on Session {
  /// The channels and groups whose permissions the person may change.
  List<Place> get manageablePlaces {
    bool isMine(Set<String> held) => held.contains('manage_roles');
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

  bool mayOpen(ServerPlace place) => switch (place) {
    RolesPlace() ||
    PreviewPlace() => server?.permissions.contains('manage_roles') ?? false,
    ChannelsPlace() || WhyPlace() => manageablePlaces.isNotEmpty,
  };

  String titleOf(ServerPlace place) => switch (place) {
    RolesPlace() => 'Roles',
    ChannelsPlace() => 'Channel permissions',
    WhyPlace() => 'Why can they do this?',
    PreviewPlace(:final subject) => 'Preview as ${nameOfSubject(subject)}',
  };

  String detailOf(ServerPlace place) => switch (place) {
    RolesPlace() => 'A role higher in the list outranks those below it.',
    ChannelsPlace() => 'What roles and people can do in one place.',
    WhyPlace() =>
      'Every permission, and the one setting that decided it. Channels you '
          "can't see are not listed.",
    PreviewPlace() => "Channels you can't see are not listed.",
  };
}
