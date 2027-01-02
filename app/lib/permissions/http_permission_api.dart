import 'dart:ui';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../guests/models.dart';
import '../theme/theme_file.dart';
import 'models.dart';
import 'permission_api.dart';
import 'protection.dart';

/// Sends one request and answers with the JSON that came back.
typedef Ask = Future<Object?> Function(
  String method,
  String path, {
  Json? body,
  Map<String, String>? query,
});

class HttpPermissionApi implements PermissionApi {
  const HttpPermissionApi(this._ask);

  final Ask _ask;

  static const _trial = {'dry_run': 'true'};

  /// Without it, the server takes this for an older app, which knows only the broad
  /// permissions.
  static const _knowsParts = {'knows_parts': true};

  static Json _protection(Map<Act, Set<String>?> protection) => {
    for (final MapEntry(key: act, value: by) in protection.entries)
      act.id: by?.toList(),
  };

  @override
  Future<void> updateServer(
    String serverId, {
    String? name,
    ScreenLimits? screenLimits,
    bool? isRecordingAllowed,
    bool? hasLinkPreviews,
    (Away?,)? away,
    int? maxViewers,
    CameraLimits? cameraLimits,
    (String?,)? seerrAddress,
    (String?,)? temporaryRoleId,
    (String?,)? celebrationsChannelId,
  }) => _ask(
    'PATCH',
    '/servers/$serverId',
    body: {
      'name': ?name,
      'screen_limits': ?screenLimits?.toJson(),
      'recording_allowed': ?isRecordingAllowed,
      'link_previews': ?hasLinkPreviews,
      if (away case (final setting,)?) 'away': setting?.toJson(),
      'max_viewers': ?maxViewers,
      'camera_limits': ?cameraLimits?.toJson(),
      if (seerrAddress case (final address,)?) 'seerr_address': address,
      if (temporaryRoleId case (final role,)?) 'temporary_role_id': role,
      if (celebrationsChannelId case (final channel,)?)
        'celebrations_channel_id': channel,
    },
  );

  @override
  Future<void> createRole(
    String serverId, {
    required String name,
    Set<String> permissions = const {},
    Map<String, int> limits = const {},
  }) => _ask(
    'POST',
    '/servers/$serverId/roles',
    body: {
      'name': name,
      'permissions': [...permissions],
      if (limits.isNotEmpty) 'limits': limits,
      ..._knowsParts,
    },
  );

  @override
  Future<List<ReadyMadeRole>> readyMadeRoles() =>
      readAnswers(_ask('GET', '/ready-made-roles'), ReadyMadeRole.fromJson);

  @override
  Future<void> updateRole(
    String serverId,
    String roleId, {
    String? name,
    Set<String>? permissions,
    Set<String>? expected,
    Set<String>? always,
    Set<String>? never,
    Set<String>? expectedAlways,
    Set<String>? expectedNever,
    int? position,
    ({Color? to})? color,
    bool? isHiddenInList,
    Map<String, int?> limits = const {},
    Map<String, int?> expectedLimits = const {},
    Set<String>? ownOnly,
    Set<String>? expectedOwnOnly,
    Set<String>? givers,
    Set<String>? expectedGivers,
    Map<Act, Set<String>?> protection = const {},
    Map<Act, Set<String>?> expectedProtection = const {},
  }) => _ask(
    'PATCH',
    '/servers/$serverId/roles/$roleId',
    body: {
      'name': ?name,
      'permissions': ?permissions?.toList(),
      if (permissions != null) ..._knowsParts,
      'expected_permissions': ?expected?.toList(),
      'always': ?always?.toList(),
      'never': ?never?.toList(),
      'expected_always': ?expectedAlways?.toList(),
      'expected_never': ?expectedNever?.toList(),
      'position': ?position,
      if (color != null)
        'color': switch (color.to) {
          final to? => writeColour(to),
          null => null,
        },
      'hidden_in_list': ?isHiddenInList,
      if (limits.isNotEmpty) ...{
        'limits': limits,
        'expected_limits': expectedLimits,
      },
      'own_only': ?ownOnly?.toList(),
      'expected_own_only': ?expectedOwnOnly?.toList(),
      'givers': ?givers?.toList(),
      'expected_givers': ?expectedGivers?.toList(),
      if (protection.isNotEmpty) ...{
        'protection': _protection(protection),
        'expected_protection': _protection(expectedProtection),
      },
    },
  );

