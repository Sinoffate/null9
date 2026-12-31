import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';

/// Someone in one of the [FriendLists].
@immutable
class Friend {
  const Friend({
    required this.id,
    required this.username,
    required this.displayName,
  });

  Friend.fromJson(Json json)
    : id = json['id'] as String,
      username = json['username'] as String,
      displayName = json['display_name'] as String;

  final String id;
  final String username;

  /// As the server last said. A server that both are on may know a newer one.
  final String displayName;
}

@immutable
class FriendLists {
  const FriendLists({
    this.friends = const [],
    this.received = const [],
    this.sent = const [],
  });

  FriendLists.fromJson(Json json)
    : friends = _people(json['friends']),
      received = _people(json['received']),
      sent = _people(json['sent']);

  static List<Friend> _people(Object? json) => [
    for (final one in json! as List<Object?>) Friend.fromJson(one! as Json),
  ];

  final List<Friend> friends;

  /// Those who wait for this person's answer.
  final List<Friend> received;

  /// Those who were asked. The server never says that one of them said no.
  final List<Friend> sent;
}

/// How this person stands with someone.
enum Friendship { none, sent, received, friends }

/// The friends of the person who is signed in, on every server of the address.
class Friends extends ChangeNotifier {
  Friends(this._api);

  final Null9Api _api;
  FriendLists? _lists;
  ApiException? _problem;
  bool _isWanted = false;
  bool _isLoading = false;
  bool _isStale = false;
  bool _isDisposed = false;

  /// Null until they have loaded, and on a server that is too old for friends.
  FriendLists? get lists => _lists;

  /// Why they are not here yet.
  ApiException? get problem => _problem;

  /// Whether the server knows friends, as far as this app has heard.
  bool get isKnown =>
      _lists != null ||
      _problem != null && _problem!.problem != ApiProblem.notFound;

  /// Loads them once somebody looks at them.
  void want() {
    if (_isWanted) return;
    _isWanted = true;
    unawaited(load());
  }

  /// Something may have changed on the server.
  void changed() {
    if (_isWanted) unawaited(load());
  }

  Future<void> load() async {
    if (_isLoading) {
      _isStale = true;
      return;
    }
    _isLoading = true;
    do {
      _isStale = false;
      try {
        _lists = await _api.friends();
        _problem = null;
      } on ApiException catch (error) {
        // What was there before is still more useful than nothing.
        _problem = error;
      }
      if (_isDisposed) return;
    } while (_isStale);
    _isLoading = false;
    notifyListeners();
  }

  Friendship withPerson(String userId) {
    bool isIn(List<Friend>? people) =>
        people?.any((one) => one.id == userId) ?? false;
    if (isIn(_lists?.friends)) return Friendship.friends;
    if (isIn(_lists?.received)) return Friendship.received;
    return isIn(_lists?.sent) ? Friendship.sent : Friendship.none;
  }

  /// Asks someone, or accepts their request.
  Future<void> add(String userId) async {
    await _api.addFriend(userId);
    await load();
  }

  /// Ends a friendship, deletes a request or takes one back.
  Future<void> remove(String userId) async {
    await _api.removeFriend(userId);
    await load();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
