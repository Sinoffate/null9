import 'package:flutter/foundation.dart';

import '../activity/game_activity.dart' show tidyLine;
import '../api/models.dart' show Json, listOf;

/// The most characters in the name of a game. The server allows no more.
const longestGameName = 80;

/// The most games with news on one server.
const mostNewsGames = 50;

const _largestNumber = 0x7fffffff;

/// What a message says about a game. A stranger wrote the title, so it is shown as it is,
/// without links, mentions, emoji or formatting.
@immutable
class GamePost {
  const GamePost({
    required this.appId,
    required this.name,
    required this.title,
    required this.link,
  });

  GamePost.fromJson(Json json)
    : appId = json['app_id'] as int,
      name = tidyLine(json['name']) ?? 'A game',
      title = tidyLine(json['title'], most: 150) ?? 'News',
      link = json['link'] as String;

  static GamePost? read(Object? json) =>
      json is Json ? GamePost.fromJson(json) : null;

  /// The number of the game at Steam.
  final int appId;

  /// As someone on the server called it.
  final String name;
  final String title;

  /// Where the news is, as the server says. Only [page] may be opened.
  final String link;

  static const _sites = [
    'https://store.steampowered.com/',
    'https://steamcommunity.com/',
  ];

  /// Signs of an address. Without spaces, backslashes and what only looks like something.
  static final _isPlain = RegExp(r"^[A-Za-z0-9\-._~:/?#\[\]@!$&'()*+,;=%]+$");

  /// The page to open. Null if [link] leads anywhere but to Steam. The server checked it too,
  /// but someone may have changed that server.
  Uri? get page => _sites.any(link.startsWith) && _isPlain.hasMatch(link)
      ? Uri.tryParse(link)
      : null;

  /// The game and the title, where there is only room for text.
  String get words => '$name: $title';
}

/// A game whose news go to a channel.
@immutable
class NewsGame {
  const NewsGame({
    required this.id,
    required this.appId,
    required this.name,
    required this.channelId,
    this.onlyUpdates = true,
    this.works,
  });

  NewsGame.fromJson(Json json)
    : id = json['id'] as String,
      appId = json['app_id'] as int,
      name = json['name'] as String,
      channelId = json['channel_id'] as String,
      onlyUpdates = json['only_updates'] as bool,
      works = json['works'] as bool?;

  final String id;

  /// The number of the game at Steam.
  final int appId;
  final String name;
  final String channelId;

  /// Or everything that its maker announces.
  final bool onlyUpdates;

  /// Whether Steam's last answer could be used. Null before the first one.
  final bool? works;

  Uri get page => Uri.https('store.steampowered.com', '/app/$appId');

  @override
  bool operator ==(Object other) =>
      other is NewsGame &&
      other.id == id &&
      other.appId == appId &&
      other.name == name &&
      other.channelId == channelId &&
      other.onlyUpdates == onlyUpdates &&
      other.works == works;

  @override
  int get hashCode =>
      Object.hash(id, appId, name, channelId, onlyUpdates, works);
}

/// The games with news on a server, of the channels that this person sees.
@immutable
class NewsGames {
  const NewsGames({required this.isOn, this.games = const []});

  NewsGames.fromJson(Json json)
    : isOn = json['is_on'] as bool,
      games = listOf(json['games'], NewsGame.fromJson);

  /// Whether the host lets the server ask Steam.
  final bool isOn;
  final List<NewsGame> games;

  @override
  bool operator ==(Object other) =>
      other is NewsGames &&
      other.isOn == isOn &&
      listEquals(other.games, games);

  @override
  int get hashCode => Object.hash(isOn, Object.hashAll(games));
}

final _steamPage = RegExp(
  r'^(?:https?://)?store\.steampowered\.com/app/(\d{1,10})(?:/([^/?#]*))?(?:[/?#].*)?$',
  caseSensitive: false,
);

/// What the address of a game's page at Steam says about it. Null for any other address.
/// Nobody is asked, so [name] is empty if the address has none.
({int number, String name})? readSteamPage(String address) {
  final match = _steamPage.firstMatch(address.trim());
  if (match == null) return null;
  final number = int.parse(match[1]!);
  if (number < 1 || number > _largestNumber) return null;
  return (number: number, name: _nameIn(match[2] ?? ''));
}

String _nameIn(String part) {
  String text;
  try {
    text = Uri.decodeComponent(part);
  } on ArgumentError {
    text = part;
  }
  return tidyLine(text.replaceAll('_', ' '), most: longestGameName) ?? '';
}
