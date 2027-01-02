import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../call/voice_sound.dart';
import '../theme/theme_file.dart';
import 'protection.dart';
import 'role_says.dart';

/// How much someone may do, by the server's name for it. Those that this version of the app
/// does not know stay in it.
Map<String, int> limitsIn(Object? json) => {
  for (final MapEntry(:key, :value) in (json as Json? ?? const {}).entries)
    key: value as int,
};

/// Permissions stay the names that the server uses, so that one this version of
/// the app does not know survives a change to the others.
Set<String> permissionsIn(Object? json) => {
  for (final name in json as List) name as String,
};

Set<String> _idsIn(Object? json) => {
  for (final id in json as List) id as String,
};

@immutable
class Role {
  const Role({
    required this.id,
    required this.name,
    required this.position,
    this.permissions = const {},
    this.always = const {},
    this.never,
    this.color,
    this.isHiddenInList,
    this.limits = const {},
    this.ownOnly = const {},
    this.givers = const {},
    this.protection,
  });

  Role.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      position = json['position'] as int,
      permissions = permissionsIn(json['permissions']),
      always = permissionsIn(json['always'] ?? const []),
      never = switch (json['never']) {
        null => null,
        final names => permissionsIn(names),
      },
      color = switch (json['color']) {
        final String code => readColour(code),
        _ => null,
      },
      isHiddenInList = json['hidden_in_list'] as bool?,
      limits = limitsIn(json['limits']),
      ownOnly = permissionsIn(json['own_only'] ?? const []),
      givers = _idsIn(json['givers'] ?? const []),
      protection = switch (json['protection']) {
        final Json acts => protectionIn(acts),
        _ => null,
      };

  final String id;
  final String name;

  /// A higher one outranks a lower one. 0 is the role that everyone has.
  final int position;

  /// Everything it allows, also what it always allows.
  final Set<String> permissions;

  /// What no channel can deny.
  final Set<String> always;

  /// What its people may not do, whatever else allows it. Null on an older server, where a
  /// role can say neither always nor never.
  final Set<String>? never;

  /// The colour that names have, as it was picked. `Palette` makes it readable.
  final Color? color;

  /// Whether the people list puts nobody under it. Null on a server that is too old for that.
  final bool? isHiddenInList;

  /// The most that it lets its people do. Only those that are set.
  final Map<String, int> limits;

  /// Those of [permissions] that its people may not give to others.
  final Set<String> ownOnly;

  /// The roles whose people may give this one, whatever else they may do.
  final Set<String> givers;

  /// For each act, the roles whose people may do it to the people of this one. Everyone who
  /// ranks above may do those that are missing. Null on an older server, which knows nothing
  /// of this, [givers] and [ownOnly].
  final Map<Act, Set<String>>? protection;

  bool get isEveryone => position == 0;

  RoleSays says(String permission) => always.contains(permission)
      ? RoleSays.always
      : permissions.contains(permission)
      ? RoleSays.allow
      : never?.contains(permission) ?? false
      ? RoleSays.never
      : RoleSays.notSet;
}

/// A role to offer as a starting point.
@immutable
class ReadyMadeRole {
  const ReadyMadeRole(this.name, this.permissions);

  ReadyMadeRole.fromJson(Json json)
    : name = json['name'] as String,
      permissions = permissionsIn(json['permissions']);

  final String name;
  final Set<String> permissions;
}

/// A role or one person.
@immutable
class Subject {
  const Subject.role(this.id) : isPerson = false;
  const Subject.person(this.id) : isPerson = true;

  final String id;
  final bool isPerson;

  @override
  bool operator ==(Object other) =>
      other is Subject && other.id == id && other.isPerson == isPerson;

  @override
  int get hashCode => Object.hash(id, isPerson);
}

/// Something that can be put elsewhere in the list of channels.
sealed class Movable {
  String get id;
}

@immutable
class SpacerPlace implements Movable {
  const SpacerPlace(this.id);

  @override
  final String id;

  @override
  bool operator ==(Object other) => other is SpacerPlace && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// A channel or a channel group.
@immutable
class Place implements Movable {
  const Place.channel(this.id) : isGroup = false;
  const Place.group(this.id) : isGroup = true;

  @override
  final String id;
  final bool isGroup;

  @override
  bool operator ==(Object other) =>
      other is Place && other.id == id && other.isGroup == isGroup;

  @override
  int get hashCode => Object.hash(id, isGroup);
}

/// A role that someone holds in one channel or group only.
@immutable
class PlaceRole {
  const PlaceRole(this.place, {required this.userId, required this.roleId});

