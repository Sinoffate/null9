import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'release.dart';

/// The page where people get new versions. Never taken from the network.
const releasesPage = 'https://github.com/Sinoffate/null9/releases';

/// Where a build for trying out updates gets them instead of GitHub. Null in
/// every real release. It is fixed when the app is built, so nothing can change
/// it in an installed app, and the same signature checks apply.
final Uri? testUpdates = _testUpdates.isEmpty ? null : Uri.parse(_testUpdates);
const _testUpdates = String.fromEnvironment('NULL9_TEST_UPDATES');

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.message);

  final String message;
}

abstract interface class ReleaseSource {
  /// The latest published versions, newest first. With [downTo], goes on until
  /// it has every version after that one. Test versions are left out unless
  /// [withTests] asks for them.
  Future<List<Release>> fetch({AppVersion? downTo, bool withTests = false});
}

/// Reads the project's public releases. The request says nothing about the
/// person, their server or the version they have.
class GitHubReleases implements ReleaseSource {
  const GitHubReleases() : _url = null, _timeout = const Duration(seconds: 15);

  @visibleForTesting
  const GitHubReleases.at(Uri this._url, {required this._timeout});

  static const _maxBytes = 1024 * 1024;
  static const _maxNotes = 20000;
  static const _perPage = 10;
  static const _maxPages = 20;

  final Uri? _url;
  final Duration _timeout;

  @override
  Future<List<Release>> fetch({
    AppVersion? downTo,
    bool withTests = false,
  }) async {
    final client = HttpClient()..userAgent = 'Null9';
    try {
      final releases = <Release>[];
      for (var page = 1; page <= _maxPages; page++) {
        final body = await _download(client, page).timeout(_timeout);
        final (found, isLast) = _parse(body, withTests);
        releases.addAll(found);
        if (isLast ||
            downTo == null ||
            found.any((release) => release.version.compareTo(downTo) <= 0)) {
          break;
        }
      }
      return releases..sort((a, b) => b.version.compareTo(a.version));
    } on UpdateCheckException {
      rethrow;
    } on Exception {
      throw const UpdateCheckException(
        'Could not check for updates. Check your connection and try again.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _download(HttpClient client, int page) async {
    final url =
        _url ??
        testUpdates?.resolve('releases') ??
        Uri.https('api.github.com', '/repos/Sinoffate/null9/releases');
    final request = await client.getUrl(
      url.replace(
        queryParameters: {
          'per_page': '$_perPage',
          if (page > 1) 'page': '$page',
        },
      ),
    );
    request.followRedirects = false;
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.github+json',
    );
    final response = await request.close();
    if (response.statusCode == HttpStatus.forbidden ||
        response.statusCode == HttpStatus.tooManyRequests) {
      throw const UpdateCheckException(
        'GitHub is not answering more checks right now. Try again in an hour.',
      );
    }
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Status ${response.statusCode}');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      bytes.add(chunk);
      if (bytes.length > _maxBytes) {
        throw const HttpException('The answer is too long');
      }
    }
    return utf8.decode(bytes.takeBytes());
  }

  /// The releases, and whether there are no more pages.
  static (List<Release>, bool) _parse(String body, bool withTests) {
    final json = jsonDecode(body);
    if (json is! List) throw const FormatException('Expected a list');
    final releases = <Release>[];
    for (final entry in json) {
      if (entry case {
        'tag_name': final String tag,
        'draft': false,
        'prerelease': final bool isPrerelease,
      }) {
        final version = AppVersion.tryParse(tag);
        // GitHub's own mark has to agree with the name.
        if (version == null || version.isTest != isPrerelease) continue;
        if (version.isTest && !withTests) continue;
        releases.add(
          Release(
            version: version,
            label: _date(entry['published_at']),
            notes: _notes(entry['body']),
          ),
        );
      }
    }
    return (releases, json.length < _perPage);
  }

  static String? _date(Object? published) {
    if (published is! String) return null;
    return RegExp(r'^\d{4}-\d{2}-\d{2}').stringMatch(published);
  }

  /// Drops invisible characters that could make text read differently from
  /// what was written.
  static List<Note> _notes(Object? body) {
    if (body is! String) return const [];
    final cut = body.length > _maxNotes ? body.substring(0, _maxNotes) : body;
    return parseNotes(
      cut.replaceAll(
        RegExp(
          r'[\u0000-\u0009\u000B-\u001F\u007F-\u009F'
          r'\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]',
        ),
        '',
      ),
    );
  }
}
