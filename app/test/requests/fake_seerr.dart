import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:null9/api/one_origin.dart';
import 'package:null9/requests/seerr_api.dart';

/// A server that answers like Seerr 3.5 does.
class FakeSeerr {
  FakeSeerr._(this._server) {
    _server.listen(_answer);
  }

  static Future<FakeSeerr> start() async =>
      FakeSeerr._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  int get port => _server.port;

  /// Whom it lets in, by Plex token.
  final users = {'secret': 7};
  int mediaServerType = 1;

  /// Overrules the status of `POST /auth/plex`.
  int? signInStatus;

  /// Whether it wants its value against forged requests back.
  bool checksForgery = false;

  /// The status and message that a request gets instead of being taken.
  (int, String)? refusal;
  bool approves = false;

  /// Sends everyone elsewhere.
  Uri? redirect;
  final Set<String> sessions = {};
  int _made = 0;
  List<Object?> found = [
    {
      'id': 1,
      'mediaType': 'movie',
      'title': 'A Film',
      'releaseDate': '2026-02-03',
      'overview': 'About a film.',
      'posterPath': '/film.jpg',
    },
    {
      'id': 2,
      'mediaType': 'tv',
      'name': 'A Series',
      'firstAirDate': '2020-01-01',
      'mediaInfo': {'status': 4},
    },
    {'id': 3, 'mediaType': 'person', 'name': 'Someone'},
    {
      'id': 4,
      'mediaType': 'movie',
      'title': 'Here Already',
      'mediaInfo': {'status': 5},
    },
  ];
  final requests = <Map<String, Object?>>[];

  /// The method, address and body of what was asked, and the Plex tokens it got.
  final asked = <String>[];
  final tokens = <String>[];
  final headers = <HttpHeaders>[];

  SeerrApi get api => SeerrApi(
    OneOrigin.unchecked(
      Uri.parse('http://127.0.0.1:${_server.port}'),
      timeout: const Duration(seconds: 2),
    ),
  );

  static Map<String, Object?> _user(int id) => {'id': id, 'displayName': 'Ann'};

  Future<void> _answer(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    asked.add(
      '${request.method} ${request.uri}${body.isEmpty ? '' : ' $body'}',
    );
    headers.add(request.headers);
    final response = request.response;
    if (redirect case final redirect?) {
      response
        ..statusCode = 307
        ..headers.set('location', '$redirect');
      return response.close();
    }
    final session = request.cookies
        .where((cookie) => cookie.name == 'connect.sid')
        .firstOrNull
        ?.value;
    final isIn = sessions.contains(session);
    if (checksForgery) {
      response.headers
        ..add('set-cookie', '_csrf=half; Path=/; HttpOnly')
        ..add('set-cookie', 'XSRF-TOKEN=a%2Fb; Path=/');
    }
    final isForged =
        checksForgery &&
        request.method != 'GET' &&
        (request.headers.value('X-XSRF-TOKEN') != 'a/b' ||
            !request.cookies.any((one) => one.name == '_csrf'));
    final path = request.uri.path.replaceFirst('/api/v1/', '');
    final (int, Object?) answer;
    switch ((request.method, path.split('/'))) {
      case _ when isForged:
        answer = (403, {'message': 'invalid csrf token'});
      case ('GET', ['settings', 'public']):
        answer = (200, {'mediaServerType': mediaServerType});
      case ('POST', ['auth', 'plex']):
        final token = (jsonDecode(body) as Map)['authToken'] as String;
        tokens.add(token);
        final user = users[token];
        if (signInStatus ?? (user == null ? 403 : null) case final status?) {
          answer = (status, {'message': 'Access denied.'});
        } else {
          final made = 's%3A${++_made}';
          sessions.add(made);
          response.headers.add(
            'set-cookie',
            'connect.sid=$made; Path=/; HttpOnly',
          );
          answer = (200, _user(user!));
        }
      case _ when !isIn:
        answer = (403, {'error': 'You do not have permission.'});
      case ('GET', ['auth', 'me']):
        answer = (200, _user(7));
      case ('POST', ['auth', 'logout']):
        sessions.remove(session);
        answer = (200, {'status': 'ok'});
      case ('GET', ['search']):
        // As the real one does.
        final isPlain = !RegExp(r"[!'()*+]").hasMatch(request.uri.query);
        answer = isPlain
            ? (200, {'page': 1, 'totalPages': 1, 'results': found})
            : (400, {'message': 'must be url encoded'});
      case ('GET', ['movie', final id]):
        answer = (200, {'id': int.parse(id), 'title': 'Film $id'});
      case ('GET', ['tv', final id]):
        answer = (
          200,
          {
            'id': int.parse(id),
            'name': 'Series $id',
            'seasons': [
              {'seasonNumber': 0, 'episodeCount': 9},
              for (final number in [1, 2, 3, 4])
                {'seasonNumber': number, 'episodeCount': 8},
            ],
            'mediaInfo': {
              'status': 4,
              'seasons': [
                {'seasonNumber': 1, 'status': 5},
                {'seasonNumber': 2, 'status': 1},
              ],
              'requests': [
                {
                  'status': 1,
                  'seasons': [
                    {'seasonNumber': 2},
                  ],
                },
                {
                  'status': 3,
                  'seasons': [
                    {'seasonNumber': 3},
                  ],
                },
              ],
            },
          },
        );
      case ('POST', ['request']):
        if (refusal case (final status, final message)?) {
          answer = (status, {'message': message});
        } else {
          final sent = jsonDecode(body) as Map<String, Object?>;
          final made = {
            'id': requests.length + 1,
            'type': sent['mediaType'],
            'status': approves ? 2 : 1,
            'media': {'tmdbId': sent['mediaId'], 'status': approves ? 3 : 2},
            'seasons': [
              if (sent['seasons'] case final List<Object?> seasons)
                for (final number in seasons) {'seasonNumber': number},
            ],
          };
          requests.insert(0, made);
          answer = (201, made);
        }
      case ('GET', ['request']):
        final skip = int.parse(request.uri.queryParameters['skip']!);
        answer = (
          200,
          {
            'pageInfo': {'results': requests.length},
            'results': requests.skip(skip).take(20).toList(),
          },
        );
      case ('DELETE', ['request', final id]):
        final one = requests.firstWhere((one) => '${one['id']}' == id);
        if (one['status'] == 1) {
          requests.remove(one);
          answer = (204, null);
        } else {
          answer = (401, {'message': 'You do not have permission.'});
        }
      default:
        answer = (404, null);
    }
    response.statusCode = answer.$1;
    if (answer.$1 != 204) response.write(jsonEncode(answer.$2));
    await response.close();
  }

  Future<void> stop() => _server.close(force: true);
}
