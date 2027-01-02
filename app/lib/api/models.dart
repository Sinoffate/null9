import 'dart:math';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../ai/models.dart';
import '../call/voice_sound.dart';
import '../celebrations/celebration.dart';
import '../free_times/free_times.dart';
import '../game_votes/game_vote.dart';
import '../forms/channel_form.dart';
import '../incidents/incident.dart';
import '../game_news/game_news.dart';
import '../permissions/models.dart';
import '../permissions/names.dart';
import '../requests/seerr_address.dart';
import '../status/person_status.dart';
import '../tabletop/dice.dart';
import '../theme/theme_file.dart';

/// What the Null9 server sends. See `docs/server-api.md`.
typedef Json = Map<String, Object?>;

List<T> listOf<T>(Object? json, T Function(Json) read) => [
  for (final item in json as List) read(item as Json),
];

@immutable
class Account {
  const Account({
    required this.id,
    required this.username,
    required this.displayName,
    this.isAdmin = false,
    this.about = '',
    this.picture,
    this.joinSound,
    this.hasJoinSounds = true,
    this.status = const PersonStatus(),
    this.hasStatuses = true,
    this.nameEffect,
    this.frame,
    this.banner,
    this.hasLooks = true,
    this.sharesGames = false,
    this.knowsMovingIn = true,
    this.movesInTogether = true,
    this.knowsReadyMade = true,
  });

  Account.fromJson(Json json)
    : id = json['id'] as String,
      username = json['username'] as String,
      displayName = json['display_name'] as String,
      isAdmin = json['is_admin'] as bool,
      about = json['about'] as String?,
      picture = json['picture'] as String?,
      joinSound = json['join_sound'] as String?,
      hasJoinSounds = json.containsKey('join_sound'),
      status = _statusIn(json),
      hasStatuses = json.containsKey('status'),
      nameEffect = json['name_effect'] as String?,
      frame = json['frame'] as String?,
      banner = json['banner'] as String?,
      hasLooks = json.containsKey('name_effect'),
      sharesGames = json['shares_games'] as bool?,
      knowsMovingIn = json['moves_in'] == true,
      movesInTogether = json['moves_in_inner_groups'] == true,
      knowsReadyMade = json['moves_in_ready_made'] == true;

  final String id;
  final String username;
  final String displayName;

  /// May create servers.
  final bool isAdmin;

  /// What the person says about themselves. Null from a server that is too old for it, and
  /// for pictures.
  final String? about;

  /// The id of their picture.
  final String? picture;

  /// The id of the sound that others hear when they join a call.
  final String? joinSound;

  /// False for a server that is too old for those.
  final bool hasJoinSounds;

  final PersonStatus status;

  /// False for a server that is too old for those.
  final bool hasStatuses;

  /// The words for the color of their name and the frame around their picture. They can be
  /// from a newer app, so ask `NameEffect.named` and `PictureFrame.named` what they mean.
  final String? nameEffect;
  final String? frame;

  /// The id of the wide picture at the top of their profile.
  final String? banner;

  /// False for a server that is too old for the three above.
  final bool hasLooks;

  /// Whether the person lets others compare their games. Null from a server that is too old
  /// for that.
  final bool? sharesGames;

  /// Whether the server takes what comes from an old one. False for one that is too old.
  final bool knowsMovingIn;

  /// Whether that can have groups in groups.
  final bool movesInTogether;

  /// Whether it takes the ready-made channels and roles of the app.
  final bool knowsReadyMade;

  Account withStatus(PersonStatus status) => Account(
    id: id,
    username: username,
    displayName: displayName,
    isAdmin: isAdmin,
    about: about,
    picture: picture,
    joinSound: joinSound,
    hasJoinSounds: hasJoinSounds,
    status: status,
    hasStatuses: hasStatuses,
    nameEffect: nameEffect,
    frame: frame,
    banner: banner,
    hasLooks: hasLooks,
    sharesGames: sharesGames,
    knowsMovingIn: knowsMovingIn,
    movesInTogether: movesInTogether,
    knowsReadyMade: knowsReadyMade,
  );
}

/// Null, or nothing from an older server, says that they set none.
PersonStatus _statusIn(Json json) => switch (json['status']) {
  final Json status => PersonStatus.fromJson(status),
  _ => const PersonStatus(),
};

/// What someone shows about themselves to people who share a server with them.
class Profile {
  const Profile({required this.username, required this.about});

  Profile.fromJson(Json json)
    : username = json['username'] as String,
      about = json['about'] as String;

  final String username;

  /// Their own words, so as untrusted as a message.
  final String about;
}

class SignedIn {
  const SignedIn(this.account, this.token);

  SignedIn.fromJson(Json json)
    : account = Account.fromJson(json['account'] as Json),
      token = json['token'] as String;

  final Account account;
  final String token;
}

@immutable
class ServerSummary {
  const ServerSummary({required this.id, required this.name, this.seq = 0});

  ServerSummary.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      seq = json['seq'] as int;

  final String id;
  final String name;

  /// The newest event when this was read.
  final int seq;
}

/// Where a server moves people who are away. Each person's own app does the moving.
@immutable
class Away {
  const Away({required this.channelId, required this.minutes});

  /// Apps wait at least this long whatever the server says. A server that sent less could
  /// see from the moves, almost at once, who is at their computer.
  static const leastMinutes = 5;

  Away.fromJson(Json json)
    : channelId = json['channel_id'] as String?,
      minutes = json['minutes'] as int;

  /// Null when the channel was deleted, which turned this off.
  final String? channelId;
  final int minutes;

  Json toJson() => {'channel_id': channelId, 'minutes': minutes};

  @override
  bool operator ==(Object other) =>
      other is Away && other.channelId == channelId && other.minutes == minutes;

  @override
  int get hashCode => Object.hash(channelId, minutes);
}

/// While it is on, a server takes nobody new, and perhaps leaves writing to moderators.
@immutable
class Lockdown {
  const Lockdown({
    required this.until,
    required this.isReadOnly,
    this.startedBy,
  });

  Lockdown.fromJson(Json json)
    : until = DateTime.parse(json['until'] as String).toLocal(),
      isReadOnly = json['read_only'] as bool,
      startedBy = json['started_by'] as String?;

  /// When it ends by itself.
  final DateTime until;

  /// Whether only moderators can write.
  final bool isReadOnly;

  /// Only known to people who may end it.
  final String? startedBy;
}

@immutable
class ServerDetails extends ServerSummary {
  const ServerDetails({
    required super.id,
    required super.name,
    super.seq,
    this.ownerId,
    this.timedOutUntil,
    this.maxFileBytes,
    this.permissions = const {},
    this.roles = const [],
    this.groups = const [],
    this.channels = const [],
    this.spacers = const [],
    this.unreadThreads = 0,
    this.mentionedThreads = 0,
    this.screenLimits = const ScreenLimits(),
    this.isRecordingAllowed = true,
    this.away,
    this.knowsAway = true,
    this.maxViewers,
    this.hasPins = false,
    this.hasSpoilers = false,
    this.hasCopies = false,
    this.hasPolls = false,
    this.hasFreeTimes = false,
    this.hasGameVotes = false,
    this.hasForms = false,
    this.hasInnerGroups = false,
    this.cameraLimits,
    this.hasTasks = false,
    this.hasSharedList = false,
    this.hasClearing = false,
    this.hasPermissionParts = false,
    this.hasTournaments = false,
    this.hasDecisions = false,
    this.hasIncidents = false,
    this.hasShelf = false,
    this.hasEvents = false,
    this.hasStreamPlans = false,
    this.hasGameNews = false,
    this.limits,
    this.seerrAddress,
    this.knowsSeerr = false,
    this.hasCounters = false,
    this.hasDice = false,
    this.hasBoards = false,
    this.hasLinkPreviews,
    this.hasStreamReactions = false,
    this.hasPredictions = false,
    this.hasVideos = false,
    this.temporaryRoleId,
    this.knowsPlaceRoles = false,
    this.lockdown,
    this.knowsLockdown = false,
    this.hasCelebrations = false,
    this.ai,
  });

