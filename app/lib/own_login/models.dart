import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';

/// The login service that the host of a server has for everything, such as Authentik. See
/// `docs/own-login.md`.
@immutable
class LoginService {
  const LoginService(this.host, {this.isOpen = false});

  /// Null for anything that can't be shown honestly, such as letters that copy others.
  static LoginService? read(Object? answer) => switch (answer) {
    {'host': final String host} when _host.hasMatch(host) => LoginService(
      host,
      isOpen: answer['is_open'] == true,
    ),
    _ => null,
  };

  // Letters outside ASCII come in their `xn--` form.
  static final _host = RegExp(
    r'^(?=.{1,253}$)([a-z0-9._-]*[a-z0-9][a-z0-9._-]*|\[[0-9a-f:.]+\])$',
  );

  final String host;

  /// Whether everyone with a login there can make an account here, without an invite.
  final bool isOpen;

  /// Whether the browser may go to [address]. The server chose it, and it could be a file or
  /// another app.
  bool leadsTo(Uri address) =>
      address.isScheme('https') &&
      address.userInfo.isEmpty &&
      !address.toString().contains(r'\') &&
      (address.host == host || '[${address.host}]' == host);
}

/// What a trip through the browser is for. It counts for nothing else.
@immutable
class LoginAim {
  const LoginAim._(this._name, this.step) : _server = null;

  /// Making someone else the owner of one server.
  const LoginAim.giveServer(String this._server)
    : _name = 'give_server',
      step = 'handing over a server';

  /// Deleting one server.
  const LoginAim.deleteServer(String this._server)
    : _name = 'delete_server',
      step = 'deleting a server';

  static const tie = LoginAim._('tie', 'tying your account');
  static const deleteAccount = LoginAim._(
    'delete_account',
    'deleting your account',
  );
  static const changeSecondStep = LoginAim._(
    'change_second_step',
    'changing your two-factor sign-in',
  );
  static const updateServer = LoginAim._(
    'update_server',
    'updating the server',
  );
  static const startOver = LoginAim._(
    'start_over',
    'starting over with private messages',
  );

  final String _name;
  final String? _server;

  /// What the person does, in words.
  final String step;

  Object toJson() => _server == null ? _name : {_name: _server};
}

/// Where the browser brings the ticket: a port of this computer, or the app's own link.
@immutable
class WayBack {
  const WayBack.port(int this.port);
  const WayBack.link() : port = null;

  final int? port;

  Object toJson() => port == null ? 'android' : {'port': port};
}

/// A sign-in that the browser can go through.
class StartedLogin {
  const StartedLogin(this.attempt, this.address);

  StartedLogin.fromJson(Json json)
    : this(json['attempt'] as String, Uri.parse(json['url'] as String));

  final String attempt;
  final Uri address;
}

/// What the app hands in once the browser is back. Nothing counts without the secret, which
/// never leaves this app before that.
@immutable
class FinishedLogin {
  const FinishedLogin(this.attempt, this._secret, [this._ticket]);

  final String attempt;
  final String _secret;
  final String? _ticket;

  /// For the second time, because a ticket works once.
  FinishedLogin get withoutTicket => FinishedLogin(attempt, _secret);

  Json toJson() => {'attempt': attempt, 'secret': _secret, 'ticket': ?_ticket};

  // Neither may end up in a log.
  @override
  String toString() => 'FinishedLogin($attempt)';
}

/// Hands in a [FinishedLogin] as often as it takes, such as again with the second step.
class LoginInHand {
  LoginInHand(this._login);

  FinishedLogin _login;

  Future<T> use<T>(Future<T> Function(FinishedLogin login) send) async {
    try {
      return await send(_login);
    } on ApiException catch (error) {
      // The server has it by now, and takes the ticket only once.
      if (!error.isPassing) _login = _login.withoutTicket;
      rethrow;
    }
  }
}

/// The account that someone wants to have on a server.
class Newcomer {
  const Newcomer({
    required this.username,
    this.displayName,
    this.invite,
    this.knowsChecks = false,
  });

  final String username;
  final String? displayName;
  final String? invite;

  /// Whether this app has the pages for the checks for new members.
  final bool knowsChecks;

  Json toJson() => {
    'username': username,
    'display_name': ?displayName,
    'invite': ?invite,
    if (knowsChecks) 'knows_checks': true,
  };
}

/// Shows that it is really the person who asks for a serious step.
@immutable
sealed class Identity {
  const Identity();

  Json toJson();
}

class Password extends Identity {
  const Password(this.text);

  final String text;

  @override
  Json toJson() => {'password': text};

  @override
  String toString() => 'Password';
}

/// For an account that is tied, and so has no password.
class FreshSignIn extends Identity {
  const FreshSignIn(this.login);

  final FinishedLogin login;

  @override
  Json toJson() => {'fresh_sign_in': login.toJson()};
}

/// How the person's own sign-in stands.
class OwnLogin {
  const OwnLogin({this.tiedAt, this.isLastHost = false, this.restsAt});

  OwnLogin.fromJson(Json json)
    : this(
        tiedAt: _time(json['tied_at']),
        isLastHost: json['is_last_host'] as bool,
        restsAt: _time(json['rests_at']),
      );

  final DateTime? tiedAt;

  /// Whether this is the only account that can host and has a password, so it can't be tied.
  final bool isLastHost;

  /// Set in the last hour before the server pauses for them.
  final DateTime? restsAt;

  static DateTime? _time(Object? time) =>
      time == null ? null : DateTime.parse(time as String);
}

/// Someone whose account depends on the login service.
class TiedAccount {
  const TiedAccount({
    required this.userId,
    required this.username,
    required this.tiedAt,
    this.isResting = false,
  });

  TiedAccount.fromJson(Json json)
    : this(
        userId: json['user_id'] as String,
        username: json['username'] as String,
        tiedAt: DateTime.parse(json['tied_at'] as String),
        isResting: json['is_resting'] as bool,
      );

  final String userId;
  final String username;
  final DateTime tiedAt;
  final bool isResting;
}
