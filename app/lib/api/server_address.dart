import 'package:flutter/foundation.dart';

/// Where a Null9 server is. Always HTTPS, except on this machine.
@immutable
class ServerAddress {
  const ServerAddress._(this._base);

  /// Reads what someone typed. Throws a [FormatException] with a message for
  /// them if it can't be used.
  factory ServerAddress.parse(String typed) {
    final text = typed.trim();
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (uri == null ||
        !_host.hasMatch(uri.host) ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535)) ||
        !const {'', '/'}.contains(uri.path) ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException(
        'Enter a server address like voice.example.org.',
      );
    }
    if (uri.scheme == 'http' && !_thisMachine.contains(uri.host)) {
      throw const FormatException(
        'That address is not protected. It must start with https://.',
      );
    }
    return ServerAddress._(
      Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
      ),
    );
  }

  static const _thisMachine = {'localhost', '127.0.0.1', '::1'};
  static final _host = RegExp(r'^[a-z0-9.:-]+$');

  final Uri _base;

  Uri api(String path, [Map<String, String>? query]) => _base.replace(
    path: '/api/v1$path',
    queryParameters: query == null || query.isEmpty ? null : query,
  );

  /// What the link of an invite opens in a browser.
  Uri get invitePage => _base.replace(path: '/invite');

  /// The same for the link of a guest pass.
  Uri get guestPage => _base.replace(path: '/guest');

  Uri get live => _socket('/live');
  Uri board(String id) => _socket('/boards/$id/live');
  Uri get liveGuest => _socket('/guest/live');
  Uri guestTerminal(String groupId) =>
      _socket('/guest/terminals/$groupId/live');
  Uri terminal(String groupId) => _socket('/terminals/$groupId/live');
  Uri liveNotifications({required bool withStreams}) =>
      _socket('/me/notifications/live')
          .replace(query: withStreams ? 'streams=true' : null);

  Uri _socket(String path) =>
      api(path).replace(scheme: _isPlain ? 'ws' : 'wss');

  /// Its name or address, without a port.
  String get host => _base.host;

  /// The name that security keys are bound to: that of the server whose certificate was
  /// checked. Null where that is not sure, and for an IP address, which can't have keys.
  String? get keyName {
    final isNumber =
        _base.host.contains(':') || RegExp(r'^[0-9.]+$').hasMatch(_base.host);
    return _isPlain || isNumber ? null : _base.host;
  }

  /// The same name, as a smart card signs it. See `CardOrder`.
  String? get cardName {
    final name = keyName?.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    final isRight =
        name != null &&
        name.length <= 253 &&
        RegExp(r'^[a-z0-9._-]+$').hasMatch(name);
    return isRight ? name : null;
  }

  /// As a browser would call the server.
  String get origin => _base.origin;

  /// Its host, and its port if that is not the usual one.
  String get authority => _base.authority;

  bool get _isPlain => _base.scheme == 'http';

  @override
  bool operator ==(Object other) =>
      other is ServerAddress && other._base == _base;

  @override
  int get hashCode => _base.hashCode;

  /// As people write it. [ServerAddress.parse] reads it back.
  @override
  String toString() => _isPlain ? '$_base' : _base.authority;
}

/// An invite as people pass it on: the server's address and a code.
class Invitation {
  const Invitation(this.address, this.code);

  factory Invitation.parse(String typed) {
    final [address, ...rest] = typed.trim().split('#');
    if (rest.length != 1 || rest.single.trim().isEmpty) {
      throw const FormatException(
        'Paste the whole invite, like voice.example.org#code.',
      );
    }
    return Invitation(
      ServerAddress.parse(
        address.replaceFirstMapped(_page, (match) => '${match[1]}'),
      ),
      rest.single.trim(),
    );
  }

  /// Reads a link that the page of an invite gives to the app. Null for anything that is not
  /// exactly one, because any page or program can open such a link.
  static Invitation? fromLink(String link) {
    final match = _link.firstMatch(link);
    if (match == null) return null;
    try {
      return Invitation(ServerAddress.parse('https://${match[1]}'), match[2]!);
    } on FormatException {
      return null;
    }
  }

  /// The page of an invite on a server, for whoever pastes its whole address.
  static final _page = RegExp(r'^(https?://[^/?]+)/invite$');

  static final _link = RegExp(
    r'^null9://([A-Za-z0-9.:[\]-]{1,260})/invite#([A-Za-z0-9_-]{16,64})$',
  );

  final ServerAddress address;
  final String code;

  /// For a browser, which keeps what stands behind the `#` to itself.
  String get link => '${address.invitePage}#$code';

  @override
  String toString() => '$address#$code';
}