  @override
  Future<RoleEffect> tryRole(String serverId, String roleId, RoleRules rules) =>
      readAnswer(
        _ask(
          'PATCH',
          '/servers/$serverId/roles/$roleId',
          query: _trial,
          body: {
            'permissions': [...rules.permissions],
            'always': [...rules.always],
            'never': [...rules.never],
            'own_only': ?rules.ownOnly?.toList(),
            'givers': ?rules.givers?.toList(),
            if (rules.protection.isNotEmpty)
              'protection': _protection(rules.protection),
            ..._knowsParts,
          },
        ),
        RoleEffect.fromJson,
      );

  @override
  Future<void> deleteRole(String serverId, String roleId) =>
      _ask('DELETE', '/servers/$serverId/roles/$roleId');

  @override
  Future<void> setMemberRole(
    String serverId, {
    required String userId,
    required String roleId,
    required bool isGiven,
  }) => _ask(
    isGiven ? 'PUT' : 'DELETE',
    '/servers/$serverId/members/$userId/roles/$roleId',
  );

  @override
  Future<List<PlaceRole>> placeRoles(String serverId) => readAnswers(
    _ask('GET', '/servers/$serverId/place-roles'),
    PlaceRole.fromJson,
  );

  Future<Object?> _placeRole(
    String serverId,
    PlaceRole role,
    bool isGiven, [
    Map<String, String>? query,
  ]) {
    final PlaceRole(:place, :userId, :roleId) = role;
    final where = place.isGroup
        ? '/servers/$serverId/groups/${place.id}'
        : '/channels/${place.id}';
    return _ask(
      isGiven ? 'PUT' : 'DELETE',
      '$where/members/$userId/roles/$roleId',
      query: query,
    );
  }

  @override
  Future<RoleEffect> tryPlaceRole(
    String serverId,
    PlaceRole role, {
    required bool isGiven,
  }) => readAnswer(
    _placeRole(serverId, role, isGiven, _trial),
    RoleEffect.fromJson,
  );

  @override
  Future<void> setPlaceRole(
    String serverId,
    PlaceRole role, {
    required bool isGiven,
  }) => _placeRole(serverId, role, isGiven);

  static String _overrides(String serverId, Place place) => place.isGroup
      ? '/servers/$serverId/groups/${place.id}/overrides'
      : '/channels/${place.id}/overrides';

  @override
  Future<List<PermissionOverride>> overrides(String serverId, Place place) =>
      readAnswers(
        _ask('GET', _overrides(serverId, place)),
        PermissionOverride.fromJson,
      );

  Future<Object?> _putOverride(
    String serverId,
    Place place,
    PermissionOverride change,
    Map<String, String> query,
  ) {
    final subject = change.subject;
    return _ask(
      'PUT',
      '${_overrides(serverId, place)}/'
          '${subject.isPerson ? 'members/' : ''}${subject.id}',
      query: query,
      body: {
        'allow': [...change.allow],
        'deny': [...change.deny],
        ..._knowsParts,
      },
    );
  }

  @override
  Future<Effect> tryOverride(
    String serverId,
    Place place,
    PermissionOverride change,
  ) => readAnswer(
    _putOverride(serverId, place, change, _trial),
    Effect.fromJson,
  );

  @override
  Future<void> saveOverride(
    String serverId,
    Place place,
    PermissionOverride change, {
    required String check,
  }) => _putOverride(serverId, place, change, {'expect': check});

  Future<Object?> _copy(
    String serverId,
    Place place,
    Place from,
    bool withPeople,
    Map<String, String> query,
  ) => _ask(
    'POST',
    '${_overrides(serverId, place)}/copy',
    query: query,
    body: {
      (from.isGroup ? 'group_id' : 'channel_id'): from.id,
      'people': withPeople,
    },
  );

  @override
  Future<Effect> tryCopy(
    String serverId,
    Place place, {
    required Place from,
    required bool withPeople,
  }) => readAnswer(
    _copy(serverId, place, from, withPeople, _trial),
    Effect.fromJson,
  );

  @override
  Future<void> saveCopy(
    String serverId,
    Place place, {
    required Place from,
    required bool withPeople,
    required String check,
  }) => _copy(serverId, place, from, withPeople, {'expect': check});