  ServerDetails.fromJson(super.json)
    : ownerId = json['owner_id'] as String,
      timedOutUntil = switch (json['timed_out_until']) {
        final String time => DateTime.parse(time).toLocal(),
        _ => null,
      },
      maxFileBytes = json['max_file_bytes'] as int?,
      permissions = permissionsIn(json['permissions']),
      roles = listOf(json['roles'], Role.fromJson),
      groups = listOf(json['groups'], Group.fromJson),
      channels = listOf(json['channels'], Channel.fromJson),
      spacers = listOf(json['spacers'] ?? const [], ChannelSpacer.fromJson),
      unreadThreads = (json['threads'] as Json)['unread'] as int,
      mentionedThreads = (json['threads'] as Json)['mentioned'] as int,
      screenLimits = ScreenLimits.fromJson(json['screen_limits'] as Json),
      // An older server has no such choice.
      isRecordingAllowed = json['recording_allowed'] as bool? ?? true,
      away = switch (json['away']) {
        final Json away => Away.fromJson(away),
        _ => null,
      },
      knowsAway = json.containsKey('away'),
      maxViewers = json['max_viewers'] as int?,
      hasPins = json['has_pins'] as bool? ?? false,
      hasSpoilers = json['has_spoilers'] as bool? ?? false,
      hasCopies = json['has_copies'] as bool? ?? false,
      hasPolls = json['has_polls'] as bool? ?? false,
      hasFreeTimes = json['has_free_times'] as bool? ?? false,
      hasGameVotes = json['has_game_votes'] as bool? ?? false,
      hasForms = json['has_forms'] as bool? ?? false,
      hasInnerGroups = json['has_inner_groups'] as bool? ?? false,
      cameraLimits = switch (json['camera_limits']) {
        final Json limits => CameraLimits.fromJson(limits),
        _ => null,
      },
      hasTasks = json['has_tasks'] as bool? ?? false,
      hasSharedList = json['has_shared_list'] as bool? ?? false,
      hasClearing = json['has_clearing'] as bool? ?? false,
      hasPermissionParts = json['has_permission_parts'] as bool? ?? false,
      hasTournaments = json['has_tournaments'] as bool? ?? false,
      hasDecisions = json['has_decisions'] as bool? ?? false,
      hasIncidents = json['has_incidents'] as bool? ?? false,
      hasShelf = json['has_shelf'] as bool? ?? false,
      hasEvents = json['has_events'] as bool? ?? false,
      hasStreamPlans = json['has_stream_plans'] as bool? ?? false,
      hasGameNews = json['has_game_news'] as bool? ?? false,
      limits = json['limits'] == null ? null : limitsIn(json['limits']),
      seerrAddress = seerrAddressIn(json['seerr_address']),
      knowsSeerr = json.containsKey('seerr_address'),
      hasCounters = json['has_counters'] as bool? ?? false,
      hasDice = json['has_dice'] as bool? ?? false,
      hasBoards = json['has_boards'] as bool? ?? false,
      hasLinkPreviews = json['link_previews'] as bool?,
      hasStreamReactions = json['has_stream_reactions'] as bool? ?? false,
      hasPredictions = json['has_predictions'] as bool? ?? false,
      hasVideos = json['has_videos'] as bool? ?? false,
      temporaryRoleId = json['temporary_role_id'] as String?,
      knowsPlaceRoles = json.containsKey('temporary_role_id'),
      lockdown = switch (json['lockdown']) {
        final Json lockdown => Lockdown.fromJson(lockdown),
        _ => null,
      },
      knowsLockdown = json.containsKey('lockdown'),
      hasCelebrations = json['has_celebrations'] as bool? ?? false,
      ai = switch (json['ai']) {
        final Json ai => ServerAi.fromJson(ai),
        _ => null,
      },
      super.fromJson();

  final String? ownerId;

  /// When the person's own timeout ends, if they have one.
  final DateTime? timedOutUntil;

  /// The largest file that can be shared, or null if this server shares no files.
  final int? maxFileBytes;

  /// What the person may do in the server as a whole.
  final Set<String> permissions;

  /// The highest first.
  final List<Role> roles;

  /// In the order of the list, where each comes right before the groups in it.
  final List<Group> groups;

  /// The groups that lie in [parentId], or in no other group.
  Iterable<Group> groupsIn(String? parentId) =>
      groups.where((group) => group.parentId == parentId);
  final List<Channel> channels;

  /// Rows between the channels that nobody can open.
  final List<ChannelSpacer> spacers;

  /// The channels and spacers of one [kind] in a group, or outside every group, in order.
  List<ListRow> rowsOf(ChannelKind kind, String? groupId) {
    bool isHere(ListRow row) => row.kind == kind && row.groupId == groupId;
    final rows = <ListRow>[...spacers.where(isHere)];
    var at = 0;
    for (final channel in channels.where(isHere)) {
      while (at < rows.length && rows[at].position < channel.position) {
        at++;
      }
      rows.insert(at++, channel);
    }
    return rows;
  }

  /// The same without temporary channels, which take no part in the order and stay last.
  List<ListRow> lastingRowsOf(ChannelKind kind, String? groupId) => [
    for (final row in rowsOf(kind, groupId))
      if (row is! Channel || row.temporary == null) row,
  ];

  /// How many followed threads have unread replies, and unread mentions.
  final int unreadThreads;
  final int mentionedThreads;
  final ScreenLimits screenLimits;

  /// Whether the owner lets people record calls on their own devices.
  final bool isRecordingAllowed;

  /// Null when this is off, and for people who can't see the channel.
  final Away? away;

  /// Whether the server is new enough to have an away channel.
  final bool knowsAway;

  /// How many devices outside the call may watch one shared screen. Null if this server is
  /// too old for that.
  final int? maxViewers;

  /// Whether the server is new enough to pin messages.
  final bool hasPins;

  /// Whether the server is new enough to tell others that a picture is hidden.
  final bool hasSpoilers;

  /// Whether the server is new enough to tell a channel that someone saves a copy of it.
  final bool hasCopies;

  /// Whether messages here can have previews of their links. Null if this server is too old
  /// for them.
  final bool? hasLinkPreviews;

  /// Whether the server is new enough for polls.
  final bool hasPolls;

  /// Whether the server is new enough to ask when people are free.
  final bool hasFreeTimes;

  /// Whether people can vote on a game night.
  final bool hasGameVotes;

  /// Whether the server is new enough for forms.
  final bool hasForms;

  /// Whether the server is new enough for groups in groups.
  final bool hasInnerGroups;

  /// Null if this server is too old for cameras.
  final CameraLimits? cameraLimits;

  /// Whether the server is new enough for tasks.
  final bool hasTasks;

  /// Whether the server is new enough to list the files and links of a channel.
  final bool hasSharedList;

  /// Whether it shows what takes up space, and can clear old files. False on an older one.
  final bool hasClearing;

  /// Whether the server knows the parts of the broad permissions.
  final bool hasPermissionParts;

  /// Whether the server is new enough to post news of games.
  final bool hasGameNews;

  /// Whether the server is new enough to have tournaments.
  final bool hasTournaments;

  /// Whether messages can be marked as decided. An older server knows nothing of it.
  final bool hasDecisions;

  /// Whether the server can open channels for something that broke.
  final bool hasIncidents;

  /// Whether the server has a game shelf.
  final bool hasShelf;

  /// Whether people can plan events there.
  final bool hasEvents;

  /// Whether people can plan streams there.
  final bool hasStreamPlans;

  /// The most that the person's roles let them do. Null if this server is too old for that,
  /// and then its bans can't end either.
  final Map<String, int>? limits;

  /// What this person may send of their screen: the lower of what the server and their roles
  /// allow.
  ScreenLimits get myScreenLimits {
    int? lower(int? server, String name) => switch ((server, limits?[name])) {
      (final server?, final own?) => min(server, own),
      (final server, final own) => server ?? own,
    };
    return ScreenLimits(
      maxHeight: lower(screenLimits.maxHeight, 'share_height'),
      maxFps: lower(screenLimits.maxFps, 'share_fps'),
      maxKbps: lower(screenLimits.maxKbps, 'share_kbps'),
    );
  }

  /// Where members can ask for films and series. The app checked how it is written, and nobody
  /// can check who runs it.
  final String? seerrAddress;

  /// Whether the server is new enough to keep such an address.
  final bool knowsSeerr;

  /// Whether its channels can have a [Counter].
  final bool hasCounters;

  /// Whether the server is new enough to roll dice and keep a list of turns.
  final bool hasDice;

  /// Whether its voice channels can have whiteboards.
  final bool hasBoards;

  /// Whether the server passes on reactions to streams.
  final bool hasStreamReactions;

  /// Whether people can guess who wins, in calls and on streams.
  final bool hasPredictions;

  /// Whether people can watch videos together there.
  final bool hasVideos;

  /// The role that whoever makes a temporary channel holds in it, or null for none.
  final String? temporaryRoleId;

  /// Whether the server is new enough for roles that someone holds in one place only.
  final bool knowsPlaceRoles;

  /// The one that is on now.
  final Lockdown? lockdown;

  /// Whether the server is new enough to have lockdowns.
  final bool knowsLockdown;

  /// Whether people can have days celebrated.
  final bool hasCelebrations;

  /// Null if the host has connected none, or the server is too old for that.
  final ServerAi? ai;

  ServerDetails withChannels(List<Channel> channels) =>
      _with(permissions: permissions, groups: groups, channels: channels);

  /// This with what the person may do in the words of a server that knows the parts of the
  /// broad permissions, so that nothing else has to tell the two apart.
  ServerDetails get inParts => hasPermissionParts
      ? this
      : _with(
          permissions: withParts(permissions),
          groups: [
            for (final group in groups)
              Group(
                id: group.id,
                name: group.name,
                parentId: group.parentId,
                followsParent: group.followsParent,
                permissions: withParts(group.permissions),
              ),
          ],
          channels: [
            for (final channel in channels)
              channel._with(permissions: withParts(channel.permissions)),
          ],
        );

