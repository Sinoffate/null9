import '../api/models.dart';
import '../state/session.dart';
import 'models.dart';
import 'names.dart';

/// Who stands above whom on the server on screen.
///
/// The app uses this only to choose what to offer. Whether something is allowed
/// is always the server's decision.
extension Ranks on Session {
  static const _owner = 1 << 31;

  bool get isOwner => server?.ownerId == account.id;

  /// The position of someone's highest role. The owner is above every role.
  int rankOf(String userId) {
    final server = this.server;
    if (server == null) return 0;
    if (userId == server.ownerId) return _owner;
    final held = memberOf(userId)?.roleIds ?? const {};
    for (final role in server.roles) {
      if (held.contains(role.id)) return role.position;
    }
    return 0;
  }

  int get myRank => rankOf(account.id);

  bool outranks(Subject subject) {
    if (subject.isPerson) {
      return subject.id != account.id && rankOf(subject.id) < myRank;
    }
    final role = roleOf(subject.id);
    return role != null && role.position < myRank;
  }

  Role? roleOf(String id) =>
      server?.roles.where((role) => role.id == id).firstOrNull;

  String roleName(String id) => switch (roleOf(id)) {
    null => 'a deleted role',
    Role(isEveryone: true, name: 'everyone') => 'Everyone',
    final role => role.name,
  };

  /// Their roles, the highest first, without the one that everyone has.
  List<Role> rolesOf(String userId) {
    final held = memberOf(userId)?.roleIds ?? const {};
    return [
      for (final role in server?.roles ?? const <Role>[])
        if (held.contains(role.id)) role,
    ];
  }

  /// Their highest role that has a colour, which is the colour of their name.
  Role? colourRoleOf(String userId) =>
      rolesOf(userId).where((role) => role.color != null).firstOrNull;

  /// The role that they stand under in the people list. Null if they have none, or only hidden
  /// ones.
  Role? listRoleOf(String userId) =>
      rolesOf(userId)
          .where((role) => !(role.isHiddenInList ?? false))
          .firstOrNull;

  String nameOfSubject(Subject subject) => !subject.isPerson
      ? roleName(subject.id)
      : memberOf(subject.id)?.displayName ?? 'Someone who left';

  Channel? channelOf(String? id) =>
      server?.channels.where((channel) => channel.id == id).firstOrNull;
  Group? groupOf(String? id) =>
      server?.groups.where((group) => group.id == id).firstOrNull;

  /// Null for a place that is gone, or that the person may no longer see.
  String? nameOfPlace(Place place) =>
      place.isGroup ? groupOf(place.id)?.name : channelOf(place.id)?.name;

  /// What the person may do in [place].
  Set<String> heldIn(Place place) =>
      (place.isGroup
          ? groupOf(place.id)?.permissions
          : channelOf(place.id)?.permissions) ??
      const {};

  /// Whether someone may change the channel itself, apart from its place and who can do what.
  bool mayEdit(Channel channel) =>
      channel.temporary == null &&
      (channel.may('manage_channels') ||
          channel.kind == ChannelKind.voice &&
              channel.may('change_channel_sound'));

  /// The rows of permissions that the server knows. Someone who may do everything has every
  /// permission there is, so one that they lack does not exist.
  Iterable<PermissionGroup> get permissionRows {
    final server = this.server;
    final held = server?.permissions ?? const {};
    final all = permissionGroups(hasParts: server?.hasPermissionParts ?? false)
        .thatAre(
          (permission) => switch (permission.name) {
            'use_camera' => showsCameras,
            makeEvents => triesLater,
            // Without the screens for it, it would do nothing.
            handleReports => triesNext,
            _ => true,
          },
        );
    return held.contains('administrator')
        ? all.thatAre((permission) => held.contains(permission.name))
        : all;
  }

  /// What the permissions in [names] are called, for one place or for the whole server.
  /// Several that make up a row have its name.
  List<String> wordsFor(Set<String> names, {required bool isHere}) => [
    for (final row in permissionRows) ...row.wordsFor(names, isHere: isHere),
  ];
}
