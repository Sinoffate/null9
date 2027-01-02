import 'dart:convert';
import 'dart:ui';

import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/guests/models.dart';
import 'package:null9/permissions/history.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/permission_api.dart';
import 'package:null9/permissions/protection.dart';
import 'package:null9/theme/theme_file.dart';

import '../fake_null9_api.dart';

/// Answers with what a test sets here, and notes each request in the same log.
class FakePermissionApi implements PermissionApi {
  FakePermissionApi(this._server);

  final FakeNull9Api _server;

  List<ReadyMadeRole> offers = const [];
  Map<Place, List<PermissionOverride>> stored = {};
  Effect effect = const Effect(check: 'c1');
  Reasons whyAnswer = const Reasons([]);
  Preview seen = const Preview();

  /// Thrown by the next save only.
  ApiException? refusal;

  /// Places whose overrides can't be read.
  final unread = <Place>{};

  /// The group and overrides that the last new channel was made with.
  (String?, List<PermissionOverride>)? madeWith;
  bool addedToGroup = false;

  void _note(String what) => _server.check(what);

  void _save(String what) {
    _note(what);
    if (refusal case final refusal?) {
      this.refusal = null;
      throw refusal;
    }
  }

  static String _of(Place place) =>
      '${place.isGroup ? 'group' : 'channel'} ${place.id}';

  static String _sorted(Set<String> names) => ([...names]..sort()).join(' ');

  @override
  Future<void> updateServer(
    String serverId, {
    String? name,
    ScreenLimits? screenLimits,
    bool? isRecordingAllowed,
    bool? hasLinkPreviews,
    int? maxViewers,
    CameraLimits? cameraLimits,
    (Away?,)? away,
    (String?,)? seerrAddress,
    (String?,)? temporaryRoleId,
    (String?,)? celebrationsChannelId,
  }) async => _save(
    'change server ${jsonEncode({'name': ?name, 'limits': ?screenLimits, 'recording': ?isRecordingAllowed, 'previews': ?hasLinkPreviews, 'max_viewers': ?maxViewers, 'cameras': ?cameraLimits, if (away case (final setting,)?) 'away': setting, if (seerrAddress case (final address,)?) 'seerr': address, if (temporaryRoleId case (final role,)?) 'temporary_role': role, if (celebrationsChannelId case (final channel,)?) 'celebrations': channel})}',
  );

  @override
  Future<void> createRole(
    String serverId, {
    required String name,
    Set<String> permissions = const {},
    Map<String, int> limits = const {},
  }) async => _save(
    'make role $name: ${_sorted(permissions)}'
    '${limits.isEmpty ? '' : ' $limits'}',
  );

