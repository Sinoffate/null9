import 'dart:math';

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

  /// The roles that people hold only in [place], the highest first. For a channel that follows
  /// its group, those held in the group are among them.
  List<PlaceRole> heldOnlyIn(Place place) {
    final channel = place.isGroup ? null : channelOf(place.id);
    final group = channel != null && channel.followsGroup
        ? Place.group(channel.groupId!)
        : null;
    int position(PlaceRole held) => roleOf(held.roleId)?.position ?? 0;
    return [
      for (final held in placeRoles)
        if (held.place == place || held.place == group) held,
    ]..sort((a, b) => position(b).compareTo(position(a)));
  }

  /// The roles that someone holds only in [place], each once.
  List<Role> rolesOnlyIn(Place place, String userId) => [
    ...{
      for (final held in heldOnlyIn(place))
        if (held.userId == userId) ?roleOf(held.roleId),
    },
  ];

  /// Whether the role behind [reason] is held in the group that the channel follows, and not in
  /// the channel itself.
  bool isHeldInGroup(Reason reason, String userId, String channelId) =>
      !reason.roleIds.any(
        (roleId) => placeRoles.contains(
          PlaceRole(Place.channel(channelId), userId: userId, roleId: roleId),
        ),
      );

  /// Someone's rank for anything done in [place].
  int rankIn(Place place, String userId) => [
    rankOf(userId),
    for (final role in rolesOnlyIn(place, userId)) role.position,
  ].reduce(max);

  /// Whether the person ranks above [subject] for anything done in [place]. For a group and a
  /// person, that takes it in each channel that follows the group too.
  bool outranksIn(Place place, Subject subject) {
    if (!subject.isPerson) {
      final role = roleOf(subject.id);
      return role != null && role.position < rankIn(place, account.id);
    }
    if (subject.id == account.id) return false;
    return [
      place,
      if (place.isGroup)
        for (final channel in server?.channels ?? const <Channel>[])
          if (channel.followsGroup && channel.groupId == place.id)
            Place.channel(channel.id),
    ].every((one) => rankIn(one, subject.id) < rankIn(one, account.id));
  }

  /// Whether the person may give [role] to someone in [place] only. The server also asks for
  /// what the role always allows.
  bool mayGiveIn(Place place, Role role) {
    final held = heldIn(place);
    return (server?.knowsPlaceRoles ?? false) &&
        held.contains('give_roles') &&
        !role.isEveryone &&
        outranksIn(place, Subject.role(role.id)) &&
        held.containsAll(forPlaces(role.permissions)) &&
        held.containsAll(forPlaces(role.never ?? const {}));
  }

  /// Whether there is any role that they may give in [place] only.
  bool mayGiveSomeIn(Place place) =>
      server?.roles.any((role) => mayGiveIn(place, role)) ?? false;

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

  /// The name of [group] for a choice out of many. Two groups in different ones can have the
  /// same name, so it says where it lies.
  String pathOf(Group group) => switch (groupOf(group.parentId)) {
    final parent? => '${parent.name} / ${group.name}',
    null => group.name,
  };

  /// Whether [place] has the permissions of the group around it instead of its own.
  bool isFollowing(Place place) => place.isGroup
      ? groupOf(place.id)?.followsParent ?? false
      : channelOf(place.id)?.followsGroup ?? false;

  /// The group whose permissions count in [place], if it has none of its own. That can be the
  /// one around the group of a channel.
  Group? followedBy(Place place) {
    if (!isFollowing(place)) return null;
    if (place.isGroup) return groupOf(groupOf(place.id)?.parentId);
    final group = groupOf(channelOf(place.id)?.groupId);
    return group != null && group.followsParent
        ? groupOf(group.parentId)
        : group;
  }

  /// The channels in [group], and in the groups in it. Each with whether a change to the
  /// permissions of [group] reaches it.
  Iterable<(Channel, bool)> channelsUnder(String groupId) sync* {
    for (final channel in server?.channels ?? const <Channel>[]) {
      final group = groupOf(channel.groupId);
      if (group == null) continue;
      if (group.id == groupId) {
        yield (channel, channel.followsGroup);
      } else if (group.parentId == groupId) {
        yield (channel, channel.followsGroup && group.followsParent);
      }
    }
  }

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
          maySlow(channel) ||
          channel.kind == ChannelKind.voice &&
              (channel.may('change_channel_sound') ||
                  triesLater &&
                      channel.allowsVisitors != null &&
                      channel.may('change_channel_permissions')));

  /// Whether someone may set the slow mode of a channel. Managing it is not enough.
  bool maySlow(Channel channel) =>
      hasSlowMode(channel) && channel.may('manage_messages');

  /// Whether [channel] can have slow mode.
  bool hasSlowMode(Channel channel) =>
      triesNext &&
      channel.kind == ChannelKind.text &&
      channel.temporary == null &&
      channel.slowModeSeconds != null;

  /// The rows of permissions that the server knows. Someone who may do everything has every
  /// permission there is, so one that they lack does not exist.
  Iterable<PermissionGroup> get permissionRows {
    final server = this.server;
    final held = server?.permissions ?? const {};
    final all =
        permissionGroups(
          hasParts: server?.hasPermissionParts ?? false,
          hasPlaceRoles: server?.knowsPlaceRoles ?? false,
        ).thatAre(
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

  /// The same in a sentence, also when some of it is unknown to this version of the app.
  String changeWords(Set<String> names) => listed([
    for (final words in wordsFor(names, isHere: true)) words.toLowerCase(),
    if (!knownPermissions.containsAll(names))
      'something that this version of the app cannot name',
  ]);
}