  PlaceRole.fromJson(Json json)
    : place = switch (json['group_id']) {
        final String groupId => Place.group(groupId),
        _ => Place.channel(json['channel_id'] as String),
      },
      userId = json['user_id'] as String,
      roleId = json['role_id'] as String;

  final Place place;
  final String userId;
  final String roleId;

  @override
  bool operator ==(Object other) =>
      other is PlaceRole &&
      other.place == place &&
      other.userId == userId &&
      other.roleId == roleId;

  @override
  int get hashCode => Object.hash(place, userId, roleId);
}

/// What a role or person is allowed or denied in one place. Anything in neither
/// set is not set there.
@immutable
class PermissionOverride {
  const PermissionOverride(
    this.subject, {
    this.allow = const {},
    this.deny = const {},
  });

  PermissionOverride.fromJson(Json json)
    : subject = switch (json['role_id']) {
        final String roleId => Subject.role(roleId),
        _ => Subject.person(json['user_id'] as String),
      },
      allow = permissionsIn(json['allow']),
      deny = permissionsIn(json['deny']);

  final Subject subject;
  final Set<String> allow;
  final Set<String> deny;

  bool get isEmpty => allow.isEmpty && deny.isEmpty;

  Setting operator [](String permission) => allow.contains(permission)
      ? Setting.allow
      : deny.contains(permission)
      ? Setting.deny
      : Setting.notSet;

  /// This with [changes] made to it.
  PermissionOverride withChanges(Map<String, Setting> changes) {
    Set<String> among(Set<String> old, Setting setting) => {
      for (final name in old)
        if (!changes.containsKey(name)) name,
      for (final MapEntry(:key, :value) in changes.entries)
        if (value == setting) key,
    };
    return PermissionOverride(
      subject,
      allow: among(allow, Setting.allow),
      deny: among(deny, Setting.deny),
    );
  }

  Json toJson() => {
    (subject.isPerson ? 'user_id' : 'role_id'): subject.id,
    'allow': [...allow],
    'deny': [...deny],
  };
}

enum Setting { deny, notSet, allow }

/// What a change would do, from a trial run on the server.
class Effect {
  const Effect({
    this.channels = const [],
    this.unchangedChannels = const [],
    this.people = const [],
    this.hasMorePeople = false,
    required this.check,
    this.seen,
  });

  Effect.fromJson(Json json)
    : channels = [for (final id in json['channels'] as List) id as String],
      unchangedChannels = [
        for (final id in json['unchanged_channels'] as List) id as String,
      ],
      people = listOf(json['people'], AffectedPerson.fromJson),
      hasMorePeople = json['more_people'] as bool,
      check = json['check'] as String,
      seen = Compared.maybe(json['seen']);

  final List<String> channels;

  /// In the same group, with permissions of their own.
  final List<String> unchangedChannels;
  final List<AffectedPerson> people;
  final bool hasMorePeople;

  /// Stands for this result, so that nothing else gets saved.
  final String check;

  /// What the roles that the trial was asked about see. Null if it was asked about none.
  final Compared? seen;
}

class AffectedPerson {
  const AffectedPerson(
    this.userId, {
    this.gained = const {},
    this.lost = const {},
  });

  AffectedPerson.fromJson(Json json)
    : userId = json['user_id'] as String,
      gained = permissionsIn(json['gained']),
      lost = permissionsIn(json['lost']);

  final String userId;
  final Set<String> gained;
  final Set<String> lost;
}

/// What a change to a role would do, from a trial run on the server, in the server as a whole
/// and in the channels that the person asking can see.
class RoleEffect {
  const RoleEffect({
    this.openedChannels = const [],
    this.people = const [],
    this.hasMorePeople = false,
    this.handedOut = const {},
    this.handedOutBy = const [],
    this.stopped = const {},
    this.seen,
  });

  RoleEffect.fromJson(Json json)
    : openedChannels = [
        for (final id in json['opened_channels'] as List) id as String,
      ],
      people = listOf(json['people'], AffectedPerson.fromJson),
      hasMorePeople = json['more_people'] as bool,
      handedOut = permissionsIn(json['handed_out'] ?? const []),
      handedOutBy = [..._idsIn(json['handed_out_by'] ?? const [])],
      stopped = {
        for (final act in Act.values)
          if ((json['protection'] as Json?)?[act.id]
              case {'stopped': final List<Object?> people}
              when people.isNotEmpty)
            act: [..._idsIn(people)],
      },
      seen = Compared.maybe(json['seen']);

  /// Those that someone could not see before.
  final List<String> openedChannels;
  final List<AffectedPerson> people;
  final bool hasMorePeople;

