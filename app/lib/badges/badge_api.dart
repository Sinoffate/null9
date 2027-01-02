import '../api/models.dart';
import '../reactions/reaction_dialogs.dart' show ChosenEmoji;

/// A badge that people on a server made up.
class ServerBadge {
  const ServerBadge({
    required this.id,
    required this.symbol,
    required this.name,
    this.isGiven = false,
  });

  ServerBadge.fromJson(Json json)
    : id = json['id'] as String,
      symbol = _symbolIn(json),
      name = json['name'] as String,
      isGiven = json['is_given'] as bool;

  final String id;
  final ChosenEmoji symbol;

  /// Untrusted, like a message.
  final String name;

  /// Whether anyone was given it. It can't change any more then.
  final bool isGiven;
}

ChosenEmoji _symbolIn(Json json) =>
    (emoji: json['emoji'] as String, customId: json['custom_id'] as String?);

/// Others only ever hear of those that are [shown].
enum BadgeState { waiting, shown, hidden }

/// A badge that someone was given.
class GivenBadge {
  const GivenBadge({
    required this.id,
    required this.symbol,
    required this.name,
    required this.state,
    required this.reason,
    required this.givenAt,
    this.givenBy,
    this.givenByName,
  });

  GivenBadge.fromJson(Json json)
    : id = json['id'] as String,
      symbol = _symbolIn(json),
      name = json['name'] as String,
      state = BadgeState.values.byName(json['state'] as String),
      reason = json['reason'] as String,
      givenBy = json['given_by'] as String?,
      givenByName = json['given_by_name'] as String?,
      givenAt = DateTime.parse(json['given_at'] as String).toLocal();

  /// Of the badge.
  final String id;
  final ChosenEmoji symbol;

  /// This and [reason] are untrusted, like a message.
  final String name;
  final BadgeState state;

  /// What it is for.
  final String reason;

  /// Null once that person deleted their account, as is [givenByName].
  final String? givenBy;
  final String? givenByName;
  final DateTime givenAt;
}

/// The badges of one person on a server.
class PersonBadges {
  const PersonBadges(this.all, {this.givenBefore = const {}});

  PersonBadges.fromJson(Json json)
    : all = listOf(json['badges'], GivenBadge.fromJson),
      givenBefore = {
        for (final id in json['given_before'] as List? ?? const [])
          id as String,
      };

  /// The oldest first.
  final List<GivenBadge> all;

  /// The ids of badges that can't be given to them again. Only for those who may give any.
  final Set<String> givenBefore;
}

/// Someone who was given a badge. Without [givenAt], it is not shown, and nobody may learn why.
class BadgeHolder {
  const BadgeHolder(this.userId, {this.givenAt});

  BadgeHolder.fromJson(Json json)
    : userId = json['user_id'] as String,
      givenAt = switch (json['given_at']) {
        final String time => DateTime.parse(time).toLocal(),
        _ => null,
      };

  final String userId;
  final DateTime? givenAt;
}

/// Everything the app asks of a Null9 server about badges.
///
/// Each call throws an `ApiException` when it does not work out.
abstract interface class BadgeApi {
  /// In the order in which they were made.
  Future<List<ServerBadge>> badges(String serverId);
  Future<ServerBadge> make(String serverId, ChosenEmoji symbol, String name);

  /// Works only until someone is given it.
  Future<void> change(
    String serverId,
    String badgeId,
    ChosenEmoji symbol,
    String name,
  );
  Future<void> delete(String serverId, String badgeId);

  Future<List<BadgeHolder>> people(String serverId, String badgeId);

  /// Null from an older server.
  Future<PersonBadges?> of(String serverId, String userId);
  Future<void> give(
    String serverId,
    String userId,
    String badgeId,
    String reason,
  );
  Future<void> takeAway(String serverId, String userId, String badgeId);

  /// Shows one that this person was given on their profile, or hides it.
  Future<void> show(String badgeId, {required bool isShown});

  /// Refuses one that this person was given, or gives it back. It never comes back.
  Future<void> refuse(String badgeId);
}

/// The same limit for one server as on the server.
const mostBadges = 50;