  ServerDetails _with({
    required Set<String> permissions,
    required List<Group> groups,
    required List<Channel> channels,
  }) => ServerDetails(
    id: id,
    name: name,
    seq: seq,
    ownerId: ownerId,
    timedOutUntil: timedOutUntil,
    maxFileBytes: maxFileBytes,
    permissions: permissions,
    roles: roles,
    groups: groups,
    channels: channels,
    spacers: spacers,
    unreadThreads: unreadThreads,
    mentionedThreads: mentionedThreads,
    screenLimits: screenLimits,
    isRecordingAllowed: isRecordingAllowed,
    away: away,
    knowsAway: knowsAway,
    maxViewers: maxViewers,
    hasPins: hasPins,
    hasSpoilers: hasSpoilers,
    hasCopies: hasCopies,
    hasPolls: hasPolls,
    hasFreeTimes: hasFreeTimes,
    hasGameVotes: hasGameVotes,
    hasForms: hasForms,
    hasInnerGroups: hasInnerGroups,
    cameraLimits: cameraLimits,
    seerrAddress: seerrAddress,
    knowsSeerr: knowsSeerr,
    hasLinkPreviews: hasLinkPreviews,
    hasStreamReactions: hasStreamReactions,
    hasPredictions: hasPredictions,
    hasVideos: hasVideos,
    hasTasks: hasTasks,
    temporaryRoleId: temporaryRoleId,
    knowsPlaceRoles: knowsPlaceRoles,
    hasCelebrations: hasCelebrations,
    ai: ai,
    hasSharedList: hasSharedList,
    hasClearing: hasClearing,
    hasPermissionParts: hasPermissionParts,
    hasCounters: hasCounters,
    hasTournaments: hasTournaments,
    hasDecisions: hasDecisions,
    hasIncidents: hasIncidents,
    hasShelf: hasShelf,
    hasEvents: hasEvents,
    hasStreamPlans: hasStreamPlans,
    hasGameNews: hasGameNews,
    limits: limits,
    lockdown: lockdown,
    knowsLockdown: knowsLockdown,
    hasDice: hasDice,
    hasBoards: hasBoards,
  );
}

/// The most a server lets people send when they share a screen. Null means no
/// limit.
@immutable
class ScreenLimits {
  const ScreenLimits({this.maxHeight, this.maxFps, this.maxKbps});

  ScreenLimits.fromJson(Json json)
    : maxHeight = json['max_height'] as int?,
      maxFps = json['max_fps'] as int?,
      maxKbps = json['max_kbps'] as int?;

  final int? maxHeight;
  final int? maxFps;
  final int? maxKbps;

  Json toJson() => {
    'max_height': maxHeight,
    'max_fps': maxFps,
    'max_kbps': maxKbps,
  };

  @override
  bool operator ==(Object other) =>
      other is ScreenLimits &&
      other.maxHeight == maxHeight &&
      other.maxFps == maxFps &&
      other.maxKbps == maxKbps;

  @override
  int get hashCode => Object.hash(maxHeight, maxFps, maxKbps);
}

/// What a server allows for the cameras in one call.
@immutable
class CameraLimits {
  const CameraLimits({required this.maxCameras, this.maxHeight});

  CameraLimits.fromJson(Json json)
    : maxCameras = json['max_cameras'] as int,
      maxHeight = json['max_height'] as int?;

  /// How many may be on in one call. None with 0.
  final int maxCameras;

  /// The most lines of a picture. Null means no limit.
  final int? maxHeight;

  Json toJson() => {'max_cameras': maxCameras, 'max_height': maxHeight};

  @override
  bool operator ==(Object other) =>
      other is CameraLimits &&
      other.maxCameras == maxCameras &&
      other.maxHeight == maxHeight;

  @override
  int get hashCode => Object.hash(maxCameras, maxHeight);
}

@immutable
class Group {
  const Group({
    required this.id,
    required this.name,
    this.parentId,
    this.followsParent = false,
    this.permissions = const {},
  });

  Group.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      // An older server has no groups in groups.
      parentId = json['parent_id'] as String?,
      followsParent = json['follows_parent'] as bool? ?? false,
      permissions = permissionsIn(json['permissions']);

  final String id;
  final String name;

  /// The group that this one lies in. That one lies in none itself.
  final String? parentId;

  /// Whether it has the permissions of that group instead of its own.
  final bool followsParent;

  /// What the person may do here, and in every channel that follows the group.
  final Set<String> permissions;
}

enum ChannelKind { text, voice }

/// What a channel has that goes away by itself, 5 minutes after the last person leaves.
@immutable
class Temporary {
  const Temporary({this.madeBy, this.maxPeople, this.splitFrom});

  Temporary.fromJson(Json json)
    : madeBy = json['made_by'] as String?,
      maxPeople = json['max_people'] as int?,
      splitFrom = json['split_from'] as String?;

  /// Null once they have deleted their account, and for the channel of a team.
  final String? madeBy;

  /// Null without a limit.
  final int? maxPeople;

  /// The channel that was split, if this belongs to one of its teams.
  final String? splitFrom;

  @override
  bool operator ==(Object other) =>
      other is Temporary &&
      other.madeBy == madeBy &&
      other.maxPeople == maxPeople &&
      other.splitFrom == splitFrom;

  @override
  int get hashCode => Object.hash(madeBy, maxPeople, splitFrom);

  @override
  String toString() => 'Temporary($madeBy, $maxPeople)';
}

/// Something in the list of channels, below a heading.
abstract interface class ListRow {
  String get id;
  ChannelKind get kind;
  String? get groupId;

  /// Its place among all channels and spacers that the person sees.
  int get position;
}

enum SpacerStyle { gap, line, heading }

enum SpacerAlign { left, center, right }

/// A row between channels that nobody can open.
@immutable
class ChannelSpacer implements ListRow {
  const ChannelSpacer({
    required this.id,
    required this.kind,
    required this.style,
    this.text = '',
    this.align = SpacerAlign.left,
    this.groupId,
    this.position = 0,
  });

  ChannelSpacer.fromJson(Json json)
    : id = json['id'] as String,
      kind = ChannelKind.values.byName(json['kind'] as String),
      style = SpacerStyle.values.byName(json['style'] as String),
      text = json['text'] as String,
      align = SpacerAlign.values.byName(json['align'] as String),
      groupId = json['group_id'] as String?,
      position = json['position'] as int;

  @override
  final String id;

  /// Whether it stands among the voice or the text channels.
  @override
  final ChannelKind kind;
  final SpacerStyle style;

  /// What a heading says. Empty for the others.
  final String text;
  final SpacerAlign align;

  /// People who cannot view this group do not get the spacer.
  @override
  final String? groupId;
  @override
  final int position;
}

@immutable
class Channel implements ListRow {
  const Channel({
    required this.id,
    required this.name,
    required this.kind,
    this.emoji,
    this.color,
    this.topic = '',
    this.groupId,
    this.position = 0,
    this.followsGroup = false,
    this.temporary,
    this.isMutedHere = false,
    this.isCameraStoppedHere = false,
    this.isTakenOut = false,
    this.readSeq = 0,
    int unread = 0,
    this.unreadEvents = 0,
    this.mentions = 0,
    this.sound = const VoiceSound(),
    this.slowModeSeconds,
    this.slowModeWait = 0,
    this.forms = const [],
    this.isFormOnly = false,
    this.incident,
    this.allowsVisitors,
    this.permissions = const {},
    this.ai,
  }) : unreadMessages = unread;

  Channel.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      kind = ChannelKind.values.byName(json['kind'] as String),
      emoji = json['emoji'] as String?,
      color = switch (json['color']) {
        final String code => readColour(code),
        _ => null,
      },
      topic = json['topic'] as String,
      groupId = json['group_id'] as String?,
      position = json['position'] as int? ?? 0,
      followsGroup = json['follows_group'] as bool,
      temporary = switch (json['temporary']) {
        final Json about => Temporary.fromJson(about),
        _ => null,
      },
      isMutedHere = json['muted'] as bool? ?? false,
      isCameraStoppedHere = json['camera_stopped'] as bool? ?? false,
      isTakenOut = json['removed'] as bool? ?? false,
      readSeq = json['read_seq'] as int,
      unreadMessages = json['unread'] as int,
      unreadEvents = 0,
      mentions = json['mentions'] as int,
      // Older servers have no choice of it.
      sound = switch (json['sound']) {
        final Json sound => VoiceSound.fromJson(sound),
        _ => const VoiceSound(),
      },
      slowModeSeconds = json['slow_mode_seconds'] as int?,
      slowModeWait = json['slow_mode_wait'] as int? ?? 0,
      forms = listOf(json['forms'] ?? const [], readFormTitle),
      isFormOnly = json['form_only'] as bool? ?? false,
      incident = switch (json['incident']) {
        final Json incident => Incident.fromJson(incident),
        _ => null,
      },
      allowsVisitors = json['allows_visitors'] as bool?,
      permissions = permissionsIn(json['permissions']),
      ai = switch (json['ai']) {
        final Json ai => ChannelAi.fromJson(ai),
        _ => null,
      };

