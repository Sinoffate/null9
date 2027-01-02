import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../api/server_address.dart';
import '../guests/models.dart';
import '../state/settings.dart';

/// What the browser brings back after a sign-in at the login service of [server].
typedef LoginTicket = ({ServerAddress server, String ticket});

/// Invites and guest passes that the system hands over, because someone pressed "I have Null9 already" on
/// the page of a server. Any page or program can do the same, so a link only ever leads to a
/// question, and one that is not exactly one of them does nothing.
///
/// On Android, the browser also comes back here after a sign-in at a login service. That counts
/// only while the app waits for it.
///
/// The other half is `LinkChannel` on Android, and `links` in `linux/runner` and
/// `windows/runner`.
class InviteLinks extends ChangeNotifier {
  /// [arguments] are those that the app was started with.
  InviteLinks(this._settings, {List<String> arguments = const []}) {
    arguments.forEach(open);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') open(call.arguments);
    });
  }

  static const _channel = MethodChannel('null9/links');

  final Settings _settings;
  Invitation? _waiting;
  GuestLink? _waitingPass;

  bool get hasInvite => _waiting != null;

  /// The newest invite that nobody has shown yet, once.
  Invitation? take() {
    final invite = _waiting;
    _waiting = null;
    return invite;
  }

  /// The same for the newest guest pass.
  GuestLink? takePass() {
    final pass = _waitingPass;
    _waitingPass = null;
    return pass;
  }

  final _tickets = StreamController<LoginTicket>.broadcast();
  Stream<LoginTicket> get tickets => _tickets.stream;

  static final _signedIn = RegExp(
    r'^null9://([A-Za-z0-9.:[\]-]{1,260})/signed-in#([A-Za-z0-9_-]{20,200})$',
  );

  void open(Object? link) {
    if (link is! String) return;
    if (_signedIn.firstMatch(link) case final match?) {
      try {
        final server = ServerAddress.parse('https://${match[1]}');
        _tickets.add((server: server, ticket: match[2]!));
      } on FormatException {
        // Not from a server.
      }
      return;
    }
    if (!_settings.triesLater) return;
    if (GuestLink.read(link) case final pass?) {
      _waitingPass = pass;
      return notifyListeners();
    }
    final invite = Invitation.fromLink(link);
    if (invite == null) return;
    _waiting = invite;
    notifyListeners();
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(_tickets.close());
    super.dispose();
  }
}