  @override
  Future<Effect> tryChannel(String channelId, ChannelChange change) =>
      readAnswer(
        _ask(
          'PATCH',
          '/channels/$channelId',
          query: _trial,
          body: change.toJson(),
        ),
        Effect.fromJson,
      );

  @override
  Future<void> saveChannel(
    String channelId,
    ChannelChange change, {
    String? check,
  }) => _ask(
    'PATCH',
    '/channels/$channelId',
    query: {'expect': ?check},
    body: change.toJson(),
  );

  @override
  Future<void> deleteChannel(String channelId) =>
      _ask('DELETE', '/channels/$channelId');

  @override
  Future<String> createGroup(
    String serverId,
    String name, {
    String? parentId,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/groups',
      body: {'name': name, 'parent_id': ?parentId},
    ),
    (json) => json['id'] as String,
  );

  @override
  Future<void> renameGroup(String serverId, String groupId, String name) =>
      _ask('PATCH', '/servers/$serverId/groups/$groupId', body: {'name': name});

  @override
  Future<Effect> tryGroup(
    String serverId,
    String groupId,
    GroupChange change,
  ) => readAnswer(
    _ask(
      'PATCH',
      '/servers/$serverId/groups/$groupId',
      query: _trial,
      body: change.toJson(),
    ),
    Effect.fromJson,
  );

  @override
  Future<void> saveGroup(
    String serverId,
    String groupId,
    GroupChange change, {
    String? check,
  }) => _ask(
    'PATCH',
    '/servers/$serverId/groups/$groupId',
    query: {'expect': ?check},
    body: change.toJson(),
  );

  @override
  Future<void> deleteGroup(String serverId, String groupId) =>
      _ask('DELETE', '/servers/$serverId/groups/$groupId');

  @override
  Future<void> createSpacer(String serverId, SpacerChange spacer) =>
      _ask('POST', '/servers/$serverId/spacers', body: spacer.toJson());

  @override
  Future<void> saveSpacer(
    String serverId,
    String spacerId,
    SpacerChange change,
  ) => _ask(
    'PATCH',
    '/servers/$serverId/spacers/$spacerId',
    body: change.toJson(),
  );

  @override
  Future<void> deleteSpacer(String serverId, String spacerId) =>
      _ask('DELETE', '/servers/$serverId/spacers/$spacerId');

  @override
  Future<Reasons> reasons(String channelId, String userId) => readAnswer(
    _ask('GET', '/channels/$channelId/access/$userId'),
    Reasons.fromJson,
  );

  @override
  Future<Preview> preview(String serverId, Subject subject, {Place? heldIn}) =>
      readAnswer(
        _ask(
          'GET',
          '/servers/$serverId/preview',
          query: {
            (subject.isPerson ? 'user_id' : 'role_id'): subject.id,
            if (heldIn case final place?)
              (place.isGroup ? 'group_id' : 'channel_id'): place.id,
          },
        ),
        Preview.fromJson,
      );

  @override
  Future<List<Timeout>> timeouts(String serverId) =>
      readAnswers(_ask('GET', '/servers/$serverId/timeouts'), Timeout.fromJson);

  @override
  Future<void> timeOut(
    String serverId,
    String userId, {
    required int minutes,
    String reason = '',
  }) => _ask(
    'PUT',
    '/servers/$serverId/timeouts/$userId',
    body: {'minutes': minutes, 'reason': reason},
  );

  @override
  Future<void> endTimeout(String serverId, String userId) =>
      _ask('DELETE', '/servers/$serverId/timeouts/$userId');

  @override
  Future<void> setJoinSoundOff(
    String serverId,
    String userId, {
    required bool isOff,
  }) => _ask(
    isOff ? 'PUT' : 'DELETE',
    '/servers/$serverId/members/$userId/join-sound/off',
  );

  @override
  Future<void> setBannerOff(
    String serverId,
    String userId, {
    required bool isOff,
  }) => _ask(
    isOff ? 'PUT' : 'DELETE',
    '/servers/$serverId/members/$userId/banner/off',
  );

  @override
  Future<void> removeMember(String serverId, String userId) =>
      _ask('DELETE', '/servers/$serverId/members/$userId');

  @override
  Future<List<Ban>> bans(String serverId) =>
      readAnswers(_ask('GET', '/servers/$serverId/bans'), Ban.fromJson);