  @override
  final String id;
  final String name;
  @override
  final ChannelKind kind;

  /// How it looks in the list, if someone chose that.
  final String? emoji;
  final Color? color;
  final String topic;
  @override
  final String? groupId;
  @override
  final int position;

  /// Whether it uses its group's permissions instead of its own.
  final bool followsGroup;

  /// Null for a channel that stays.
  final Temporary? temporary;

  /// Whether a moderator muted this person in calls here.
  final bool isMutedHere;

  /// Whether a moderator stopped this person's camera in calls here.
  final bool isCameraStoppedHere;

  /// Whether a moderator took this person out of the call here.
  final bool isTakenOut;
  final int readSeq;
  final int unreadMessages;

  /// The events posted here after [readSeq]. The session counts them.
  final int unreadEvents;
  final int mentions;

  int get unread => unreadMessages + unreadEvents;

  /// Only voice channels use it.
  final VoiceSound sound;

  /// How long each person waits between two messages, and 0 for not at all. Null if the
  /// server is too old for it.
  final int? slowModeSeconds;

  /// How many seconds this person still had to wait when the server said this.
  final int slowModeWait;

  /// The oldest first.
  final List<FormTitle> forms;

  /// Whether every new message needs one of [forms]. Replies in threads don't.
  final bool isFormOnly;

  /// What broke, if this is the text channel for it. It stays once that is over.
  final Incident? incident;

  /// Whether people in the call here can let in someone who knocks and may not join. Null on
  /// a server that knows no knocking.
  final bool? allowsVisitors;
  final Set<String> permissions;

  /// Null where the AI of the host is not allowed.
  final ChannelAi? ai;

  bool may(String permission) => permissions.contains(permission);

  Channel withRead({int? readSeq, int unread = 0, int mentions = 0}) =>
      _with(readSeq: readSeq, unread: unread, mentions: mentions);

  Channel withUnreadEvents(int count) => _with(unreadEvents: count);

  Channel withIncident(Incident incident) => _with(incident: incident);

  Channel _with({
    int? readSeq,
    int? unread,
    int? unreadEvents,
    int? mentions,
    Incident? incident,
    Set<String>? permissions,
  }) => Channel(
    id: id,
    name: name,
    kind: kind,
    emoji: emoji,
    color: color,
    topic: topic,
    groupId: groupId,
    position: position,
    followsGroup: followsGroup,
    temporary: temporary,
    isMutedHere: isMutedHere,
    isCameraStoppedHere: isCameraStoppedHere,
    isTakenOut: isTakenOut,
    readSeq: readSeq ?? this.readSeq,
    unread: unread ?? unreadMessages,
    unreadEvents: unreadEvents ?? this.unreadEvents,
    mentions: mentions ?? this.mentions,
    sound: sound,
    slowModeSeconds: slowModeSeconds,
    slowModeWait: slowModeWait,
    forms: forms,
    isFormOnly: isFormOnly,
    incident: incident ?? this.incident,
    allowsVisitors: allowsVisitors,
    permissions: permissions ?? this.permissions,
    ai: ai,
  );
}

/// What the server says about someone in a call.
@immutable
class Caller {
  const Caller({
    this.isMuted = false,
    this.isSelfMuted = false,
    this.isDeafened = false,
    this.isBeingRemoved = false,
    this.isSharing = false,
    this.isPriority = false,
    this.isRecording = false,
    this.hasCameraOn = false,
    this.isCameraStopped = false,
    this.watchGroups = const [],
    this.raisedHand,
    this.breakMinutes,
    this.letInBy,
    this.terminals = const [],
  });

  Caller.fromJson(Json json)
    : isMuted = json['muted'] as bool? ?? false,
      isSelfMuted = json['self_muted'] as bool? ?? false,
      isDeafened = json['deafened'] as bool? ?? false,
      isBeingRemoved = json['being_removed'] as bool? ?? false,
      isSharing = json['sharing_screen'] as bool? ?? false,
      // An older server has none.
      isPriority = json['priority'] as bool? ?? false,
      isRecording = json['recording'] as bool? ?? false,
      hasCameraOn = json['has_camera_on'] as bool? ?? false,
      isCameraStopped = json['camera_stopped'] as bool? ?? false,
      watchGroups = [
        for (final id in json['watch_groups'] as List? ?? const [])
          id as String,
      ],
      raisedHand = json['raised_hand'] as int?,
      breakMinutes = json['break_minutes'] as int?,
      letInBy = json['let_in_by'] as String?,
      terminals = [
        for (final id in json['terminals'] as List? ?? const []) id as String,
      ];

  /// By a moderator.
  final bool isMuted;

  /// By themselves, on every device that they are in the call with. Their app says so.
  final bool isSelfMuted;

  /// The same for hearing nothing of the call.
  final bool isDeafened;

  /// Whether someone who was taken out could still listen.
  final bool isBeingRemoved;

  /// Whether any of their devices is sharing a screen.
  final bool isSharing;

  /// Whether they turned on "priority speaker", and may.
  final bool isPriority;

  /// Whether any of their devices records the call, as its app says.
  final bool isRecording;

  /// Whether any of their devices sends a camera.
  final bool hasCameraOn;

  /// Whether a moderator stopped their camera here.
  final bool isCameraStopped;

  /// Names each of their shares that others can ask to watch.
  final List<String> watchGroups;

  /// The place of their hand among the raised ones, from 1. Null while it is down.
  final int? raisedHand;

  /// For how many full minutes they have been on a break. Null without one.
  final int? breakMinutes;

  /// Who let them in after a knock. Null for who is there without that.
  final String? letInBy;

  /// The same for terminals, which only those in the call can watch.
  final List<String> terminals;

  @override
  bool operator ==(Object other) =>
      other is Caller &&
      other.isMuted == isMuted &&
      other.isSelfMuted == isSelfMuted &&
      other.isDeafened == isDeafened &&
      other.isBeingRemoved == isBeingRemoved &&
      other.isSharing == isSharing &&
      other.isPriority == isPriority &&
      other.isRecording == isRecording &&
      other.hasCameraOn == hasCameraOn &&
      other.isCameraStopped == isCameraStopped &&
      other.raisedHand == raisedHand &&
      other.breakMinutes == breakMinutes &&
      other.letInBy == letInBy &&
      listEquals(other.watchGroups, watchGroups) &&
      listEquals(other.terminals, terminals);

  @override
  int get hashCode => Object.hash(
    isMuted,
    isSelfMuted,
    isDeafened,
    isBeingRemoved,
    isSharing,
    isPriority,
    isRecording,
    hasCameraOn,
    isCameraStopped,
    Object.hashAll(watchGroups),
    raisedHand,
    breakMinutes,
    letInBy,
    Object.hashAll(terminals),
  );

  @override
  String toString() =>
      'Caller($isMuted, $isSelfMuted, $isDeafened, $isBeingRemoved, $isSharing, '
      '$isPriority, $isRecording, $hasCameraOn, $isCameraStopped, $watchGroups, '
      '$raisedHand, $breakMinutes, $letInBy, $terminals)';
}

@immutable
class Member {
  const Member({
    required this.id,
    required this.username,
    required this.displayName,
    this.roleIds = const {},
    this.picture,
    this.joinSound,
    this.isJoinSoundOff = false,
    this.status = const PersonStatus(),
    this.nameEffect,
    this.frame,
    this.banner,
    this.isBannerOff = false,
  });

  Member.fromJson(Json json)
    : id = json['id'] as String,
      username = json['username'] as String,
      displayName = json['display_name'] as String,
      picture = json['picture'] as String?,
      joinSound = json['join_sound'] as String?,
      isJoinSoundOff = json['join_sound_off'] == true,
      nameEffect = json['name_effect'] as String?,
      frame = json['frame'] as String?,
      banner = json['banner'] as String?,
      isBannerOff = json['banner_off'] == true,
      status = _statusIn(json),
      roleIds = {for (final id in json['role_ids'] as List) id as String};

  final String id;
  final String username;
  final String displayName;

  /// Without the role that everyone has.
  final Set<String> roleIds;

  /// The id of their picture.
  final String? picture;

  /// The id of the sound that others hear when they join a call here.
  final String? joinSound;

  /// Whether a moderator turned it off on this server. The server tells only the person and
  /// those who could change it.
  final bool isJoinSoundOff;

  final PersonStatus status;

  /// As in [Account].
  final String? nameEffect;
  final String? frame;

  /// The id of their banner. Null too while a moderator of this server has turned it off.
  final String? banner;

  /// Told to the same people as [isJoinSoundOff].
  final bool isBannerOff;
}

/// One kind of reaction to a message.
@immutable
class Reaction {
  const Reaction({
    required this.emoji,
    this.customId,
    required this.count,
    this.mine = false,
    this.people = const [],
  });

