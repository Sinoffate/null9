import 'dart:ui';

import '../api/models.dart';
import '../guests/models.dart';
import 'models.dart';

/// Everything the app asks of a Null9 server about roles and permissions.
///
/// Each call throws an `ApiException` when it does not work out.
abstract interface class PermissionApi {
  /// Changes only what is given. [screenLimits] replaces all three limits. [away] holds the
  /// new setting, or null to turn it off.
  Future<void> updateServer(
    String serverId, {
    String? name,
    ScreenLimits? screenLimits,
    bool? isRecordingAllowed,
    (Away?,)? away,
    int? maxViewers,
    CameraLimits? cameraLimits,
    (String?,)? seerrAddress,
  });

  Future<void> createRole(
    String serverId, {
    required String name,
    Set<String> permissions,
    Map<String, int> limits,
  });
  Future<List<ReadyMadeRole>> readyMadeRoles();

  /// [expected] is what the role allowed before [permissions] was worked out.
  /// Fails with a conflict if it allows something else by now. [color] is null to
  /// leave the colour as it is, and holds null to take it away. [limits] holds only those to
  /// change, null to take one away, and [expectedLimits] what the same ones were.
  Future<void> updateRole(
    String serverId,
    String roleId, {
    String? name,
    Set<String>? permissions,
    Set<String>? expected,
    int? position,
    ({Color? to})? color,
    Map<String, int?> limits,
    Map<String, int?> expectedLimits,
  });
  Future<void> deleteRole(String serverId, String roleId);
  Future<void> setMemberRole(
    String serverId, {
    required String userId,
    required String roleId,
    required bool isGiven,
  });

  Future<List<PermissionOverride>> overrides(String serverId, Place place);

  /// What saving [change] would do. Saves nothing.
  Future<Effect> tryOverride(
    String serverId,
    Place place,
    PermissionOverride change,
  );

  /// Fails with a conflict if it would no longer do what [check] stands for.
  Future<void> saveOverride(
    String serverId,
    Place place,
    PermissionOverride change, {
    required String check,
  });

  /// The same two steps for taking over what another place says about roles, and about people
  /// too if [withPeople] is set.
  Future<Effect> tryCopy(
    String serverId,
    Place place, {
    required Place from,
    required bool withPeople,
  });
  Future<void> saveCopy(
    String serverId,
    Place place, {
    required Place from,
    required bool withPeople,
    required String check,
  });

  /// The same two steps for an edit to a channel.
  Future<Effect> tryChannel(String channelId, ChannelChange change);
  Future<void> saveChannel(
    String channelId,
    ChannelChange change, {
    String? check,
  });
  Future<void> deleteChannel(String channelId);

  /// Answers with the new group's id.
  Future<String> createGroup(String serverId, String name);
  Future<void> renameGroup(String serverId, String groupId, String name);

  /// Puts a group right after another one, or first when [after] is null.
  Future<void> moveGroup(
    String serverId,
    String groupId, {
    required String? after,
  });
  Future<void> deleteGroup(String serverId, String groupId);

  Future<void> createSpacer(String serverId, SpacerChange spacer);
  Future<void> saveSpacer(
    String serverId,
    String spacerId,
    SpacerChange change,
  );
  Future<void> deleteSpacer(String serverId, String spacerId);

  /// Why one person can or cannot do each thing in a channel.
  Future<Reasons> reasons(String channelId, String userId);
  Future<Preview> preview(String serverId, Subject subject);

  Future<List<Timeout>> timeouts(String serverId);
  Future<void> timeOut(
    String serverId,
    String userId, {
    required int minutes,
    String reason,
  });
  Future<void> endTimeout(String serverId, String userId);

  /// Takes someone off the server. They can come back with an invite.
  Future<void> removeMember(String serverId, String userId);

  /// Turns the sound off that others hear when someone joins a call, or allows it again.
  Future<void> setJoinSoundOff(
    String serverId,
    String userId, {
    required bool isOff,
  });
  Future<List<Ban>> bans(String serverId);

  /// For good without [minutes].
  Future<void> ban(
    String serverId,
    String userId, {
    String reason,
    int? minutes,
  });
  Future<void> undoBan(String serverId, String userId);

  /// The person's own, or everyone's if they may manage the server.
  Future<List<Invite>> invites(String serverId);
  Future<void> deleteInvite(String serverId, String inviteId);

  /// Newest first. [before] is the id of the last entry that is there already.
  Future<LogPage> log(
    String serverId, {
    String? before,
    String? action,
    String? actorId,
    String? userId,
    String? placeId,
    DateTime? since,
  });

  /// Everyone who is muted in a voice channel, has their camera stopped or was taken out of
  /// its call.
  Future<List<CallLimit>> callLimits(String channelId);

  /// Mutes someone for everyone in the call, or allows them to unmute.
  Future<void> setMutedInCall(
    String channelId,
    String userId, {
    required bool isMuted,
  });

  /// Stops someone's camera and keeps it off, or lets them turn it on again.
  Future<void> setCameraStopped(
    String channelId,
    String userId, {
    required bool isStopped,
  });

  /// Takes someone out of the call and keeps them out, or lets them back in.
  Future<void> setTakenOut(
    String channelId,
    String userId, {
    required bool isTakenOut,
  });

  /// The open guest passes for a voice channel. Whoever may not manage invites gets their
  /// own.
  Future<List<GuestPass>> guestPasses(String channelId);
  Future<NewGuestPass> makeGuestPass(
    String channelId, {
    required int minutes,
    required int maxUses,
    required bool maySpeak,
  });

  /// Takes everyone out who came with it.
  Future<void> endGuestPass(String channelId, String passId);

  Future<void> moveToCall(
    String channelId,
    String userId, {
    required String toChannelId,
  });
}