  @override
  Future<List<ReadyMadeRole>> readyMadeRoles() async => offers;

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
  }) async => _save(
    [
      'change role $roleId',
      if (name != null) 'name $name',
      if (permissions != null) 'may ${_sorted(permissions)}',
      if (expected != null) 'was ${_sorted(expected)}',
      if (always != null)
        'always ${_sorted(always)}, was ${_sorted(expectedAlways!)}',
      if (never != null)
        'never ${_sorted(never)}, was ${_sorted(expectedNever!)}',
      if (position != null) 'to $position',
      if (color != null)
        'color ${switch (color.to) {
          final to? => writeColour(to),
          null => 'none',
        }}',
      if (isHiddenInList != null) 'hidden $isHiddenInList',
      if (limits.isNotEmpty) 'limits $limits, were $expectedLimits',
      if (ownOnly != null)
        'own only ${_sorted(ownOnly)}, was ${_sorted(expectedOwnOnly!)}',
      if (givers != null)
        'givers ${_sorted(givers)}, were ${_sorted(expectedGivers!)}',
      if (protection.isNotEmpty)
        'protection ${_acts(protection)}, was ${_acts(expectedProtection)}',
    ].join(', '),
  );

  static String _acts(Map<Act, Set<String>?> protection) => [
    for (final MapEntry(key: act, value: by) in protection.entries)
      '${act.id} by ${by == null ? 'all' : '[${_sorted(by)}]'}',
  ].join(' ');

  RoleEffect roleEffect = const RoleEffect();

  @override
  Future<RoleEffect> tryRole(
    String serverId,
    String roleId,
    RoleRules rules,
  ) async {
    _note(
      'try role $roleId, may ${_sorted(rules.permissions)}, '
      'always ${_sorted(rules.always)}, never ${_sorted(rules.never)}'
      '${rules.givers == null ? '' : ', givers ${_sorted(rules.givers!)}'}'
      '${rules.protection.isEmpty ? '' : ', protection ${_acts(rules.protection)}'}',
    );
    return roleEffect;
  }

  @override
  Future<void> deleteRole(String serverId, String roleId) async =>
      _save('delete role $roleId');

  @override
  Future<void> setMemberRole(
    String serverId, {
    required String userId,
    required String roleId,
    required bool isGiven,
  }) async => _save('${isGiven ? 'give' : 'take'} $roleId $userId');

  List<PlaceRole> held = [];

  /// Thrown by the next trial of a role in one place.
  ApiException? trialRefusal;

  @override
  Future<List<PlaceRole>> placeRoles(String serverId) async {
    _note('place roles');
    return [...held];
  }

  String _ofRole(PlaceRole role) =>
      '${role.roleId} ${role.userId} only in ${_of(role.place)}';

  @override
  Future<RoleEffect> tryPlaceRole(
    String serverId,
    PlaceRole role, {
    required bool isGiven,
  }) async {
    _note('try ${isGiven ? 'give' : 'take'} ${_ofRole(role)}');
    if (trialRefusal case final refusal?) {
      trialRefusal = null;
      throw refusal;
    }
    return roleEffect;
  }

  @override
  Future<void> setPlaceRole(
    String serverId,
    PlaceRole role, {
    required bool isGiven,
  }) async {
    _save('${isGiven ? 'give' : 'take'} ${_ofRole(role)}');
    isGiven ? held.add(role) : held.remove(role);
  }

  @override
  Future<List<PermissionOverride>> overrides(
    String serverId,
    Place place,
  ) async {
    _note('overrides ${_of(place)}');
    if (unread.contains(place)) throw ApiException.offline;
    return stored[place] ?? const [];
  }

  @override
  Future<Effect> tryOverride(
    String serverId,
    Place place,
    PermissionOverride change,
  ) async {
    _note('try ${_of(place)} ${jsonEncode(change)}');
    return effect;
  }

  @override
  Future<void> saveOverride(
    String serverId,
    Place place,
    PermissionOverride change, {
    required String check,
  }) async {
    _save('save $check ${_of(place)} ${jsonEncode(change)}');
    stored[place] = [
      for (final entry in stored[place] ?? const <PermissionOverride>[])
        if (entry.subject != change.subject) entry,
      if (!change.isEmpty) change,
    ];
  }

  @override
  Future<Effect> tryCopy(
    String serverId,
    Place place, {
    required Place from,
    required bool withPeople,
  }) async {
    _note(
      'try copy ${_of(from)}${withPeople ? ' with people' : ''} to ${_of(place)}',
    );
    return effect;
  }

  @override
  Future<void> saveCopy(
    String serverId,
    Place place, {
    required Place from,
    required bool withPeople,
    required String check,
  }) async => _save(
    'save $check copy ${_of(from)}${withPeople ? ' with people' : ''} '
    'to ${_of(place)}',
  );

  @override
  Future<Effect> tryChannel(String channelId, ChannelChange change) async {
    _note('try $channelId ${jsonEncode(change)}');
    return effect;
  }

  @override
  Future<void> saveChannel(
    String channelId,
    ChannelChange change, {
    String? check,
  }) async => _save('save $check $channelId ${jsonEncode(change)}');

  @override
  Future<void> deleteChannel(String channelId) async =>
      _save('delete channel $channelId');

  @override
  Future<String> createGroup(
    String serverId,
    String name, {
    String? parentId,
  }) async {
    _save(['make group $name', if (parentId != null) 'in $parentId'].join(' '));
    return name;
  }

  @override
  Future<void> renameGroup(
    String serverId,
    String groupId,
    String name,
  ) async => _save('rename group $groupId $name');

  @override
  Future<Effect> tryGroup(
    String serverId,
    String groupId,
    GroupChange change,
  ) async {
    _note('try group $groupId ${jsonEncode(change)}');
    return effect;
  }

  @override
  Future<void> saveGroup(
    String serverId,
    String groupId,
    GroupChange change, {
    String? check,
  }) async => _save('save group $check $groupId ${jsonEncode(change)}');

  @override
  Future<void> deleteGroup(String serverId, String groupId) async =>
      _save('delete group $groupId');

  @override
  Future<void> createSpacer(String serverId, SpacerChange spacer) async =>
      _save('make spacer ${jsonEncode(spacer)}');

  @override
  Future<void> saveSpacer(
    String serverId,
    String spacerId,
    SpacerChange change,
  ) async => _save('save spacer $spacerId ${jsonEncode(change)}');

  @override
  Future<void> deleteSpacer(String serverId, String spacerId) async =>
      _save('delete spacer $spacerId');

  @override
  Future<Reasons> reasons(String channelId, String userId) async {
    _note('why $channelId $userId');
    return whyAnswer;
  }

  @override
  Future<Preview> preview(
    String serverId,
    Subject subject, {
    Place? heldIn,
  }) async {
    _note(
      'preview ${subject.id}'
      '${heldIn == null ? '' : ' only in ${_of(heldIn)}'}',
    );
    return seen;
  }

  List<Timeout> timedOut = [];
  List<Ban> banned = [];
  List<Invite> open = [];

  /// Every entry, the newest first. Pages hold two.
  List<LogEntry> entries = [];

  /// What the log was last narrowed down to.
  String? logPlace;
  DateTime? logSince;

  @override
  Future<List<Timeout>> timeouts(String serverId) async => timedOut;

  @override
  Future<void> timeOut(
    String serverId,
    String userId, {
    required int minutes,
    String reason = '',
  }) async => _save('time out $userId for $minutes: $reason');

  @override
  Future<void> endTimeout(String serverId, String userId) async =>
      _save('end timeout $userId');

  @override
  Future<void> removeMember(String serverId, String userId) async =>
      _save('remove $userId');

  @override
  Future<List<Ban>> bans(String serverId) async => banned;

  @override
  Future<void> ban(
    String serverId,
    String userId, {
    String reason = '',
    int? minutes,
  }) async =>
      _save('ban $userId${minutes == null ? '' : ' for $minutes'}: $reason');

  @override
  Future<void> undoBan(String serverId, String userId) async {
    _save('undo ban $userId');
    banned = [
      for (final ban in banned)
        if (ban.userId != userId) ban,
    ];
  }

  @override
  Future<List<Invite>> invites(String serverId) async => open;

  @override
  Future<void> deleteInvite(String serverId, String inviteId) async {
    _save('delete invite $inviteId');
    open = [
      for (final invite in open)
        if (invite.id != inviteId) invite,
    ];
  }

  @override
  Future<LogPage> log(
    String serverId, {
    String? before,
    String? action,
    String? actorId,
    String? userId,
    String? placeId,
    DateTime? since,
  }) async {
    _note('log $before $action $actorId $userId');
    logPlace = placeId;
    logSince = since;
    final start = entries.indexWhere((entry) => entry.id == before) + 1;
    final rest = entries.skip(start);
    return LogPage([...rest.take(2)], hasMore: rest.length > 2);
  }

  /// The history of everyone. Without [HistoryPage.hasMore], which follows from [historySize].
  HistoryPage past = const HistoryPage();
  int historySize = 50;

  /// Thrown instead of a history.
  ApiException? noHistory;

  @override
  Future<HistoryPage> history(
    String serverId,
    String userId, {
    HistoryKind kind = HistoryKind.everything,
    String? before,
  }) async {
    _note('history $userId ${kind.name} $before');
    if (noHistory case final problem?) throw problem;
    final wanted = [
      for (final event in past.events)
        if (kind == HistoryKind.everything ||
            (kind == HistoryKind.reports) == (event.report != null))
          event,
    ];
    final start = wanted.indexWhere((event) => event.id == before) + 1;
    // As the server does when that event is gone.
    final rest = before != null && start == 0
        ? const <HistoryEvent>[]
        : wanted.skip(start);
    return HistoryPage(
      member: past.member,
      events: [...rest.take(historySize)],
      hasMore: rest.length > historySize,
      people: past.people,
    );
  }

  List<CallLimit> limits = [];

  @override
  Future<List<CallLimit>> callLimits(String channelId) async => limits;

  /// Whose join sound was turned off or allowed, as asked for.
  final joinSoundsOff = <(String, bool)>[];

  @override
  Future<void> setJoinSoundOff(
    String serverId,
    String userId, {
    required bool isOff,
  }) async => joinSoundsOff.add((userId, isOff));

  /// The same for banners.
  final bannersOff = <(String, bool)>[];

  @override
  Future<void> setBannerOff(
    String serverId,
    String userId, {
    required bool isOff,
  }) async => bannersOff.add((userId, isOff));

  @override
  Future<void> setMutedInCall(
    String channelId,
    String userId, {
    required bool isMuted,
  }) async => _limit(channelId, userId, isSet: isMuted, isTakenOut: false);

  @override
  Future<void> setTakenOut(
    String channelId,
    String userId, {
    required bool isTakenOut,
  }) async => _limit(channelId, userId, isSet: isTakenOut, isTakenOut: true);

  @override
  Future<void> setCameraStopped(
    String channelId,
    String userId, {
    required bool isStopped,
  }) async {
    _save('${isStopped ? 'stop' : 'allow'} camera $channelId $userId');
    limits = [
      for (final limit in limits)
        if (limit.userId != userId || !limit.isCameraStopped) limit,
      if (isStopped)
        CallLimit(userId, isTakenOut: false, isCameraStopped: true),
    ];
  }

  void _limit(
    String channelId,
    String userId, {
    required bool isSet,
    required bool isTakenOut,
  }) {
    final what = isTakenOut ? 'removal' : 'mute';
    _save('${isSet ? 'set' : 'end'} $what $channelId $userId');
    limits = [
      for (final limit in limits)
        if (limit.userId != userId || limit.isTakenOut != isTakenOut) limit,
      if (isSet) CallLimit(userId, isTakenOut: isTakenOut),
    ];
  }

  @override
  Future<void> moveToCall(
    String channelId,
    String userId, {
    required String toChannelId,
  }) async => _save('move $userId from $channelId to $toChannelId');

  final Map<String, List<GuestPass>> passes = {};

  /// Whose app shows a guest as "Someone".
  List<String> olderApps = const [];

  /// When the next pass counts from.
  DateTime Function() now = DateTime.now;

  static const guestCode = 'AAAAAAAAAAAAAAAAAAAAAA';

  /// False as on a server from before guests.
  bool knowsGuests = true;

  @override
  Future<List<GuestPass>> guestPasses(String channelId) async {
    _note('passes $channelId');
    if (!knowsGuests) throw const ApiException(ApiProblem.notFound, 'No.');
    return [...?passes[channelId]];
  }

  @override
  Future<NewGuestPass> makeGuestPass(
    String channelId, {
    required int minutes,
    required int maxUses,
    required bool maySpeak,
  }) async {
    _save(
      'make pass $channelId, $minutes minutes, $maxUses, '
      '${maySpeak ? 'may speak' : 'listens'}',
    );
    final all = passes[channelId] ??= [];
    final pass = GuestPass(
      id: 'pass${all.length + 1}',
      madeBy: _server.account.id,
      expiresAt: now().add(Duration(minutes: minutes)),
      maxUses: maxUses,
      maySpeak: maySpeak,
    );
    all.add(pass);
    return NewGuestPass(pass: pass, code: guestCode, olderApps: olderApps);
  }

  @override
  Future<void> endGuestPass(String channelId, String passId) async {
    _save('end pass $channelId $passId');
    passes[channelId]?.removeWhere((pass) => pass.id == passId);
  }
}