  Reaction.fromJson(Json json)
    : emoji = json['emoji'] as String,
      customId = json['custom_id'] as String?,
      count = json['count'] as int,
      mine = json['mine'] as bool,
      people = listOf(
        json['people'],
        (person) =>
            (id: person['user_id'] as String, name: person['name'] as String),
      );

  /// For an emoji of the server, its name between colons, which can have a number.
  final String emoji;

  /// The id of an emoji of the server. Null for the ones that everyone has.
  final String? customId;
  final int count;

  /// Whether this person is one of them.
  final bool mine;

  /// Those who reacted first, or everyone when asked for that.
  final List<({String id, String name})> people;
}

/// A file that came with a message.
@immutable
class SharedFile {
  const SharedFile({
    required this.id,
    required this.name,
    required this.size,
    this.hasWords = false,
    this.loadBy,
    this.isGone = false,
    this.spoiler,
    this.isCleared = false,
  });

  SharedFile.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      size = json['size'] as int,
      hasWords = json['has_words'] as bool? ?? false,
      loadBy = null,
      isGone = false,
      spoiler = switch (json['spoiler']) {
        {'width': final int width, 'height': final int height}
            when width > 0 && height > 0 =>
          (width: width, height: height),
        _ => null,
      },
      isCleared = json['cleared'] as bool? ?? false;

  final String id;

  /// Chosen by whoever shared it, so never trusted.
  final String name;

  /// In bytes.
  final int size;

  /// Whether the device of whoever shared it read words in it.
  final bool hasWords;

  /// When the server deletes it, if this device has to have it before then.
  final DateTime? loadBy;

  /// Whether nobody can give it to this device any more.
  final bool isGone;

  /// Set for a picture that stays covered until someone asks to see it. As whoever shared
  /// it says, so it can be wrong.
  final PictureShape? spoiler;

  /// Someone cleared it to save space, so it can't be loaded.
  final bool isCleared;
}

/// How large a picture is, in pixels.
typedef PictureShape = ({int width, int height});

/// How a person can count.
enum CounterStep { more, less, undo }

/// A number that the people in a channel count together.
@immutable
class Counter {
  const Counter({
    required this.id,
    required this.name,
    required this.number,
    this.changedBy,
    this.changedByName,
    this.canUndo = false,
  });

  Counter.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      number = json['number'] as int,
      changedBy = json['changed_by'] as String?,
      changedByName = json['changed_by_name'] as String?,
      canUndo = json['can_undo'] as bool;

  /// The largest [number]. The smallest is 0.
  static const most = 999999;

  /// How many characters a [name] can have.
  static const longestName = 40;

  /// How many a channel can have.
  static const mostInChannel = 20;

  final String id;

  /// As typed by whoever added it, so never trusted.
  final String name;
  final int number;

  /// Who changed it last. Null if they deleted their account.
  final String? changedBy;
  final String? changedByName;

  /// Whether the last change can still be taken back, by whoever made it.
  final bool canUndo;

  bool canBeUndoneBy(String userId) => canUndo && changedBy == userId;

  @override
  bool operator ==(Object other) =>
      other is Counter &&
      other.id == id &&
      other.name == name &&
      other.number == number &&
      other.changedBy == changedBy &&
      other.changedByName == changedByName &&
      other.canUndo == canUndo;

  @override
  int get hashCode => Object.hash(id, name, number, changedBy, canUndo);
}

/// Where a counter stands on a stream.
enum CounterCorner {
  topLeft('top_left'),
  topRight('top_right'),
  bottomLeft('bottom_left'),
  bottomRight('bottom_right');

  const CounterCorner(this.id);

  /// What the server calls it.
  final String id;
}

/// The counter that everyone who watches a stream sees.
@immutable
class StreamCounter {
  const StreamCounter(this.counterId, this.corner);

  StreamCounter.fromJson(Json json)
    : counterId = json['counter_id'] as String,
      corner = CounterCorner.values.firstWhere(
        (corner) => corner.id == json['corner'],
        orElse: () => CounterCorner.topLeft,
      );

  final String counterId;
  final CounterCorner corner;

  @override
  bool operator ==(Object other) =>
      other is StreamCounter &&
      other.counterId == counterId &&
      other.corner == corner;

  @override
  int get hashCode => Object.hash(counterId, corner);
}

/// A picture of a server's own, for messages and reactions there.
@immutable
class ServerEmoji {
  const ServerEmoji({
    required this.id,
    required this.name,
    required this.size,
    required this.addedBy,
    required this.addedAt,
  });

  ServerEmoji.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      size = json['size'] as int,
      addedBy = json['added_by'] as String,
      addedAt = DateTime.parse(json['created_at'] as String).toLocal();

  /// Its picture never changes.
  final String id;

  /// Without the colons that people type around it.
  final String name;

  /// In bytes.
  final int size;

  /// The id of a person.
  final String addedBy;
  final DateTime addedAt;
}

/// All emoji of a server.
@immutable
class EmojiList {
  EmojiList(this.all, {required this.maxBytes});

  EmojiList.fromJson(Json json)
    : all = listOf(json['emoji'], ServerEmoji.fromJson),
      maxBytes = json['max_bytes'] as int;

  /// By name.
  final List<ServerEmoji> all;

  /// How much room they can take together.
  final int maxBytes;

  late final Map<String, ServerEmoji> byId = {
    for (final one in all) one.id: one,
  };
  late final Map<String, ServerEmoji> byName = {
    for (final one in all) one.name: one,
  };
  late final int usedBytes = all.fold(0, (sum, one) => sum + one.size);
}

/// A moving picture that a server keeps for everyone there to send.
@immutable
class ServerGif {
  const ServerGif({
    required this.id,
    required this.name,
    required this.size,
    required this.addedBy,
    required this.addedAt,
  });

  ServerGif.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      size = json['size'] as int,
      addedBy = json['added_by'] as String,
      addedAt = DateTime.parse(json['created_at'] as String).toLocal();

  /// Its content never changes.
  final String id;
  final String name;

  /// In bytes.
  final int size;

  /// The id of a person.
  final String addedBy;
  final DateTime addedAt;
}

/// All GIFs of a server.
@immutable
class GifList {
  GifList(this.all, {required this.maxBytes});

  GifList.fromJson(Json json)
    : all = listOf(json['gifs'], ServerGif.fromJson),
      maxBytes = json['max_bytes'] as int;

  /// The newest first.
  final List<ServerGif> all;

  /// How much room they can take together.
  final int maxBytes;

  late final int usedBytes = all.fold(0, (sum, one) => sum + one.size);
}

/// A look for the app that someone shared with everyone on a server.
@immutable
class ServerTheme {
  const ServerTheme({
    required this.id,
    required this.name,
    required this.sharedBy,
  });

  ServerTheme.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      sharedBy = json['shared_by'] as String;

  final String id;
  final String name;

  /// The id of a person.
  final String sharedBy;
}

/// A set of the app's own sounds that someone shared with everyone on a server.
class ServerSoundPack {
  const ServerSoundPack({
    required this.id,
    required this.name,
    required this.sharedBy,
  });

  ServerSoundPack.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      sharedBy = json['shared_by'] as String;

  final String id;
  final String name;

  /// The id of a person.
  final String sharedBy;
}

/// The author of messages whose account was deleted. The server keeps no more of them.
const deletedAccountId = '00000000-0000-0000-0000-000000000000';

@immutable
class Message {
  const Message({
    required this.id,
    required this.channelId,
    required this.seq,
    required this.authorId,
    required this.authorName,
    required this.body,
    required this.nonce,
    required this.createdAt,
    this.threadRootId,
    this.isEdited = false,
    this.isDeleted = false,
    this.reactions = const [],
    this.replyCount = 0,
    this.lastReplyAt,
    this.lastReplyBy,
    this.files = const [],
    this.isStream = false,
    this.streamEndedAt,
    this.streamCounter,
    this.isPinned = false,
    this.isSavedCopy = false,
    this.decision,
    this.poll,
    this.freeTimes,
    this.gameVote,
    this.form,
    this.emoji = const {},
    this.roll,
    this.previews = const [],
    this.isInTimeline = false,
    this.writeUp,
    this.celebration,
    this.kind = MessageKind.person,
    this.aiAnswer,
    this.aiState,
    this.videoFrom,
    this.news,
  });

