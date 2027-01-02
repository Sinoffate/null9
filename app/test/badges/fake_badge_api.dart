import 'package:null9/api/null9_api.dart';
import 'package:null9/badges/badge_api.dart';
import 'package:null9/reactions/reaction_dialogs.dart' show ChosenEmoji;

import '../fake_null9_api.dart';

/// The badges of one server in memory, as Ann sees them.
class FakeBadgeApi implements BadgeApi {
  FakeBadgeApi(this._server);

  final FakeNull9Api _server;

  /// Whether the server is too old to have any.
  bool isOld = false;
  final List<ServerBadge> made = [];
  final Map<String, List<GivenBadge>> given = {};
  final Map<String, List<BadgeHolder>> holders = {};

  /// The ids of badges that were deleted, though nobody heard of it yet.
  final Set<String> gone = {};

  void _find(String badgeId) {
    if (gone.contains(badgeId)) {
      throw const ApiException(ApiProblem.notFound, 'Not found.');
    }
  }

  /// By person, what can't be given to them again.
  final Map<String, Set<String>> before = {};

  ServerBadge put(String emoji, String name, {bool isGiven = false}) {
    final badge = ServerBadge(
      id: 'b${made.length + 1}',
      symbol: (emoji: emoji, customId: null),
      name: name,
      isGiven: isGiven,
    );
    made.add(badge);
    return badge;
  }

  void putOn(
    String userId,
    ServerBadge badge, {
    BadgeState state = BadgeState.shown,
    String reason = 'For the exit',
    String? by = 'mako',
    String? byName = 'Mako',
  }) => (given[userId] ??= []).add(
    GivenBadge(
      id: badge.id,
      symbol: badge.symbol,
      name: badge.name,
      state: state,
      reason: reason,
      givenBy: by,
      givenByName: byName,
      givenAt: DateTime(2026, 12, 24, 20),
    ),
  );

  void _set(String userId, String badgeId, BadgeState? state) {
    given[userId] = [
      for (final one in given[userId] ?? const <GivenBadge>[])
        if (one.id != badgeId)
          one
        else if (state != null)
          GivenBadge(
            id: one.id,
            symbol: one.symbol,
            name: one.name,
            state: state,
            reason: one.reason,
            givenBy: one.givenBy,
            givenByName: one.givenByName,
            givenAt: one.givenAt,
          ),
    ];
  }

  @override
  Future<List<ServerBadge>> badges(String serverId) async {
    _server.check('badges of $serverId');
    return [...made];
  }

  @override
  Future<ServerBadge> make(
    String serverId,
    ChosenEmoji symbol,
    String name,
  ) async {
    _server.check('make badge ${symbol.customId ?? symbol.emoji} $name');
    if (made.any((one) => one.name.toLowerCase() == name.toLowerCase())) {
      throw const ApiException(
        ApiProblem.conflict,
        'There is already a badge with this name.',
      );
    }
    return put(symbol.emoji, name);
  }

  @override
  Future<void> change(
    String serverId,
    String badgeId,
    ChosenEmoji symbol,
    String name,
  ) async => _server.check(
    'change badge $badgeId ${symbol.customId ?? symbol.emoji} $name',
  );

  @override
  Future<void> delete(String serverId, String badgeId) async {
    _server.check('delete badge $badgeId');
    made.removeWhere((one) => one.id == badgeId);
  }

  @override
  Future<List<BadgeHolder>> people(String serverId, String badgeId) async {
    _server.check('people with $badgeId');
    return [...?holders[badgeId]];
  }

  @override
  Future<PersonBadges?> of(String serverId, String userId) async {
    _server.check('badges of $userId on $serverId');
    if (isOld) return null;
    return PersonBadges([
      ...?given[userId],
    ], givenBefore: before[userId] ?? const {});
  }

  @override
  Future<void> give(
    String serverId,
    String userId,
    String badgeId,
    String reason,
  ) async => _server.check('give $badgeId to $userId: $reason');

  @override
  Future<void> takeAway(String serverId, String userId, String badgeId) async {
    _server.check('take $badgeId from $userId');
    holders[badgeId]?.removeWhere((one) => one.userId == userId);
  }

  @override
  Future<void> show(String badgeId, {required bool isShown}) async {
    _server.check('show $badgeId $isShown');
    _find(badgeId);
    _set('ann', badgeId, isShown ? BadgeState.shown : BadgeState.hidden);
  }

  @override
  Future<void> refuse(String badgeId) async {
    _server.check('refuse $badgeId');
    _find(badgeId);
    _set('ann', badgeId, null);
  }
}
