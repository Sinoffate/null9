import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../api/one_origin.dart';

/// Something did not work at Seerr. [message] is for the person.
class SeerrProblem implements Exception {
  const SeerrProblem(this.message);

  final String message;
}

/// Seerr no longer knows the session.
class SeerrSignedOut extends SeerrProblem {
  const SeerrSignedOut() : super('Seerr signed you out. Try again.');
}

/// Seerr refused the Plex token for a reason that it does not tell.
class SeerrRefusedToken extends SeerrProblem {
  const SeerrRefusedToken()
    : super(
        "Seerr couldn't sign you in with Plex. Whoever runs it can see why in its log.",
      );
}

/// How much of a film, series or season the Plex server has.
enum Stock { none, asked, coming, partly, there, blocked }

/// A film or a series.
class MediaTitle {
  const MediaTitle({
    required this.isFilm,
    required this.id,
    required this.name,
    this.year = '',
    this.about = '',
    this.poster,
    this.stock = Stock.none,
  });

  final bool isFilm;

  /// Its number at TMDB, the film database that Seerr uses.
  final int id;
  final String name;
  final String year;
  final String about;

  /// The name of its picture, which [SeerrApi.poster] loads.
  final String? poster;
  final Stock stock;

  MediaTitle withStock(Stock stock) => MediaTitle(
    isFilm: isFilm,
    id: id,
    name: name,
    year: year,
    about: about,
    poster: poster,
    stock: stock,
  );
}

typedef Season = ({int number, int episodes, Stock stock});

typedef TitlePage = ({List<MediaTitle> titles, bool hasMore});

/// How far a request is.
enum Progress { waiting, declined, failed, coming, partly, there, gone }

/// Something that the person asked for.
typedef MediaRequest = ({
  int id,
  bool isFilm,
  int titleId,
  List<int> seasons,
  Progress progress,
});

typedef RequestPage = ({List<MediaRequest> requests, int total});

/// Whom Seerr takes the person for.
typedef SeerrUser = ({int id, String name});

/// Talks to one Seerr, and to nothing else. Nothing that it answers is trusted.
class SeerrApi {
  SeerrApi(this._origin);

  final OneOrigin _origin;

  /// Only what Seerr itself needs back: the session, and its protection against forged
  /// requests, which a host can turn on.
  final Map<String, String> _cookies = {};
  static const _session = 'connect.sid', _forged = 'XSRF-TOKEN';
  static const _names = {_session, _forged, '_csrf'};
  static final _printable = RegExp(r'^[\x21-\x7E]{1,4096}$');

  /// What stands for the person at this Seerr, or null while they are not signed in.
  String? get session => _cookies[_session];
  set session(String? value) {
    if (value != null && _printable.hasMatch(value)) {
      _cookies[_session] = value;
    } else {
      _cookies.remove(_session);
    }
  }

  /// Makes sure that this looks like a Seerr with Plex, before it gets a token. That proves
  /// nothing about who runs it.
  Future<void> check() async {
    final answer = await _send('GET', ['settings', 'public']);
    switch (answer.json) {
      case {'mediaServerType': 1} when answer.status == 200:
        return;
      case {'mediaServerType': 2 || 3} when answer.status == 200:
        throw const SeerrProblem(
          'This Seerr does not work with Plex. Null9 needs one that does.',
        );
      case {'mediaServerType': _} when answer.status == 200:
        throw const SeerrProblem(
          'This Seerr is not set up yet. Whoever runs it has to do that first.',
        );
    }
    throw _notSeerr(answer.status);
  }

  /// Sends the person's Plex [token] to Seerr. Only after they agreed to its address, as
  /// decision 0019 says.
  Future<SeerrUser> signIn(String token) async {
    session = null;
    final answer = await _send(
      'POST',
      ['auth', 'plex'],
      json: {'authToken': token},
    );
    if (answer.status == 403) {
      throw const SeerrProblem(
        'Seerr does not let your Plex account in. Whoever runs it has to share the Plex '
        'server with that account, and let new people sign in to Seerr.',
      );
    }
    final user = _user(answer.json);
    if (answer.status == 200 && user != null && session != null) return user;
    if (answer.status == 401 || answer.status == 500) {
      throw const SeerrRefusedToken();
    }
    throw _notSeerr(answer.status);
  }

  Future<SeerrUser> me() async {
    final answer = await _send('GET', ['auth', 'me']);
    if (answer.status == 401 || answer.status == 403) {
      throw const SeerrSignedOut();
    }
    final user = _user(answer.json);
    if (answer.status == 200 && user != null) return user;
    throw _notSeerr(answer.status);
  }

  /// Ends the session at Seerr. It keeps the Plex token.
  Future<void> signOut() async {
    try {
      await _send('POST', ['auth', 'logout']);
    } finally {
      session = null;
    }
  }