  Message.fromJson(Json json)
    : id = json['id'] as String,
      channelId = json['channel_id'] as String,
      seq = json['seq'] as int,
      authorId = json['author_id'] as String,
      authorName = json['author_name'] as String,
      body = json['body'] as String,
      nonce = json['nonce'] as String,
      createdAt = DateTime.parse(json['created_at'] as String).toLocal(),
      threadRootId = json['thread_root_id'] as String?,
      isEdited = json['edited_at'] != null,
      isDeleted = json['deleted'] as bool,
      reactions = listOf(json['reactions'] ?? const [], Reaction.fromJson),
      replyCount = json['reply_count'] as int,
      lastReplyAt = switch (json['last_reply_at']) {
        final String time => DateTime.parse(time).toLocal(),
        _ => null,
      },
      lastReplyBy = json['last_reply_by'] as String?,
      files = listOf(json['files'], SharedFile.fromJson),
      isStream = json['is_stream'] as bool? ?? false,
      videoFrom = json['video_from'] as String?,
      streamCounter = switch (json['stream_counter']) {
        final Json counter => StreamCounter.fromJson(counter),
        _ => null,
      },
      roll = switch (json['roll']) {
        final Json roll => DiceRoll.fromJson(
          roll,
          id: json['id'] as String,
          userId: json['author_id'] as String,
        ),
        _ => null,
      },
      emoji = switch (json['emoji']) {
        final Json names => names.cast<String, String>(),
        _ => const {},
      },
      streamEndedAt = switch (json['stream_ended_at']) {
        final String time => DateTime.parse(time).toLocal(),
        _ => null,
      },
      previews = listOf(json['previews'] ?? const [], LinkPreview.fromJson),
      // An older server has no pins.
      isPinned = json['pinned'] as bool? ?? false,
      isSavedCopy = json['saved_copy'] as bool? ?? false,
      decision = switch (json['decision']) {
        final Json decision => DecisionMark.fromJson(decision),
        _ => null,
      },
      poll = switch (json['poll']) {
        final Json poll => Poll.fromJson(poll),
        _ => null,
      },
      freeTimes = switch (json['free_times']) {
        final Json times => FreeTimes.fromJson(times),
        _ => null,
      },
      gameVote = switch (json['game_vote']) {
        final Json vote => GameVote.fromJson(vote),
        _ => null,
      },
      form = switch (json['form']) {
        final Json form => FilledForm.fromJson(form),
        _ => null,
      },
      isInTimeline = json['in_timeline'] as bool? ?? false,
      writeUp = switch (json['write_up']) {
        final Json writeUp => WriteUp.fromJson(writeUp),
        _ => null,
      },
      celebration = Celebration.read(json['celebration']),
      kind = MessageKind.read(json['kind']),
      aiAnswer = switch (json['ai_answer']) {
        final Json answer => AiAnswer.fromJson(answer),
        _ => null,
      },
      aiState = AiState.read(json['ai_question']),
      news = GamePost.read(json['game_news']);

  final String id;
  final String channelId;

  /// Orders the messages of a server.
  final int seq;
  final String authorId;
  final String authorName;

  /// As typed by whoever sent it, so never trusted.
  final String body;

  /// Chosen by the sending app.
  final String nonce;
  final DateTime createdAt;
  final String? threadRootId;
  final bool isEdited;
  final bool isDeleted;

  /// In the order in which they were first used.
  final List<Reaction> reactions;
  final int replyCount;
  final DateTime? lastReplyAt;
  final String? lastReplyBy;
  final List<SharedFile> files;

  /// Whether this says that someone streams. [body] is the title then, which can be empty,
  /// and the thread is the chat.
  final bool isStream;

  /// Where the video is from, if this is one that people watch together and no stream of a
  /// screen. [isStream] is true then as well.
  final String? videoFrom;
  bool get isVideo => videoFrom != null;

  /// Null while the stream runs, and for any other message.
  final DateTime? streamEndedAt;

  /// What the person who streams put on it.
  final StreamCounter? streamCounter;

  /// Whether it is in the list of pins of its channel.
  final bool isPinned;

  /// Whether this is the line that says that its author saves a copy of the channel.
  final bool isSavedCopy;

  /// Null unless someone marked it as what was decided.
  final DecisionMark? decision;

  /// If there is one, [body] is only a text about it, for apps that know no polls.
  final Poll? poll;

  /// When people are free, if it asks for that. [body] is only a text then too.
  final FreeTimes? freeTimes;

  /// What to play and when, if it is a vote on that. [body] is only a text then too.
  final GameVote? gameVote;

  /// If there is one, [body] says the same as text, for apps that know no forms.
  final FilledForm? form;

  /// If the server posted news of a game. [body] is only a text about it then, for apps that
  /// know no such posts.
  final GamePost? news;

  /// What was written, on its own.
  String get words =>
      news?.words ??
      poll?.question ??
      freeTimes?.title ??
      switch (gameVote) {
        final vote? =>
          'Game night vote: ${vote.games.map((game) => game.name).join(', ')}',
        null => body,
      };

  /// The emoji of the server in [body]: the name of each, and the id of what it stood for
  /// when this was sent.
  final Map<String, String> emoji;

  /// The dice that the server rolled for it. [body] says the same in words.
  final DiceRoll? roll;

  /// What the author's app found behind links in [body]. Show them through
  /// `Session.linkPreviewsOf`, which leaves out what doesn't belong here.
  final List<LinkPreview> previews;

  /// Whether it stands in the timeline of what broke.
  final bool isInTimeline;

  /// Set if [body] tells how something broke and works again.
  final WriteUp? writeUp;

  /// People's days, if it is the server's message about them. [authorId] is nobody's then, and
  /// [body] says the same in a line, for apps that don't know it.
  final Celebration? celebration;

  /// Says who wrote this. Never go by [authorName], which anyone can choose.
  final MessageKind kind;

  /// What the AI wrote, for [MessageKind.aiAnswer]. [body] only says that it answered. Null
  /// for a deleted answer.
  final AiAnswer? aiAnswer;

  /// What became of the question, if this asked the AI.
  final AiState? aiState;

  bool mentions(String userId) => body.contains('<@$userId>');

  /// This message once [reply] was added to its thread. Adding the same reply
  /// again changes nothing.
  Message withReply(Message reply) {
    if (!reply.createdAt.isAfter(lastReplyAt ?? createdAt)) return this;
    return Message(
      id: id,
      channelId: channelId,
      seq: seq,
      authorId: authorId,
      authorName: authorName,
      body: body,
      nonce: nonce,
      createdAt: createdAt,
      threadRootId: threadRootId,
      isEdited: isEdited,
      isDeleted: isDeleted,
      reactions: reactions,
      replyCount: replyCount + 1,
      lastReplyAt: reply.createdAt,
      lastReplyBy: reply.authorId,
      files: files,
      isStream: isStream,
      videoFrom: videoFrom,
      streamEndedAt: streamEndedAt,
      streamCounter: streamCounter,
      isPinned: isPinned,
      isSavedCopy: isSavedCopy,
      decision: decision,
      poll: poll,
      freeTimes: freeTimes,
      gameVote: gameVote,
      form: form,
      emoji: emoji,
      roll: roll,
      previews: previews,
      isInTimeline: isInTimeline,
      writeUp: writeUp,
      celebration: celebration,
      kind: kind,
      aiAnswer: aiAnswer,
      aiState: aiState,
      news: news,
    );
  }
}

/// What a page behind a link says about itself. All of it is what a stranger wrote.
@immutable
class LinkPreview {
  const LinkPreview({
    required this.id,
    required this.url,
    required this.title,
    this.description = '',
    this.picture,
  });

  LinkPreview.fromJson(Json json)
    : id = json['id'] as String,
      url = json['url'] as String,
      title = json['title'] as String,
      description = json['description'] as String,
      picture = switch (json['picture']) {
        {'width': final int width, 'height': final int height}
            when width > 0 && height > 0 =>
          (width: width, height: height),
        _ => null,
      };

  final String id;
  final String url;
  final String title;

  /// Can be empty.
  final String description;

  /// The size of its picture in pixels, if it has one.
  final ({int width, int height})? picture;
}

/// A preview that this app made, for the server.
@immutable
class FoundPreview {
  const FoundPreview({
    required this.title,
    this.description = '',
    this.picture,
  });

  final String title;
  final String description;

  /// A small PNG.
  final Uint8List? picture;
}

/// A question with answers to choose from. Everyone who can read it sees who chose what.
@immutable
class Poll {
  const Poll({
    required this.question,
    required this.several,
    required this.endsAt,
    this.isEnded = false,
    required this.voters,
    required this.answers,
  });

  Poll.fromJson(Json json)
    : question = json['question'] as String,
      several = json['several'] as bool,
      endsAt = DateTime.parse(json['ends_at'] as String).toLocal(),
      isEnded = json['ended'] as bool,
      voters = json['voters'] as int,
      answers = listOf(json['answers'], PollAnswer.fromJson);

  final String question;

  /// Whether one person can choose more than one answer.
  final bool several;
  final DateTime endsAt;

  /// Whether it had ended when the server sent this.
  final bool isEnded;

  /// How many people voted.
  final int voters;
  final List<PollAnswer> answers;

  bool get isOver => isEnded || !DateTime.now().isBefore(endsAt);

  /// The places of the answers that this person chose.
  Set<int> get mine => {
    for (final (at, answer) in answers.indexed)
      if (answer.mine) at,
  };

