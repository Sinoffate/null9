import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'release.dart';

/// The page where people get new versions. Never taken from the network.
const releasesPage = 'https://github.com/Sinoffate/null9/releases';

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.message);

  final String message;
}

abstract interface class ReleaseSource {
  /// Published versions, newest first.
  Future<List<Release>> fetch();
}

/// Reads the project's public releases. The request says nothing about the
/// person, their server or the version they have.
class GitHubReleases implements ReleaseSource {
  const GitHubReleases() : _url = null, _timeout = const Duration(seconds: 15);

  @visibleForTesting
  const GitHubReleases.at(Uri this._url, {required this._timeout});

  static const _maxBytes = 1024 * 1024;
  static const _maxNotes = 20000;

  final Uri? _url;
  final Duration _timeout;

  @override
  Future<List<Release>> fetch() async {
    final client = HttpClient()..userAgent = 'Null9';
    try {
      return _parse(await _download(client).timeout(_timeout));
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

  Future<String> _download(HttpClient client) async {
    final request = await client.getUrl(
      _url ??
          Uri.https('api.github.com', '/repos/Sinoffate/null9/releases', {
            'per_page': '10',
          }),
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

  static List<Release> _parse(String body) {
    final json = jsonDecode(body);
    if (json is! List) throw const FormatException('Expected a list');
    final releases = <Release>[];
    for (final entry in json) {
      if (entry case {
        'tag_name': final String tag,
        'draft': false,
        'prerelease': false,
      }) {
        final version = AppVersion.tryParse(tag);
        if (version == null) continue;
        releases.add(
          Release(
            version: version,
            label: _date(entry['published_at']),
            notes: _notes(entry['body']),
          ),
        );
      }
    }
    return releases..sort((a, b) => b.version.compareTo(a.version));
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
