import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// Another server than Null9's gave no answer that the app can use.
class OriginException implements Exception {
  const OriginException();
}

/// What came back, whatever its status is.
class OriginAnswer {
  const OriginAnswer(this.status, this.bytes, this.cookies);

  final int status;
  final Uint8List bytes;
  final List<Cookie> cookies;

  /// The JSON in it, or null if there is none.
  Object? get json {
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }
}

/// Talks to one server that is not Null9's, and can reach no other.
///
/// It follows no redirect, so nothing that it sends can end up elsewhere. The server is not
/// trusted: its answers have a limit in size and time.
class OneOrigin {
  /// Takes only `https://`, a name and perhaps a port.
  OneOrigin(Uri address, {this._timeout = const Duration(seconds: 20)})
    : _origin = _checked(address);

  /// Without the check, for a server on this machine.
  @visibleForTesting
  OneOrigin.unchecked(this._origin, {required this._timeout});

  final Uri _origin;
  final Duration _timeout;
  late final _client = HttpClient()
    ..userAgent = 'Null9'
    ..connectionTimeout = _timeout
    ..maxConnectionsPerHost = 6;

  static Uri _checked(Uri address) {
    if (!address.isScheme('https') ||
        address.host.isEmpty ||
        address.userInfo.isNotEmpty ||
        address.path.isNotEmpty ||
        address.hasQuery ||
        address.hasFragment) {
      // Without the address, which could hold a password.
      throw ArgumentError('Not an HTTPS address of a server alone');
    }
    return address;
  }

  /// Sends one request. [path] and [query] are plain text, which this encodes.
  Future<OriginAnswer> send(
    String method,
    List<String> path, {
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
    List<Cookie> cookies = const [],
    Object? json,
    int limit = 4 * 1024 * 1024,
  }) async {
    final url = _url(path, query);
    HttpClientRequest? request;
    var isLate = false;
    Future<OriginAnswer> ask() async {
      final opened = request = await _client.openUrl(method, url);
      if (isLate) opened.abort();
      opened.followRedirects = false;
      opened.headers.set(HttpHeaders.acceptHeader, 'application/json');
      headers.forEach(opened.headers.set);
      opened.cookies.addAll(cookies);
      if (json != null) {
        opened.headers.contentType = ContentType.json;
        final body = utf8.encode(jsonEncode(json));
        opened.contentLength = body.length;
        opened.add(body);
      } else if (method != 'GET') {
        opened.contentLength = 0;
      }
      final response = await opened.close();
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        bytes.add(chunk);
        if (bytes.length > limit) throw const OriginException();
      }
      return OriginAnswer(
        response.statusCode,
        bytes.takeBytes(),
        response.cookies,
      );
    }

    try {
      return await ask().timeout(_timeout);
    } on Exception {
      // The reason could name the address or what was sent, so it goes no further.
      isLate = true;
      request?.abort();
      throw const OriginException();
    } on StateError {
      // This was closed meanwhile.
      throw const OriginException();
    }
  }

  Uri _url(List<String> path, Map<String, String> query) {
    if (path.any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw ArgumentError('Not a plain path');
    }
    final asked = [
      for (final MapEntry(:key, :value) in query.entries)
        '${_encoded(key)}=${_encoded(value)}',
    ].join('&');
    return Uri.parse(
      '$_origin/${path.map(_encoded).join('/')}'
      '${asked.isEmpty ? '' : '?$asked'}',
    );
  }

  /// Encodes everything but letters, digits and `-._~`. Dart's own ways leave brackets or
  /// write a space as `+`, and Seerr refuses both.
  static String _encoded(String text) => [
    for (final byte in utf8.encode(text))
      if (byte < 0x80 && _plain.hasMatch(String.fromCharCode(byte)))
        String.fromCharCode(byte)
      else
        '%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}',
  ].join();
  static final _plain = RegExp(r'^[A-Za-z0-9\-._~]$');

  void close() => _client.close(force: true);
}