  Future<TitlePage> search(String words, {int page = 1}) async {
    final answer = await _ask(
      'GET',
      ['search'],
      query: {'query': words, 'page': '$page'},
    );
    if (answer.json
        case {
          'results': final List<Object?> found,
          'totalPages': final int pages,
        }
        when answer.status == 200) {
      return (
        titles: [for (final one in found.take(100)) ?_found(one)],
        hasMore: page < pages && found.isNotEmpty,
      );
    }
    throw _notSeerr(answer.status);
  }

  Future<MediaTitle> title({required bool isFilm, required int id}) async {
    final answer = await _ask('GET', [isFilm ? 'movie' : 'tv', '$id']);
    final title = _title(answer.json, isFilm: isFilm);
    if (answer.status == 200 && title != null) return title;
    throw _notSeerr(answer.status);
  }

  /// The seasons of a series, without its specials.
  Future<List<Season>> seasons(int id) async {
    final answer = await _ask('GET', ['tv', '$id']);
    if (answer.json case {'seasons': final List<Object?> all}
        when answer.status == 200) {
      final stock = _seasonStock(answer.json);
      return [
        for (final one in all.take(500))
          if (one case {'seasonNumber': final int number} when number > 0)
            (
              number: number,
              episodes: switch (one['episodeCount']) {
                final int count => count,
                _ => 0,
              },
              stock: stock[number] ?? Stock.none,
            ),
      ];
    }
    throw _notSeerr(answer.status);
  }

  /// Asks for a film, or for [seasons] of a series. Answers whether it was approved at once.
  Future<bool> ask(MediaTitle title, {List<int> seasons = const []}) async {
    final answer = await _ask(
      'POST',
      ['request'],
      json: {
        'mediaType': title.isFilm ? 'movie' : 'tv',
        'mediaId': title.id,
        if (!title.isFilm) 'seasons': seasons,
      },
    );
    switch (answer.status) {
      case 201:
        return switch (answer.json) {
          {'status': 2 || 5} => true,
          _ => false,
        };
      case 202 || 409:
        throw const SeerrProblem('Someone has asked for that already.');
      case 403:
        // Seerr gives the reason only in words.
        final why = switch (answer.json) {
          {'message': final String why} => why.toLowerCase(),
          _ => '',
        };
        throw SeerrProblem(
          why.contains('quota')
              ? 'You have asked for as many ${title.isFilm ? 'films' : 'seasons'} as you '
                    'can for now. Seerr lets you ask again later.'
              : why.contains('blocklist') || why.contains('blacklist')
              ? 'Whoever runs this Seerr has blocked this title.'
              : 'Seerr does not let you ask for this. Whoever runs it can change that.',
        );
    }
    throw _notSeerr(answer.status);
  }

  /// What [user] asked for, the newest first.
  Future<RequestPage> requests(SeerrUser user, {int skip = 0}) async {
    final answer = await _ask(
      'GET',
      ['request'],
      query: {
        'take': '20',
        'skip': '$skip',
        'sort': 'added',
        'requestedBy': '${user.id}',
      },
    );
    if (answer.json
        case {
          'results': final List<Object?> found,
          'pageInfo': {'results': final int total},
        }
        when answer.status == 200) {
      return (
        requests: [for (final one in found.take(20)) ?_request(one)],
        total: total,
      );
    }
    throw _notSeerr(answer.status);
  }

  /// Takes back a request that nobody has decided on.
  Future<void> takeBack(MediaRequest request) async {
    final answer = await _ask('DELETE', ['request', '${request.id}']);
    switch (answer.status) {
      case 204 || 404:
        return;
      case 401 || 403:
        throw const SeerrProblem(
          'Someone has decided on this request, so it can no longer be taken back.',
        );
    }
    throw _notSeerr(answer.status);
  }

  /// The picture called [name]. Seerr passes it on, so nobody else is contacted.
  Future<Uint8List> poster(String name) async {
    final answer = await _origin.send(
      'GET',
      ['imageproxy', 'tmdb', 't', 'p', 'w300_and_h450_face', name],
      headers: {HttpHeaders.acceptHeader: 'image/*'},
      limit: 2 * 1024 * 1024,
    );
    if (answer.status != 200) throw const OriginException();
    return answer.bytes;
  }

  void close() => _origin.close();

  /// Like [_send], for what needs the session. Seerr answers the same to someone who is not
  /// signed in and to someone who may not do this, so it is asked which one it is.
  Future<OriginAnswer> _ask(
    String method,
    List<String> path, {
    Map<String, String> query = const {},
    Object? json,
  }) async {
    final answer = await _send(method, path, query: query, json: json);
    if (answer.status == 401 || answer.status == 403) await me();
    return answer;
  }

