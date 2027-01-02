import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../certificates/card_order.dart';
import '../permissions/parts.dart' show Muted;
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
import 'browser_trip.dart';
import 'login_parts.dart';
import 'models.dart';

/// The part of the account page about the login service of the server. Nothing on a server
/// without one.
class SigningIn extends StatefulWidget {
  const SigningIn({super.key, required this.session, required this.service});

  final Session session;
  final LoginService? service;

  @override
  State<SigningIn> createState() => _SigningInState();
}

class _SigningInState extends State<SigningIn> {
  OwnLogin? _own;
  String? _problem;
  bool _isJustTied = false;
  bool _isOpening = false;
  late final StreamSubscription<void> _reconnections;

  Session get _session => widget.session;

  bool get _isShown =>
      _session.isTied ||
      widget.service != null &&
          _session.loginBrowser != null &&
          _session.triesLater;

  @override
  void initState() {
    super.initState();
    _reconnections = _session.reconnections.listen((_) => _load());
    if (_isShown) unawaited(_load());
  }

  @override
  void didUpdateWidget(SigningIn old) {
    super.didUpdateWidget(old);
    if (old.service?.host != widget.service?.host && _isShown) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    unawaited(_reconnections.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    if (!_isShown) return;
    try {
      _own = await _session.api.ownLogin();
      _problem = null;
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() {});
  }

  Future<void> _tie() async {
    if (_isOpening) return;
    setState(() {
      _isOpening = true;
      _problem = null;
    });
    try {
      final status = await _session.api.twoFactor();
      if (!mounted) return;
      final isTied = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => TieAccount(
          session: _session,
          service: widget.service!,
          status: status,
        ),
      );
      if (isTied ?? false) _isJustTied = true;
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (!mounted) return;
    setState(() => _isOpening = false);
    await _load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) => _isShown
        ? Padding(
            padding: const EdgeInsets.only(bottom: 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: _session.isTied ? _tied(context) : _untied(context),
            ),
          )
        : const SizedBox(),
  );

  List<Widget> _tied(BuildContext context) {
    final name = nameOfLogin(context, widget.service);
    final at = _own?.tiedAt?.toLocal();
    return [
      if (_isJustTied)
        Note(
          icon: Icons.check_circle_outline,
          title: 'Your account is tied.',
          text:
              'Next time, press “Sign in with $name”. Your other devices need '
              'that now.',
        ),
      const PageHeading('Signing in'),
      LoginLine(
        Icons.link,
        'Tied to $name',
        detail:
            '${at == null ? '' : 'Since ${dayInWords(at)}. '}This account has '
            'no Null9 password any more. Change the one you have there, not '
            'here.',
      ),
      const LoginLine(
        Icons.info_outline,
        'To undo this, ask the person who runs the server.',
      ),
    ];
  }

  List<Widget> _untied(BuildContext context) {
    final isLast = _own?.isLastHost ?? false;
    final button = OutlinedButton.icon(
      icon: const Icon(Icons.link),
      label: Text('Tie to ${nameOfLogin(context, widget.service)}'),
      onPressed: _own == null || isLast || _isOpening ? null : _tie,
    );
    return [
      const PageHeading('Signing in'),
      Muted(
        StreamerScope.hidesDetails(context)
            ? 'Streamer mode hides your username and the login service.'
            : 'You sign in with your username, ${_session.account.username}, '
                  'and your Null9 password.',
        size: 16,
      ),
      MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            button,
            if (isLast)
              const LoginLine(
                Icons.info_outline,
                'This is the last account with a password that can host here. '
                "It keeps it, for the day when the login service doesn't "
                'answer. Give it a long password and a second step.',
              ),
          ],
        ),
      ),
      if (_problem case final problem?) Problem(problem),
    ];
  }
}

/// Says what tying the account ends, and does it. Pops true once it is tied.
class TieAccount extends StatefulWidget {
  const TieAccount({
    super.key,
    required this.session,
    required this.service,
    required this.status,
  });

  final Session session;
  final LoginService service;
  final TwoFactorStatus status;

  @override
  State<TieAccount> createState() => _TieAccountState();
}

class _TieAccountState extends State<TieAccount> {
  final _password = TextEditingController();
  final _code = TextEditingController();

  /// Set once the browser is back. The password can still be wrong then.
  LoginInHand? _inHand;
  bool _isBusy = false;
  String? _problem;
  LoginTrouble? _trouble;