  /// The same poll once this person has chosen [places] and nothing else.
  Poll choosing(Set<int> places) {
    int one(bool isTrue) => isTrue ? 1 : 0;
    return Poll(
      question: question,
      several: several,
      endsAt: endsAt,
      isEnded: isEnded,
      voters: voters + one(places.isNotEmpty) - one(mine.isNotEmpty),
      answers: [
        for (final (at, answer) in answers.indexed)
          PollAnswer(
            text: answer.text,
            votes: answer.votes + one(places.contains(at)) - one(answer.mine),
            mine: places.contains(at),
            people: answer.people,
          ),
      ],
    );
  }
}

@immutable
class PollAnswer {
  const PollAnswer({
    required this.text,
    this.votes = 0,
    this.mine = false,
    this.people = const [],
  });

  PollAnswer.fromJson(Json json)
    : text = json['text'] as String,
      votes = json['votes'] as int,
      mine = json['mine'] as bool,
      people = listOf(
        json['people'],
        (person) =>
            (id: person['user_id'] as String, name: person['name'] as String),
      );

  final String text;
  final int votes;

  /// Whether this person chose it.
  final bool mine;

  /// Those who chose it first, or everyone when asked for that.
  final List<({String id, String name})> people;
}

/// A poll that goes with a new message, whose text is the question.
typedef NewPoll = ({List<String> answers, bool several, int minutes});

/// A message that people keep easy to find in its channel.
class Pin {
  const Pin(this.message, {required this.by, required this.byName});

  Pin.fromJson(Json json)
    : message = Message.fromJson(json['message'] as Json),
      by = json['pinned_by'] as String,
      byName = json['pinned_by_name'] as String;

  final Message message;

  /// Who pinned it.
  final String by;
  final String byName;
}

/// What a message says about the decision that it is.
@immutable
class DecisionMark {
  const DecisionMark({
    required this.id,
    this.line = '',
    required this.markedBy,
    required this.markedByName,
    this.replacedBy,
  });

  DecisionMark.fromJson(Json json)
    : id = json['id'] as String,
      line = json['line'] as String,
      markedBy = json['marked_by'] as String,
      markedByName = json['marked_by_name'] as String,
      replacedBy = json['replaced_by'] as String?;

  final String id;

  /// What was decided, as someone typed it, so never trusted. Can be empty.
  final String line;
  final String markedBy;
  final String markedByName;

  /// The newer decision that holds in place of this one.
  final String? replacedBy;
}

/// One line in the list of what was decided in a channel.
class Decision {
  const Decision(
    this.mark, {
    required this.seq,
    required this.markedAt,
    this.replaces,
    this.message,
  });

  Decision.fromJson(Json json)
    : mark = DecisionMark.fromJson(json),
      seq = json['seq'] as int,
      markedAt = DateTime.parse(json['marked_at'] as String).toLocal(),
      replaces = json['replaces'] as String?,
      message = switch (json['message']) {
        final Json message => Message.fromJson(message),
        _ => null,
      };

  final DecisionMark mark;

  /// Orders the decisions.
  final int seq;
  final DateTime markedAt;

  /// The older decision that does not hold any more.
  final String? replaces;

  /// Null once it is deleted.
  final Message? message;

  String get id => mark.id;

  Decision withMessage(Message message) => Decision(
    mark,
    seq: seq,
    markedAt: markedAt,
    replaces: replaces,
    message: message,
  );
}

class DecisionPage {
  const DecisionPage(this.decisions, {this.hasMore = false});

  DecisionPage.fromJson(Json json)
    : decisions = listOf(json['decisions'], Decision.fromJson),
      hasMore = json['has_more'] as bool;

  /// The newest first.
  final List<Decision> decisions;
  final bool hasMore;
}

/// The kinds of things that people share in a channel.
enum SharedKind {
  pictures('pictures'),
  voiceMessages('voice_messages'),
  links('links'),
  files('files');

  const SharedKind(this.id);

  /// A kind that only a newer server knows is one of the other files.
  static SharedKind of(Object? id) =>
      values.firstWhere((kind) => kind.id == id, orElse: () => files);

  /// As the server calls it.
  final String id;
}

/// A message with files or links in it that someone asked for.
class SharedEntry {
  const SharedEntry(
    this.message, {
    required this.fileIds,
    required this.hasLinks,
  });

  SharedEntry.fromJson(Json json)
    : message = Message.fromJson(json['message'] as Json),
      fileIds = {...(json['file_ids'] as List).cast<String>()},
      hasLinks = json['links'] as bool;

  final Message message;

  /// Those of its files that were asked for.
  final Set<String> fileIds;

  /// Whether to look for links in its text. There may still be none.
  final bool hasLinks;
}

class SharedPage {
  const SharedPage(this.entries, {this.next});

  SharedPage.fromJson(Json json)
    : entries = listOf(json['entries'], SharedEntry.fromJson),
      next = json['next'] as String?;

  /// The newest first.
  final List<SharedEntry> entries;

  /// Where the next page begins. Null at the end.
  final String? next;
}

/// Someone who shared something in a channel. They may have left the server.
class SharedBy {
  const SharedBy({required this.id, required this.name});

  SharedBy.fromJson(Json json)
    : id = json['user_id'] as String,
      name = json['name'] as String;

  final String id;
  final String name;
}

/// How many files, and what they take together in bytes.
class FilesTotal {
  const FilesTotal(this.files, this.size);

  FilesTotal.fromJson(Json json)
    : files = json['files'] as int,
      size = json['size'] as int;

  final int files;
  final int size;
}

/// What takes up space in the channels where the person may delete messages. Each list has the
/// largest first.
class ServerSpace {
  const ServerSpace({
    required this.total,
    this.channels = const [],
    this.people = const [],
    this.kinds = const [],
    this.cleared = const [],
  });

  ServerSpace.fromJson(Json json)
    : total = FilesTotal.fromJson(json),
      channels = listOf(
        json['channels'],
        (json) => (json['channel_id'] as String, FilesTotal.fromJson(json)),
      ),
      people = listOf(
        json['people'],
        (json) => (json['name'] as String, FilesTotal.fromJson(json)),
      ),
      kinds = listOf(
        json['kinds'],
        (json) => (SharedKind.of(json['kind']), FilesTotal.fromJson(json)),
      ),
      cleared = listOf(json['cleared'], Clearing.fromJson);

  final FilesTotal total;

  /// By the id of the channel.
  final List<(String, FilesTotal)> channels;

  /// By name.
  final List<(String, FilesTotal)> people;
  final List<(SharedKind, FilesTotal)> kinds;

  /// What can still be brought back, the newest first.
  final List<Clearing> cleared;
}

/// Files that someone cleared at once.
class Clearing {
  const Clearing({
    required this.id,
    required this.byId,
    required this.byName,
    required this.at,
    required this.until,
    required this.total,
  });

  Clearing.fromJson(Json json)
    : id = json['id'] as String,
      byId = json['cleared_by'] as String,
      byName = json['cleared_by_name'] as String,
      at = DateTime.parse(json['cleared_at'] as String),
      until = DateTime.parse(json['until'] as String),
      total = FilesTotal.fromJson(json);

  final String id;
  final String byId;
  final String byName;
  final DateTime at;

  /// Until then the files can come back.
  final DateTime until;
  final FilesTotal total;
}

/// A file that could be cleared.
class OldFile {
  const OldFile({
    required this.id,
    required this.name,
    required this.size,
    required this.channelId,
    required this.authorName,
    required this.sentAt,
    this.isPinned = false,
  });

  OldFile.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      size = json['size'] as int,
      channelId = json['channel_id'] as String,
      authorName = json['author_name'] as String,
      sentAt = DateTime.parse(json['sent_at'] as String),
      isPinned = json['pinned'] as bool;

  final String id;

  /// Chosen by whoever shared it, so never trusted.
  final String name;
  final int size;
  final String channelId;
  final String authorName;
  final DateTime sentAt;
  final bool isPinned;
}

/// What files take on the whole machine, for whoever runs it. It has no names of files.
class MachineSpace {
  const MachineSpace({
    required this.size,
    required this.most,
    required this.servers,
    required this.private,
    required this.cleared,
    this.clearedServers = 0,
    this.upTo,
  });

  MachineSpace.fromJson(Json json)
    : size = json['size'] as int,
      most = json['most'] as int,
      servers = listOf(
        json['servers'],
        (json) => (json['name'] as String, FilesTotal.fromJson(json)),
      ),
      private = FilesTotal.fromJson(json['private'] as Json),
      cleared = FilesTotal.fromJson(json['cleared'] as Json),
      clearedServers = (json['cleared'] as Json)['servers'] as int,
      upTo = (json['cleared'] as Json)['up_to'] as String?;

  final int size;

  /// The most that all files may take.
  final int most;

  /// By name, the largest first.
  final List<(String, FilesTotal)> servers;

  /// Files in private messages.
  final FilesTotal private;
  final FilesTotal cleared;

  /// On how many servers something is cleared.
  final int clearedServers;

  /// The newest clearing. What came after it is not freed with it.
  final String? upTo;
}

class MessagePage {
  const MessagePage(
    this.messages, {
    this.hasMore = false,
    this.foundInPictures = const {},
  });