  /// What the people of the roles in [handedOutBy] could not give with this role before.
  final Set<String> handedOut;
  final List<String> handedOutBy;

  /// Who may no longer do something to the people of this role.
  final Map<Act, List<String>> stopped;

  /// As in [Effect].
  final Compared? seen;
}

/// What a role says, all together.
class RoleRules {
  const RoleRules({
    this.permissions = const {},
    this.always = const {},
    this.never = const {},
    this.ownOnly,
    this.givers,
    this.protection = const {},
  });

  final Set<String> permissions;
  final Set<String> always;
  final Set<String> never;

  /// Null to leave them as they are, like on a server that doesn't know them.
  final Set<String>? ownOnly;
  final Set<String>? givers;

  /// Only the acts to change. Null stands for everyone who ranks above.
  final Map<Act, Set<String>?> protection;
}

/// Why someone can or cannot do one thing in a channel.
class Reason {
  const Reason({
    required this.permission,
    required this.isAllowed,
    required this.decidedBy,
    this.roleIds = const [],
    this.mayGive = true,
  });

  Reason.fromJson(Json json)
    : permission = json['permission'] as String,
      isAllowed = json['allowed'] as bool,
      decidedBy = json['decided_by'] as String,
      roleIds = [for (final id in json['role_ids'] as List) id as String],
      mayGive = json['may_give'] as bool? ?? true;

  final String permission;
  final bool isAllowed;
  final String decidedBy;
  final List<String> roleIds;

  /// Whether their roles let them give it to others there.
  final bool mayGive;
}

/// The most that one person may do of something, and the roles that say so.
class LimitReason {
  const LimitReason({required this.limit, this.most, this.roleIds = const []});

  LimitReason.fromJson(Json json)
    : limit = json['limit'] as String,
      most = json['most'] as int?,
      roleIds = [for (final id in json['role_ids'] as List) id as String];

  final String limit;

  /// Null when only the server's own limit counts.
  final int? most;
  final List<String> roleIds;
}

/// What one person can do in a channel.
class Reasons {
  const Reasons(
    this.all, {
    this.groupId,
    this.limits = const [],
    this.handsOut = const {},
    this.protectedBy = const {},
  });

  Reasons.fromJson(Json json)
    : groupId = json['group_id'] as String?,
      all = listOf(json['permissions'], Reason.fromJson),
      limits = listOf(json['limits'] ?? const [], LimitReason.fromJson),
      handsOut = _idsIn(json['hands_out'] ?? const []),
      protectedBy = {
        for (final one in json['protected_by'] as List? ?? const [])
          (one as Json)['role_id'] as String: protectionIn(
            one['protection'] as Json,
          ),
      };

  /// Set when the channel follows this group.
  final String? groupId;
  final List<Reason> all;

  /// The same in every channel. Empty on an older server.
  final List<LimitReason> limits;

  /// The roles that they may give because a role of theirs is named for it.
  final Set<String> handsOut;

  /// Their roles that say who may act on them, with the roles that each names.
  final Map<String, Map<Act, Set<String>>> protectedBy;
}

/// What a role or person can see and do.
class Preview {
  const Preview({
    this.permissions = const {},
    this.channels = const {},
    this.limits = const {},
    this.ownOnly = const {},
    this.handsOut = const {},
  });

  Preview.fromJson(Json json)
    : permissions = permissionsIn(json['permissions']),
      channels = {
        for (final channel in json['channels'] as List)
          (channel as Json)['id'] as String: permissionsIn(
            channel['permissions'],
          ),
      },
      limits = limitsIn(json['limits']),
      ownOnly = permissionsIn(json['own_only'] ?? const []),
      handsOut = _idsIn(json['hands_out'] ?? const []);

  /// In the server as a whole.
  final Set<String> permissions;

  /// The channels they can see that the viewer can see too, and what they may do
  /// in each.
  final Map<String, Set<String>> channels;
  final Map<String, int> limits;

  /// Those of [permissions] that they may not give to others.
  final Set<String> ownOnly;

  /// The roles that they may give because a role of theirs is named for it.
  final Set<String> handsOut;

  /// Whether they see the same channels and may do the same as in [other].
  bool isSameAs(Preview other) =>
      setEquals(permissions, other.permissions) &&
      channels.length == other.channels.length &&
      channels.entries.every(
        (channel) => setEquals(channel.value, other.channels[channel.key]),
      );
}

/// What someone with some roles sees before a change and after it.
class Compared {
  const Compared({required this.before, required this.after});

  /// Without a change.
  const Compared.unchanged(Preview now) : before = now, after = now;