  Session get _session => widget.session;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _act() async {
    if (_isBusy) return;
    if (_password.text.isEmpty) {
      return setState(() => _problem = 'Type your Null9 password.');
    }
    setState(() {
      _isBusy = true;
      _problem = null;
      _trouble = null;
    });
    final name = nameOfLogin(context, widget.service);
    try {
      if (_inHand == null) {
        final login = await goThroughBrowser(
          context,
          service: widget.service,
          server: _session.address,
          // This dialog has the address already.
          asks: false,
          nothing: "Your account isn't tied, and nothing has changed.",
          start: () => BrowserTrip.start(
            browser: _session.loginBrowser!,
            server: _session.address,
            service: widget.service,
            begin: (secretHash, back) =>
                _session.api.startOwnLogin(secretHash, back, LoginAim.tie),
          ),
        );
        if (login == null) {
          _trouble = (
            icon: Icons.info_outline,
            title: "Your account isn't tied.",
            text:
                'Nothing has changed. You sign in with your Null9 password as '
                'before.',
          );
        } else {
          _inHand = LoginInHand(login);
        }
      }
      if (_inHand case final inHand? when mounted) {
        final isTied = await _handIn(inHand);
        if (isTied && mounted) return Navigator.pop(context, true);
      }
    } on Exception catch (error) {
      if (!mounted) return;
      _explain(error, name);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<bool> _handIn(LoginInHand inHand) {
    var typed = _code.text.trim();
    return withSecondStep(
      context,
      server: _session.address,
      purpose: CardPurpose.tie,
      action: (proof) {
        // What was typed here goes first.
        final own = proof ?? (typed.isEmpty ? null : CodeProof(typed));
        typed = '';
        return inHand.use(
          (login) =>
              _session.tieAccount(login, password: _password.text, proof: own),
        );
      },
    );
  }

  void _explain(Exception error, String name) {
    if (error case ApiException(problem: ApiProblem.loginHasAccount)) {
      _inHand = null;
      _trouble = (
        icon: Icons.warning_amber_rounded,
        title: 'This login is tied to another account.',
        text:
            'One login has one account. Sign in there with the login that you '
            'want, or ask the person who runs the server.',
      );
      return;
    }
    if (error case ApiException(mayHaveWorked: true)) {
      _problem =
          'The server did not answer, so your account may already be tied. If '
          'you are signed out, sign in at $name.';
      return;
    }
    final trouble = troubleOf(
      error,
      name,
      nothing: "Your account isn't tied, and nothing has changed.",
    );
    if (trouble != null) {
      _inHand = null;
      _trouble = trouble;
    } else {
      _problem = error is ApiException ? explainCode(error) : '$error';
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = nameOfLogin(context, widget.service);
    final account = _session.account;
    final status = widget.status;
    return AlertDialog(
      title: const Text('Tie your account to your login?'),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            MergeSemantics(
              child: Row(
                spacing: 12,
                children: [
                  Avatar(id: account.id, name: account.displayName),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          account.displayName,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        if (!StreamerScope.hidesDetails(context))
                          Muted('${account.username} on ${_session.address}'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            LoginLine(
              Icons.key_outlined,
              'Your Null9 password stops working',
              detail: 'You sign in at $name from then on',
            ),
            const LoginLine(
              Icons.logout,
              'All your other devices are signed out',
              detail: 'This one stays signed in. If you are in a call, it ends',
            ),
            LoginLine(
              Icons.people_outline,
              'Whoever runs $name can get into this account',
              detail: 'If they close your login, you are out of Null9 too',
            ),
            const LoginLine(
              Icons.undo,
              "You can't undo it yourself",
              detail: 'The person who runs this server can',
            ),
            if (_inHand != null)
              const LoginLine(
                Icons.check_circle_outline,
                'You are back from the browser',
              ),
            LabelledField(
              label: 'Your Null9 password, for the last time',
              controller: _password,
              isEnabled: !_isBusy,
              isSecret: true,
              autofillHints: const [AutofillHints.password],
            ),
            if (status.isOn && (status.hasApp || status.devices == 0))
              CodeField(
                controller: _code,
                isEnabled: !_isBusy,
                hasApp: status.hasApp,
                onSubmitted: null,
              ),
            if (_trouble case final trouble?) LoginNote(trouble),
            if (_problem case final problem?) Problem(problem),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isBusy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          icon: Icon(_inHand == null ? Icons.open_in_new : Icons.link),
          label: Text(
            _isBusy
                ? 'One moment…'
                : _inHand == null
                ? 'Open the browser'
                : 'Tie my account',
          ),
          onPressed: _isBusy ? null : _act,
        ),
      ],
    );
  }
}