  @override
  Future<void> ban(
    String serverId,
    String userId, {
    String reason = '',
    int? minutes,
  }) => _ask(
    'PUT',
    '/servers/$serverId/bans/$userId',
    body: {'reason': reason, 'minutes': ?minutes},
  );

  @override
  Future<void> undoBan(String serverId, String userId) =>
      _ask('DELETE', '/servers/$serverId/bans/$userId');

  @override
  Future<List<Invite>> invites(String serverId) =>
      readAnswers(_ask('GET', '/servers/$serverId/invites'), Invite.fromJson);

  @override
  Future<void> deleteInvite(String serverId, String inviteId) =>
      _ask('DELETE', '/servers/$serverId/invites/$inviteId');

  @override
  Future<void> startLockdown(
    String serverId, {
    required int minutes,
    required bool isReadOnly,
  }) => _ask(
    'POST',
    '/servers/$serverId/lockdown',
    body: {'minutes': minutes, 'read_only': isReadOnly},
  );

  @override
  Future<void> changeLockdown(
    String serverId, {
    int? minutes,
    bool? isReadOnly,
  }) => _ask(
    'PATCH',
    '/servers/$serverId/lockdown',
    body: {'minutes': ?minutes, 'read_only': ?isReadOnly},
  );

  @override
  Future<void> endLockdown(String serverId) =>
      _ask('DELETE', '/servers/$serverId/lockdown');

  @override
  Future<JoinedPage> joinedLately(
    String serverId, {
    required int hours,
    int? before,
  }) => readAnswer(
    _ask(
      'GET',
      '/servers/$serverId/joined-lately',
      query: {'hours': '$hours', 'before': ?before?.toString()},
    ),
    JoinedPage.fromJson,
  );

  @override
  Future<LogPage> log(
    String serverId, {
    String? before,
    String? action,
    String? actorId,
    String? userId,
    String? placeId,
    DateTime? since,
  }) => readAnswer(
    _ask(
      'GET',
      '/servers/$serverId/log',
      query: {
        'before': ?before,
        'action': ?action,
        'actor_id': ?actorId,
        'user_id': ?userId,
        'place_id': ?placeId,
        'since': ?since?.toUtc().toIso8601String(),
      },
    ),
    LogPage.fromJson,
  );

  static String _inCall(String channelId, String userId) =>
      '/channels/$channelId/call/members/$userId';

  @override
  Future<List<CallLimit>> callLimits(String channelId) => readAnswers(
    _ask(
      'GET',
      '/channels/$channelId/call/limits',
      // An older server knows nothing of them, and ignores this.
      query: {'cameras': 'true'},
    ),
    CallLimit.fromJson,
  );

  @override
  Future<void> setMutedInCall(
    String channelId,
    String userId, {
    required bool isMuted,
  }) => _ask(isMuted ? 'PUT' : 'DELETE', '${_inCall(channelId, userId)}/mute');

  @override
  Future<void> setCameraStopped(
    String channelId,
    String userId, {
    required bool isStopped,
  }) => _ask(
    isStopped ? 'PUT' : 'DELETE',
    '${_inCall(channelId, userId)}/camera-stop',
  );

  @override
  Future<void> setTakenOut(
    String channelId,
    String userId, {
    required bool isTakenOut,
  }) => _ask(
    isTakenOut ? 'PUT' : 'DELETE',
    '${_inCall(channelId, userId)}/removal',
  );

  @override
  Future<void> moveToCall(
    String channelId,
    String userId, {
    required String toChannelId,
  }) => _ask(
    'POST',
    '${_inCall(channelId, userId)}/move',
    body: {'channel_id': toChannelId},
  );

  @override
  Future<List<GuestPass>> guestPasses(String channelId) => readAnswers(
    _ask('GET', '/channels/$channelId/guest-passes'),
    GuestPass.fromJson,
  );

  @override
  Future<NewGuestPass> makeGuestPass(
    String channelId, {
    required int minutes,
    required int maxUses,
    required bool maySpeak,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/guest-passes',
      body: {
        'expires_in_minutes': minutes,
        'max_uses': maxUses,
        'may_speak': maySpeak,
      },
    ),
    NewGuestPass.fromJson,
  );

  @override
  Future<void> endGuestPass(String channelId, String passId) =>
      _ask('DELETE', '/channels/$channelId/guest-passes/$passId');
}