  Future<OriginAnswer> _send(
    String method,
    List<String> path, {
    Map<String, String> query = const {},
    Object? json,
  }) async {
    try {
      final answer = await _origin.send(
        method,
        ['api', 'v1', ...path],
        query: query,
        headers: {if (method != 'GET') 'X-XSRF-TOKEN': ?_plainForged()},
        cookies: [
          for (final MapEntry(:key, :value) in _cookies.entries)
            Cookie(key, value),
        ],
        json: json,
      );
      for (final cookie in answer.cookies) {
        if (_names.contains(cookie.name) && _printable.hasMatch(cookie.value)) {
          _cookies[cookie.name] = cookie.value;
        }
      }
      return answer;
    } on OriginException {
      throw const SeerrProblem(
        'Seerr could not be reached. Check your connection, or try again later.',
      );
    }
  }

  String? _plainForged() {
    try {
      final plain = Uri.decodeComponent(_cookies[_forged] ?? '');
      return _printable.hasMatch(plain) ? plain : null;
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }

  static SeerrProblem _notSeerr(int status) => SeerrProblem(
    'Seerr gave an answer that Null9 does not understand ($status). Try again later.',
  );

  static SeerrUser? _user(Object? json) => switch (json) {
    {'id': final int id} when id > 0 => (
      id: id,
      name: switch (json['displayName']) {
        final String name => _plain(name, 100),
        _ => '',
      },
    ),
    _ => null,
  };

  static MediaTitle? _found(Object? one) => switch (one) {
    {'mediaType': 'movie'} => _title(one, isFilm: true),
    {'mediaType': 'tv'} => _title(one, isFilm: false),
    // Also people and collections.
    _ => null,
  };

  static final _poster = RegExp(r'^/([A-Za-z0-9_-]{1,100}\.(jpg|png|webp))$');
  static final _year = RegExp(r'^[0-9]{4}');

  static MediaTitle? _title(Object? json, {required bool isFilm}) {
    if (json is! Map || json['id'] is! int || json['id'] as int <= 0) {
      return null;
    }
    String text(String key) => switch (json[key]) {
      final String text => text,
      _ => '',
    };
    final name = _plain(text(isFilm ? 'title' : 'name'), 200);
    return MediaTitle(
      isFilm: isFilm,
      id: json['id'] as int,
      name: name.isEmpty ? 'Without a name' : name,
      year:
          _year.stringMatch(text(isFilm ? 'releaseDate' : 'firstAirDate')) ??
          '',
      about: _plain(text('overview'), 1000),
      poster: _poster.firstMatch(text('posterPath'))?[1],
      stock: switch (json['mediaInfo']) {
        {'status': final int status} => _stock(status),
        _ => Stock.none,
      },
    );
  }

  static Stock _stock(int status) => switch (status) {
    2 => Stock.asked,
    3 => Stock.coming,
    4 => Stock.partly,
    5 => Stock.there,
    6 => Stock.blocked,
    _ => Stock.none,
  };

  static Map<int, Stock> _seasonStock(Object? series) {
    final stock = <int, Stock>{};
    if (series case {'mediaInfo': final Map<Object?, Object?> info}) {
      if (info['requests'] case final List<Object?> requests) {
        for (final request in requests) {
          // 1 waits for someone, and 2 was approved.
          if (request case {
            'status': 1 || 2,
            'seasons': final List<Object?> seasons,
          }) {
            for (final season in seasons) {
              if (season case {'seasonNumber': final int number}) {
                stock[number] = Stock.asked;
              }
            }
          }
        }
      }
      if (info['seasons'] case final List<Object?> seasons) {
        for (final season in seasons) {
          if (season
              case {
                'seasonNumber': final int number,
                'status': final int status,
              }
              when _stock(status) != Stock.none) {
            stock[number] = _stock(status);
          }
        }
      }
    }
    return stock;
  }

  static MediaRequest? _request(Object? one) {
    if (one
        case {
          'id': final int id,
          'type': final String type,
          'status': final int status,
          'media': {'tmdbId': final int titleId, 'status': final int stock},
        }
        when id > 0 && titleId > 0) {
      return (
        id: id,
        isFilm: type == 'movie',
        titleId: titleId,
        seasons: [
          if (one['seasons'] case final List<Object?> seasons)
            for (final season in seasons.take(500))
              if (season case {'seasonNumber': final int number}) number,
        ]..sort(),
        progress: switch (status) {
          1 => Progress.waiting,
          3 => Progress.declined,
          4 => Progress.failed,
          _ => switch (stock) {
            4 => Progress.partly,
            5 => Progress.there,
            7 => Progress.gone,
            _ => Progress.coming,
          },
        },
      );
    }
    return null;
  }

  /// Text that can't do more than be read: no line breaks, nothing invisible that turns the
  /// reading direction around, and no more than [most] characters.
  static String _plain(String text, int most) {
    final plain = text
        .replaceAll(
          RegExp(
            '[\u0000-\u001F\u007F-\u009F\u200E\u200F\u2028-\u202E\u2066-\u2069]',
          ),
          ' ',
        )
        .trim()
        .characters;
    return plain.length <= most ? '$plain' : '${plain.take(most)}…';
  }
}