  static Compared? maybe(Object? json) => switch (json) {
    {'before': final Json before, 'after': final Json after} => Compared(
      before: Preview.fromJson(before),
      after: Preview.fromJson(after),
    ),
    _ => null,
  };

  final Preview before;
  final Preview after;

  bool isSameAs(Compared other) =>
      before.isSameAs(other.before) && after.isSameAs(other.after);
}

/// A new spacer, or an edit to one. What is left out stays as it is.
class SpacerChange {
  const SpacerChange({
    this.style,
    this.kind,
    this.text,
    this.align,
    this.group,
    this.after,
  });

  final SpacerStyle? style;
  final ChannelKind? kind;
  final String? text;
  final SpacerAlign? align;

  /// The group to put it in, with no id for none.
  final ({String? id})? group;

  /// The channel or spacer to put it right after, with no id for the first place.
  final ({String? id})? after;

  Json toJson() => {
    'style': ?style?.name,
    'kind': ?kind?.name,
    'text': ?text,
    'align': ?align?.name,
    if (group case final group?) 'group_id': group.id,
    if (after case final after?) 'after': after.id,
  };
}

/// An edit to a channel. What is left out stays as it is.
class ChannelChange {
  const ChannelChange({
    this.name,
    this.topic,
    this.emoji,
    this.color,
    this.followsGroup,
    this.after,
    this.sound,
    this.slowModeSeconds,
    this.isFormOnly,
    this.allowsVisitors,
  }) : isMove = false,
       groupId = null;

  /// Puts the channel in another group, or in none. It comes last there, unless [after]
  /// says otherwise.
  const ChannelChange.move(this.groupId, {this.followsGroup, this.after})
    : isMove = true,
      name = null,
      emoji = null,
      color = null,
      topic = null,
      allowsVisitors = null,
      sound = null,
      slowModeSeconds = null,
      isFormOnly = null;

  final String? name;
  final String? topic;

  /// Its emoji, with nothing in it for none.
  final ({String? text})? emoji;

  /// The color of its icon, with nothing in it for none.
  final ({Color? value})? color;
  final bool? followsGroup;
  final VoiceSound? sound;

  /// 0 turns slow mode off.
  final int? slowModeSeconds;

  /// Whether new messages need a form of the channel.
  final bool? isFormOnly;

  /// Whether people in the call can let in someone who may not join it.
  final bool? allowsVisitors;

  /// Whether the channel drops its own permissions for those of its group.
  bool get isFollowing => followsGroup ?? false;

  final bool isMove;
  final String? groupId;

  /// The channel or spacer to put it right after, with no id for the first place.
  final ({String? id})? after;

  Json toJson() => {
    'name': ?name,
    'topic': ?topic,
    if (emoji case final emoji?) 'emoji': emoji.text,
    if (color case final color?)
      'color': switch (color.value) {
        final color? => writeColour(color),
        null => null,
      },
    if (isMove) 'group_id': groupId,
    if (after case final after?) 'after': after.id,
    'follows_group': ?followsGroup,
    'sound': ?sound?.toJson(),
    'slow_mode_seconds': ?slowModeSeconds,
    'form_only': ?isFormOnly,
    'allows_visitors': ?allowsVisitors,
  };
}

/// Where a group goes, and whether it has permissions of its own. What is left out stays as it
/// is.
class GroupChange {
  const GroupChange({this.parent, this.after, this.followsParent});

  /// The group to put it in, with no id for none. It comes last there, unless [after] says
  /// otherwise.
  final ({String? id})? parent;

  /// The group in the same place to put it right after, with no id for the first place.
  final ({String? id})? after;

  /// Whether it drops its own permissions for those of the group around it.
  final bool? followsParent;

  Json toJson() => {
    if (parent case final parent?) 'parent_id': parent.id,
    if (after case final after?) 'after': after.id,
    'follows_parent': ?followsParent,
  };
}

/// Someone who can only read until a set time.
class Timeout {
  const Timeout({
    required this.userId,
    required this.until,
    this.givenBy,
    this.reason = '',
  });

  Timeout.fromJson(Json json)
    : userId = json['user_id'] as String,
      until = _time(json['until']),
      givenBy = json['given_by'] as String?,
      reason = json['reason'] as String;

  final String userId;
  final DateTime until;
  final String? givenBy;
  final String reason;
}

DateTime _time(Object? json) => DateTime.parse(json as String).toLocal();

/// Someone who is muted in, or was taken out of, the calls in one channel.
class CallLimit {
  const CallLimit(
    this.userId, {
    required this.isTakenOut,
    this.isCameraStopped = false,
    this.setBy,
  });

