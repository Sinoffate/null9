import 'dart:math';

import '../newcomers/models.dart' show letInMembers;
import '../api/models.dart';
import '../state/session.dart';
import 'models.dart';
import 'names.dart';
import 'protection.dart';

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

  /// The places whose roles count in [place]: itself, and the groups that it follows. A group
  /// can follow the one around it, and still have roles of its own.
  List<Place> placesCountingIn(Place place) {
    final around = switch (place.isGroup) {
      true => groupOf(place.id)?.parentId,
      false => channelOf(place.id)?.groupId,
    };
    return [
      place,
      if (around != null && isFollowing(place))
        ...placesCountingIn(Place.group(around)),
    ];
  }

  /// The roles that people hold only in [place], the highest first. Those held in a group that
  /// it follows are among them.
  List<PlaceRole> heldOnlyIn(Place place) {
    final places = placesCountingIn(place);
    int position(PlaceRole held) => roleOf(held.roleId)?.position ?? 0;
    return [
      for (final held in placeRoles)
        if (places.contains(held.place)) held,
    ]..sort((a, b) => position(b).compareTo(position(a)));
  }

  /// The roles that someone holds only in [place], each once.
  List<Role> rolesOnlyIn(Place place, String userId) => [
    ...{
      for (final held in heldOnlyIn(place))
        if (held.userId == userId) ?roleOf(held.roleId),
    },
  ];

  /// Where someone holds a role behind [reason] that counts in the channel: there, or in a group
  /// that it follows. Null if that is not known.
  Place? whereHeld(Reason reason, String userId, String channelId) =>
      placesCountingIn(Place.channel(channelId))
          .where(
            (place) => reason.roleIds.any(
              (roleId) => placeRoles.contains(
                PlaceRole(place, userId: userId, roleId: roleId),
              ),
            ),
          )
          .firstOrNull;

  /// Someone's rank for anything done in [place].
  int rankIn(Place place, String userId) => [
    rankOf(userId),
    for (final role in rolesOnlyIn(place, userId)) role.position,
  ].reduce(max);

  /// Whether the person ranks above [subject] for anything done in [place]. For a group and a
  /// person, that takes it in each group and channel that follows the group too.
  bool outranksIn(Place place, Subject subject) {
    if (!subject.isPerson) {
      final role = roleOf(subject.id);
      return role != null && role.position < rankIn(place, account.id);
    }
    if (subject.id == account.id) return false;
    return [
      place,
      if (place.isGroup) ...[
        for (final group in server?.groupsIn(place.id) ?? const <Group>[])
          if (group.followsParent) Place.group(group.id),
        for (final (channel, follows) in channelsUnder(place.id))
          if (follows) Place.channel(channel.id),
      ],
    ].every((one) => rankIn(one, subject.id) < rankIn(one, account.id));
  }

  /// Whether nothing that a role says keeps the person from anything.
  bool get _isUnrestricted =>
      isOwner || (server?.permissions.contains('administrator') ?? false);

  /// The roles that someone has, with those held only in [place] and the one of everyone.
  List<Role> _allRolesOf(String userId, Place? place) => [
    ...rolesOf(userId),
    if (place != null) ...rolesOnlyIn(place, userId),
    for (final role in server?.roles ?? const <Role>[])
      if (role.isEveryone) role,
  ];

  /// What the person has only from roles that say not to give it to others.
  Set<String> _keptIn(Place? place) {
    if (_isUnrestricted) return const {};
    final kept = <String>{}, free = <String>{};
    for (final role in _allRolesOf(account.id, place)) {
      kept.addAll(role.ownOnly);
      free.addAll(role.permissions.difference(role.ownOnly));
    }
    return kept.difference(free);
  }

  /// What the person may give to others in the whole server.
  Set<String> get giveable =>
      (server?.permissions ?? const {}).difference(_keptIn(null));

  /// What the person may give to others in [place].
  Set<String> giveableIn(Place place) =>
      heldIn(place).difference(_keptIn(place));

  /// Why the person can't give [permission], in the server or in [place].
  String notGiveable(String permission, [Place? place]) =>
      (place == null ? server!.permissions : heldIn(place)).contains(permission)
      ? 'You may not give this to others'
      : 'You cannot give this, because you do not have it';

  /// Whether the roles of [userId] let the person do [act] to them. With [place], also those
  /// held only there. Says nothing about ranks and permissions.
  bool mayAct(Act act, String userId, {Place? place}) {
    if (_isUnrestricted) return true;
    final mine = {for (final role in _allRolesOf(account.id, place)) role.id};
    return _allRolesOf(userId, place).every((role) {
      final by = role.protection?[act];
      return by == null || by.any(mine.contains);
    });
  }

  /// The roles in [by] in a sentence, as those whose people may do something.
  String actorsText(Set<String> by) =>
      by.isEmpty ? 'the owner and administrators' : listed(by.map(roleName));

  /// Whether the person may give [role] only because a role of theirs is named for it.
  bool _isNamedFor(Role role, Place? place) {
    final mine = _allRolesOf(account.id, place);
    return !(server?.onlyReads ?? false) &&
        mine.any((one) => role.givers.contains(one.id)) &&
        !mine.any((one) => one.never?.contains('give_roles') ?? false);
  }

  /// Whether to offer giving [role] to [userId], or to someone who is not known yet. The server
  /// also asks for what the role allows.
  bool mayGive(Role role, [String? userId]) =>
      !role.isEveryone &&
      outranks(Subject.role(role.id)) &&
      ((server?.permissions.contains('give_roles') ?? false) ||
          userId != account.id && _isNamedFor(role, null));

  /// Whether to offer taking [role] from [userId].
  bool mayTake(Role role, String userId) =>
      mayGive(role, userId) &&
      (server!.permissions.contains('give_roles') ||
          outranks(Subject.person(userId)));

  /// Whether there is any role that they may give or take from [userId].
  bool mayChangeRolesOf(String userId) =>
      server?.roles.any((role) => mayGive(role, userId)) ?? false;

  /// Whether the person may give [role] to someone in [place] only, or to [userId]. The server
  /// also asks for what the role always allows.
  bool mayGiveIn(Place place, Role role, [String? userId]) {
    final may = giveableIn(place);
    return (server?.knowsPlaceRoles ?? false) &&
        !role.isEveryone &&
        outranksIn(place, Subject.role(role.id)) &&
        may.containsAll(forPlaces(role.permissions)) &&
        may.containsAll(forPlaces(role.never ?? const {})) &&
        (heldIn(place).contains('give_roles') ||
            userId != account.id && _isNamedFor(role, place));
  }

  /// Whether the person may take away a role that someone holds in one place only.
  bool mayTakeIn(PlaceRole held) => switch (roleOf(held.roleId)) {
    null => false,
    final role =>
      mayGiveIn(held.place, role, held.userId) &&
          (heldIn(held.place).contains('give_roles') ||
              outranksIn(held.place, Subject.person(held.userId))),
  };

  /// Whether there is any role that they may give in [place] only, to [userId] if that is set.
  bool mayGiveSomeIn(Place place, [String? userId]) =>
      server?.roles.any((role) => mayGiveIn(place, role, userId)) ?? false;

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

  /// Whether someone may say if people can ask the AI in [channel].
  bool mayAllowAi(Channel channel) =>
      triesLater &&
      server?.ai != null &&
      channel.kind == ChannelKind.text &&
      channel.temporary == null &&
      (server?.permissions.contains('manage_server') ?? false);

  /// Whether someone may change the channel itself, apart from its place and who can do what.
  bool mayEdit(Channel channel) =>
      channel.temporary == null &&
      (channel.may('manage_channels') ||
          maySlow(channel) ||
          mayAllowAi(channel) ||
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
  Iterable<PermissionGroup> get permissionRows =>
      _rows.where((row) => triesLater || row.parts.first.name != giveBadges);

  Iterable<PermissionGroup> get _rows {
    final server = this.server;
    final held = server?.permissions ?? const {};
    final all =
        permissionGroups(
          hasParts: server?.hasPermissionParts ?? false,
          hasPlaceRoles: server?.knowsPlaceRoles ?? false,
        ).thatAre(
          (permission) => switch (permission.name) {
            'use_camera' => showsCameras,
            'invite_guests' => triesLater,
            makeEvents || restartGameServers => triesLater,
            editShelf => triesLater && (server?.hasShelf ?? false),
            'save_copies' => triesLater && (server?.hasCopies ?? false),
            // Without the screens for it, it would do nothing.
            handleReports => triesNext,
            letInMembers => triesNext && server?.newcomerChecks != null,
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
    for (final row in _rows) ...row.wordsFor(names, isHere: isHere),
  ];

  /// The same in a sentence, also when some of it is unknown to this version of the app.
  String changeWords(Set<String> names) => listed([
    for (final words in wordsFor(names, isHere: true)) words.toLowerCase(),
    if (!knownPermissions.containsAll(names))
      'something that this version of the app cannot name',
  ]);
}
