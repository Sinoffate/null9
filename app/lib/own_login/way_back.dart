import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../api/server_address.dart';
import '../invites/invite_links.dart';
import '../message_body/message_body.dart' show openInBrowser;
import '../ui/raise_window.dart';
import 'browser_trip.dart';
import 'models.dart';

/// Where the app waits for the ticket of one sign-in.
abstract interface class Doorway {
  WayBack get way;

  /// Completes with the first one.
  Future<String> get ticket;
  void close();
}

/// The browser of this system.
LoginBrowser systemBrowser(InviteLinks links) =>
    defaultTargetPlatform == TargetPlatform.android
    ? LoginBrowser(
        open: openInBrowser,
        wait: (server) async => LinkDoorway(links, server),
      )
    : const LoginBrowser(
        open: openInBrowser,
        wait: PortDoorway.open,
        raise: raiseWindow,
      );

/// What a ticket looks like. Anything else is not from a server.
final _ticket = RegExp(r'^[A-Za-z0-9_-]{20,200}$');

/// A port that only this computer can reach. Any program or page here can send something to
/// it, but the server takes only the right ticket, and only with the app's secret.
class PortDoorway implements Doorway {
  PortDoorway._(this._server) {
    _server.listen(_answer, onError: (_) {});
  }

  static Future<Doorway> open(ServerAddress _) async =>
      PortDoorway._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final _found = Completer<String>();
  Timer? _closing;

  @override
  WayBack get way => WayBack.port(_server.port);

  @override
  Future<String> get ticket => _found.future;

  Future<void> _answer(HttpRequest request) async {
    try {
      final response = request.response;
      response.headers
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Connection', 'close');
      final uri = request.uri;
      // A page elsewhere could give its own name to this address.
      final isHere =
          request.headers.value('host') == '127.0.0.1:${_server.port}';
      final ticket = uri.path == '/' ? uri.queryParameters['ticket'] : null;
      if (!isHere || request.method != 'GET') {
        response.statusCode = HttpStatus.notFound;
      } else if (ticket != null && _ticket.hasMatch(ticket)) {
        // So that the ticket doesn't stay in the address.
        response
          ..statusCode = HttpStatus.seeOther
          ..headers.set('Location', '/done');
        if (!_found.isCompleted) _found.complete(ticket);
      } else if (uri.path == '/done') {
        response.headers
          ..contentType = ContentType.html
          ..set(
            'Content-Security-Policy',
            "default-src 'none'; style-src 'sha256-$_styleHash'; "
                "frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
          );
        response.write(_page);
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    } on Exception {
      // The browser went away.
    }
  }

  /// The browser still has to load the last page.
  @override
  void close() {
    if (_closing != null) return;
    if (_found.isCompleted) {
      _closing = Timer(const Duration(seconds: 5), _stop);
    } else {
      _closing = Timer(Duration.zero, _stop);
    }
  }

  void _stop() => unawaited(_server.close(force: true));

  static final _styleHash = base64.encode(
    sha256.convert(utf8.encode(_style)).bytes,
  );

  static const _style =
      'body{margin:0;padding:48px 24px;background:#fff;color:#14201f;'
      'font:18px/1.5 system-ui,sans-serif}main{max-width:30rem;margin:auto}'
      '@media(prefers-color-scheme:dark){body{background:#122021;color:#eef4f3}}';

  static const _page =
      '<!doctype html><html lang="en"><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width">'
      '<title>Go back to Null9</title><style>$_style</style>'
      '<main><h1>Go back to Null9</h1>'
      '<p>You can close this page.</p></main></html>';
}

/// The app's own link, on Android. Another app could take it, but that has no secret.
class LinkDoorway implements Doorway {
  LinkDoorway(InviteLinks links, ServerAddress server) {
    _tickets = links.tickets.listen((came) {
      if (came.server == server && !_found.isCompleted) {
        _found.complete(came.ticket);
      }
    });
  }

  late final StreamSubscription<LoginTicket> _tickets;
  final _found = Completer<String>();

  @override
  WayBack get way => const WayBack.link();

  @override
  Future<String> get ticket => _found.future;

  @override
  void close() => unawaited(_tickets.cancel());
}