  CallLimit.fromJson(Json json)
    : userId = json['user_id'] as String,
      isTakenOut = json['kind'] == 'removed',
      isCameraStopped = json['kind'] == 'camera_stopped',
      setBy = json['set_by'] as String?;

  final String userId;

  final bool isTakenOut;

  /// Whether only their camera is stopped. Without this and [isTakenOut], they are muted.
  final bool isCameraStopped;
  final String? setBy;
}

class Ban {
  const Ban({
    required this.userId,
    required this.username,
    required this.createdAt,
    this.reason = '',
    this.bannedBy,
    this.until,
  });

  Ban.fromJson(Json json)
    : userId = json['user_id'] as String,
      username = json['username'] as String,
      createdAt = _time(json['created_at']),
      reason = json['reason'] as String,
      bannedBy = json['banned_by'] as String?,
      until = json['until'] == null ? null : _time(json['until']);

  final String userId;
  final String username;
  final DateTime createdAt;
  final String reason;
  final String? bannedBy;

  /// When it ends by itself, or null if it doesn't.
  final DateTime? until;
}

class Invite {
  const Invite({
    required this.id,
    required this.code,
    required this.expiresAt,
    required this.maxUses,
    this.uses = 0,
    this.roleId,
    this.createdBy,
  });

  Invite.fromJson(Json json)
    : id = json['id'] as String,
      code = json['code'] as String?,
      expiresAt = _time(json['expires_at']),
      maxUses = json['max_uses'] as int,
      uses = json['uses'] as int,
      roleId = json['role_id'] as String?,
      createdBy = json['created_by'] as String?;

  final String id;

  /// Null when it gives a role that the person could not give.
  final String? code;
  final DateTime expiresAt;
  final int maxUses;
  final int uses;
  final String? roleId;
  final String? createdBy;

  /// Whether someone can still join with it.
  bool get isUsable => uses < maxUses && expiresAt.isAfter(DateTime.now());
}

/// Something that someone did, from the server's log.
class LogEntry {
  const LogEntry({
    required this.id,
    required this.createdAt,
    required this.action,
    this.actorId,
    this.isByServer,
    this.userId,
    this.roleId,
    this.channelId,
    this.groupId,
    this.roleName,
    this.placeName,
    this.actor,
    this.user,
    this.details = const {},
  });

  LogEntry.fromJson(Json json, [Map<String, LogPerson> people = const {}])
    : id = json['id'] as String,
      createdAt = _time(json['created_at']),
      action = json['action'] as String,
      actorId = json['actor_id'] as String?,
      isByServer = json['by_server'] as bool?,
      userId = json['user_id'] as String?,
      roleId = json['role_id'] as String?,
      channelId = json['channel_id'] as String?,
      groupId = json['group_id'] as String?,
      roleName = json['role_name'] as String?,
      placeName = json['place_name'] as String?,
      actor = people[json['actor_id']],
      user = people[json['user_id']],
      details = json['details'] as Json;

  final String id;
  final DateTime createdAt;
  final String action;
  final String? actorId;

  /// Tells apart, without an [actorId], what the server did by itself from what
  /// was done by someone who has deleted their account. Older servers leave it
  /// out.
  final bool? isByServer;
  final String? userId;
  final String? roleId;
  final String? channelId;
  final String? groupId;

  /// What the role, and the channel or group, were called at that moment. Older servers and
  /// older entries leave them out.
  final String? roleName;
  final String? placeName;

  /// Who these are now, also when they left the server.
  final LogPerson? actor;
  final LogPerson? user;

  /// Differs for each action, and may hold more than this app knows.
  final Json details;
}

class LogPerson {
  const LogPerson({
    required this.id,
    required this.username,
    required this.displayName,
  });

  LogPerson.fromJson(Json json)
    : id = json['id'] as String,
      username = json['username'] as String,
      displayName = json['display_name'] as String;

  final String id;
  final String username;
  final String displayName;
}

class LogPage {
  const LogPage(
    this.entries, {
    this.hasMore = false,
    this.canFilterByPlaceAndTime = true,
  });

  factory LogPage.fromJson(Json json) {
    final people = {
      if (json['people'] case final people?)
        for (final person in listOf(people, LogPerson.fromJson))
          person.id: person,
    };
    return LogPage(
      listOf(json['entries'], (entry) => LogEntry.fromJson(entry, people)),
      hasMore: json['has_more'] as bool,
      canFilterByPlaceAndTime: json['people'] != null,
    );
  }

  /// The newest first.
  final List<LogEntry> entries;
  final bool hasMore;

  /// Older servers ignore these filters and say nothing about people.
  final bool canFilterByPlaceAndTime;
}