  MessagePage.fromJson(Json json)
    : messages = listOf(json['messages'], Message.fromJson),
      hasMore = json['has_more'] as bool,
      foundInPictures = {
        ...(json['found_in_pictures'] as List? ?? const []).cast<String>(),
      };

  /// Oldest first.
  final List<Message> messages;
  final bool hasMore;

  /// The files whose words a search found.
  final Set<String> foundInPictures;
}

/// How much a copy of a channel would hold.
@immutable
class CopySize {
  const CopySize({
    required this.messages,
    this.pictures = 0,
    this.others = 0,
    this.bytes = 0,
    this.leftOut = 0,
    this.leftOutBytes = 0,
    this.firstSeq,
    this.lastSeq,
  });

  CopySize.fromJson(Json json)
    : messages = json['messages'] as int,
      pictures = json['pictures'] as int,
      others = json['others'] as int,
      bytes = json['bytes'] as int,
      leftOut = json['left_out'] as int,
      leftOutBytes = json['left_out_bytes'] as int,
      firstSeq = json['first_seq'] as int?,
      lastSeq = json['last_seq'] as int?;

  Json toJson() => {
    'messages': messages,
    'pictures': pictures,
    'others': others,
    'bytes': bytes,
    'left_out': leftOut,
    'left_out_bytes': leftOutBytes,
    'first_seq': firstSeq,
    'last_seq': lastSeq,
  };

  /// About how many bytes the whole copy takes.
  int get estimate => bytes + messages * 1000;

  /// Those in threads too.
  final int messages;

  /// Files that call themselves pictures.
  final int pictures;
  final int others;

  /// Of all these files.
  final int bytes;

  /// Files that are too large.
  final int leftOut;
  final int leftOutBytes;

  /// The first and last message outside of threads. Null for no messages.
  final int? firstSeq;
  final int? lastSeq;
}

/// A thread that the person follows.
@immutable
class FollowedThread {
  const FollowedThread({
    required this.root,
    required this.lastSeq,
    this.unread = 0,
    this.mentions = 0,
  });

  FollowedThread.fromJson(Json json)
    : root = Message.fromJson(json['root'] as Json),
      lastSeq = json['last_seq'] as int,
      unread = json['unread'] as int,
      mentions = json['mentions'] as int;

  /// The message that started it.
  final Message root;

  /// The newest reply.
  final int lastSeq;
  final int unread;
  final int mentions;
}

class ThreadPage {
  const ThreadPage(this.threads, {this.hasMore = false});

  ThreadPage.fromJson(Json json)
    : threads = listOf(json['threads'], FollowedThread.fromJson),
      hasMore = json['has_more'] as bool;

  /// The one with the newest reply first.
  final List<FollowedThread> threads;
  final bool hasMore;
}

/// Some of the streams of one server, the newest first.
@immutable
class StreamList {
  const StreamList({
    this.running = const [],
    this.ended = const [],
    this.hasMore = false,
  });

  StreamList.fromJson(Json json)
    : running = listOf(json['running'], Message.fromJson),
      ended = listOf(json['ended'], Message.fromJson),
      hasMore = json['has_more'] as bool;

  final List<Message> running;
  final List<Message> ended;

  /// Whether more have ended.
  final bool hasMore;

  /// The same once [message] is new or has changed. Null if that changes nothing here.
  StreamList? withMessage(Message message) {
    if (message.threadRootId case final id?) {
      if (message.isDeleted || message.isEdited) return null;
      List<Message> counted(List<Message> all) => [
        for (final one in all) one.id == id ? one.withReply(message) : one,
      ];
      return [...running, ...ended].any((one) => one.id == id)
          ? StreamList(
              running: counted(running),
              ended: counted(ended),
              hasMore: hasMore,
            )
          : null;
    }
    if (!message.isStream) return null;
    List<Message> others(List<Message> all) => [
      for (final one in all)
        if (one.id != message.id) one,
    ];
    final isGone = message.isDeleted && message.replyCount == 0;
    final isOver = message.streamEndedAt != null;
    // One from before the oldest here comes with its own page.
    final isKnown = !hasMore || message.seq > (ended.lastOrNull?.seq ?? 0);
    List<Message> sorted(List<Message> all) =>
        all..sort((a, b) => b.seq.compareTo(a.seq));
    return StreamList(
      running: sorted([...others(running), if (!isGone && !isOver) message]),
      ended: sorted([
        ...others(ended),
        if (!isGone && isOver && isKnown) message,
      ]),
      hasMore: hasMore,
    );
  }
}

/// A stream that has just begun.
class StartedStream {
  const StartedStream(this.message, {this.serverKey});

  StartedStream.fromJson(Json json)
    : message = Message.fromJson(json),
      serverKey = switch (json['server_key']) {
        final String key => base64Decode(key),
        _ => null,
      };

  final Message message;

  /// The public key that the server signs with in the keys of the stream. It proves
  /// nothing about anybody. Null if the server has no keys for calls.
  final List<int>? serverKey;
}

/// Where a separate program sends what this device shares, and the token for it.
class ShareGrant {
  const ShareGrant({required this.url, required this.token});

  ShareGrant.fromJson(Json json)
    : url = json['url'] as String,
      token = json['token'] as String;

  final String url;
  final String token;
}

/// What it takes to connect to the call in one voice channel.
class CallGrant {
  const CallGrant({
    required this.url,
    required this.token,
    this.screenLimits = const ScreenLimits(),
    this.hasSigns = false,
    this.rounds = const {},
    this.hasLine = false,
    this.hasTimer = false,
    this.hasTeams = false,
  });

  CallGrant.fromJson(Json json)
    : url = json['url'] as String,
      token = json['token'] as String,
      screenLimits = ScreenLimits.fromJson(json['screen_limits'] as Json),
      hasSigns = json['has_signs'] as bool? ?? false,
      rounds = {
        for (final kind in json['rounds'] as List? ?? const []) kind as String,
      },
      hasLine = json['has_line'] as bool? ?? false,
      hasTimer = json['has_timer'] as bool? ?? false,
      hasTeams = json['has_teams'] as bool? ?? false;

  final String url;
  final String token;
  final ScreenLimits screenLimits;

  /// Whether the server knows raised hands and breaks. Older ones don't.
  final bool hasSigns;

  /// The kinds of rounds that the server knows, such as a ready check.
  final Set<String> rounds;

  /// Whether people in the call can write what is going on there. Older servers don't know
  /// of it.
  final bool hasLine;

  /// Whether the server can run a timer in a call.
  final bool hasTimer;

  /// Whether the server can split a call into teams. Older ones can't.
  final bool hasTeams;
}

/// Someone who knocks on the call that this device is in.
class Knock {
  const Knock({
    required this.userId,
    required this.name,
    required this.username,
    required this.message,
    required this.secondsLeft,
  });

  Knock.fromJson(Json json)
    : userId = json['user_id'] as String,
      name = json['user_name'] as String,
      username = json['username'] as String,
      message = json['message'] as String,
      secondsLeft = json['seconds_left'] as int;

  final String userId;
  final String name;

  /// Nobody else can take this one, unlike [name].
  final String username;

  /// One line, or nothing.
  final String message;
  final int secondsLeft;
}

/// Where this person's own knock stands. [letInBy] is null while they wait.
typedef OwnKnockNews = ({String? letInBy, int secondsLeft});

/// Whose whispers this person accepts, on every server and device of theirs.
class WhisperChoices {
  const WhisperChoices({this.areOn = true, this.blocked = const {}});

  WhisperChoices.fromJson(Json json)
    : areOn = json['on'] as bool,
      blocked = {for (final id in json['blocked'] as List) id as String};

  final bool areOn;

  /// User ids.
  final Set<String> blocked;

  bool accepts(String userId) => areOn && !blocked.contains(userId);
}

class WhisperGrant {
  const WhisperGrant({required this.url, required this.token});

  WhisperGrant.fromJson(Json json)
    : url = json['url'] as String,
      token = json['token'] as String;

  final String url;
  final String token;
}

/// What the server says about a board, apart from what is drawn on it.
@immutable
class BoardDetails {
  const BoardDetails({
    required this.id,
    required this.channelId,
    required this.name,
    required this.openedBy,
    required this.hasGrid,
    required this.isKept,
    required this.isOpen,
    required this.background,
    required this.createdAt,
  });

  BoardDetails.fromJson(Json json)
    : id = json['id'] as String,
      channelId = json['channel_id'] as String,
      name = json['name'] as String,
      openedBy = json['opened_by'] as String?,
      hasGrid = json['grid'] as bool,
      isKept = json['kept'] as bool,
      isOpen = json['is_open'] as bool,
      background = json['background'] as String?,
      createdAt = DateTime.parse(json['created_at'] as String).toLocal();

  final String id;
  final String channelId;
  final String name;

  /// Null once that person has deleted their account.
  final String? openedBy;
  final bool hasGrid;
  final bool isKept;
  final bool isOpen;

  /// The file that lies under it.
  final String? background;
  final DateTime createdAt;
}
