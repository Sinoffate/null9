import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/host_info.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../certificates/card_order.dart';
import '../help/help_before_sign_in.dart';
import '../help/help_view.dart';
import '../invites/invite_links.dart';
import '../invites/invite_question.dart';
import '../own_login/login_parts.dart';
import '../own_login/models.dart';
import '../state/app_model.dart';
import '../theme/palette.dart';
import '../two_factor/device_proof.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
import '../updates/update_question.dart';
import '../updates/updates_view.dart';
import 'host_panel.dart';
import 'parts.dart';

/// Signing in, or making an account: with an invite, or as the first on a new server.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, required this.app, this.links});

  final AppModel app;
  final InviteLinks? links;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final form = SafeArea(
      top: false,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 448),
            child: _Form(app: app, links: links),
          ),
        ),
      ),
    );
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 900
            ? Row(
                children: [
                  Expanded(
                    child: ColoredBox(
                      color: palette.list,
                      child: const Center(child: Mark()),
                    ),
                  ),
                  SizedBox(width: 640, child: form),
                ],
              )
            : Column(
                children: [
                  Container(
                    width: double.infinity,
                    color: palette.list,
                    alignment: Alignment.center,
                    padding: EdgeInsets.fromLTRB(
                      20,
                      20 + MediaQuery.paddingOf(context).top,
                      20,
                      20,
                    ),
                    child: const Mark(width: 120),
                  ),
                  Expanded(child: form),
                ],
              ),
      ),
    );
  }
}

/// Making an account takes two steps, because only the invite says which server to ask who
/// runs it. A server without accounts leads to [setUp] instead, from either way in.
/// An account with two-factor sign-in also asks for a [code], a security key or a
/// smart card.
///
/// On a server with a login service, someone can find out there that [noAccount] is tied to
/// their login. A [hostCode] gets them back into one after the host changed the service.
enum _Step { signIn, code, invite, register, setUp, noAccount, hostCode }

class _Form extends StatefulWidget {
  const _Form({required this.app, required this.links});

  final AppModel app;
  final InviteLinks? links;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  final _address = TextEditingController();
  final _invite = TextEditingController();
  final _code = TextEditingController();
  final _secondStep = TextEditingController();
  final _displayName = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _hostCode = TextEditingController();
  _Step _step = _Step.signIn;

  /// What the server asks for in [_Step.code]. Null from one that knows only codes.
  SecondStep? _asked;

  /// The same, until its challenges are used. Each is good for one try only.
  SecondStep? _unused;

  /// What the person chose to use.
  ProofDevice? _device;

  /// The invite that a link brought, until the person leaves [_Step.invite].
  Invitation? _linked;

  /// What the invite led to. Set in the last step.
  Invitation? _invitation;
  HostInfo _host = HostInfo.nothing;

  /// The server without accounts, and the step that led to it. Set in [_Step.setUp].
  ServerAddress? _newServer;
  _Step _cameFrom = _Step.signIn;

  /// The login service of the server at this address, once that said so.
  ({ServerAddress address, HostInfo host, LoginService service})? _offer;

  /// Counts the questions for it, so that an old answer doesn't count.
  int _look = 0;

  /// What the browser brought back, as long as something is missing for it.
  LoginInHand? _inHand;
  LoginTrouble? _trouble;

  /// Whether a new account gets a password, though there is a login service.
  bool _wantsPassword = false;
  bool _showsPassword = false;
  bool _isBusy = false;
  String? _problem;

  /// The title of an answer about it.
  String? _helpful;

  @override
  void initState() {
    super.initState();
    widget.links?.addListener(_takeLink);
    _takeLink();
    if (widget.app.loginToOffer case (:final address, needsCode: _)
        when widget.app.offersLogins) {
      _address.text = '$address';
      unawaited(_lookForLogin());
    }
  }

  /// Asks the server at the address that was typed whether it has a login service.
  Future<void> _lookForLogin() async {
    if (!widget.app.offersLogins) return;
    final ServerAddress address;
    try {
      address = ServerAddress.parse(_address.text);
    } on FormatException {
      return _forgetOffer();
    }
    if (address == _offer?.address) return;
    _forgetOffer();
    final look = _look;
    try {
      final host = await widget.app.about(address);
      if (!mounted || look != _look) return;
      if (host.loginService case final service? when !host.needsSetup) {
        setState(
          () => _offer = (address: address, host: host, service: service),
        );
      }
    } on ApiException {
      // The button says what is wrong with the address.
    }
  }

  void _forgetOffer() {
    _look++;
    if (_offer != null && mounted) setState(() => _offer = null);
  }

  /// Goes through the browser, and signs in with what comes back. A [newcomer] gets an
  /// account.
  Future<void> _useLogin({Newcomer? newcomer}) async {
    final offer = _offer;
    if (_isBusy || offer == null) return;
    setState(() {
      _isBusy = true;
      _problem = null;
      _trouble = null;
    });
    try {
      final login = await goThroughBrowser(
        context,
        service: offer.service,
        server: offer.address,
        start: () => widget.app.startLogin(
          offer.address,
          offer.service,
          newcomer: newcomer,
        ),
      );
      if (login != null) {
        _inHand = LoginInHand(login);
        await _handIn(newcomer: newcomer);
      }
    } on ApiException catch (error) {
      _onLoginError(error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Future<void> _handIn({Newcomer? newcomer, Proof? proof}) => _inHand!.use(
    (login) => widget.app.signInWithLogin(
      _offer!.address,
      login,
      newcomer: newcomer,
      code:
          _step == _Step.hostCode ||
              _step == _Step.code && _cameFrom == _Step.hostCode
          ? _hostCodeText
          : null,
      proof: proof,
    ),
  );

  String get _hostCodeText => _hostCode.text.replaceAll(RegExp(r'[\s-]'), '');

  Newcomer get _newcomer {
    final displayName = _displayName.text.trim();
    return Newcomer(
      username: _username.text.trim().toLowerCase(),
      displayName: displayName.isEmpty ? null : displayName,
      invite: _invitation?.code,
    );
  }

  void _onLoginError(ApiException error) {
    if (!mounted) return;
    final name = nameOfLogin(context, _offer?.service);
    switch (error.problem) {
      case ApiProblem.codeNeeded:
        _cameFrom = _step;
        _secondStep.clear();
        _asked = _unused = error.secondStep;
        _step = _Step.code;
      case ApiProblem.noAccount:
        _inHand = null;
        _step = _Step.noAccount;
      case ApiProblem.usernameTaken when _inHand != null:
        _problem = 'Someone took this name just now. Choose another one.';
      case ApiProblem.hostCodeWrong:
        _problem = "This code doesn't work. Check it, or ask for a new one.";
      case ApiProblem.loginHasAccount:
        _inHand = null;
        _trouble = (
          icon: Icons.warning_amber_rounded,
          title: 'This login is tied to another account.',
          text:
              '${_step == _Step.hostCode ? 'Your code still works. ' : ''}'
              'Sign in there with the login that you want, or ask the person '
              'who runs the server.',
        );
      case _:
        _trouble = troubleOf(error, name);
        // That one is over, whatever is still missing.
        if (error.problem == ApiProblem.loginOver) {
          _inHand = null;
          if (_step == _Step.code) _step = _cameFrom;
        }
        if (_trouble == null) {
          _problem = _step == _Step.code ? explainCode(error) : error.message;
        }
    }
  }

  /// Shows which server the invite of a link is for. The person still has to go on.
  void _takeLink() {
    if (_isBusy) return;
    final invite = widget.links?.take();
    if (invite == null) return;
    _invite.text = '$invite';
    setState(() {
      _linked = invite;
      _step = _Step.invite;
      _problem = null;
    });
  }

  @override
  void dispose() {
    widget.links?.removeListener(_takeLink);
    for (final field in [
      _address,
      _invite,
      _code,
      _secondStep,
      _displayName,
      _username,
      _password,
      _hostCode,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _enter() async {
    if (_isBusy) return;
    if (_step == _Step.hostCode && _hostCodeText.length < 32) {
      return setState(() => _problem = 'The code is longer than this.');
    }
    // Everything that is asked before the browser opens is there.
    if (_inHand == null) {
      if (_step == _Step.hostCode) return _useLogin();
      if (_isWithLogin) return _useLogin(newcomer: _newcomer);
    }
    setState(() {
      _isBusy = true;
      _problem = null;
      _trouble = null;
      _helpful = null;
    });
    try {
      final username = _username.text.trim().toLowerCase();
      switch (_step) {
        case _Step.signIn:
          final address = ServerAddress.parse(_address.text);
          // Asked first, so that a new server gets no password before its owner knows.
          if ((await widget.app.about(address)).needsSetup) {
            _startSetup(address);
          } else {
            await widget.app.signIn(
              address,
              username: username,
              password: _password.text,
            );
          }
        case _Step.code:
          final address = _inHand == null
              ? ServerAddress.parse(_address.text)
              : _offer!.address;
          // An empty code means the key or card, for whoever has one.
          final withDevice =
              _devices.isNotEmpty && _secondStep.text.trim().isEmpty;
          final proof = withDevice
              ? await _useDevice(address, username)
              : CodeProof(_secondStep.text);
          if (proof != null && _inHand != null) {
            await _handIn(
              newcomer: _cameFrom == _Step.register ? _newcomer : null,
              proof: proof,
            );
          } else if (proof != null) {
            await widget.app.signIn(
              address,
              username: username,
              password: _password.text,
              proof: proof,
            );
          }
        case _Step.invite:
          final invitation = Invitation.parse(_invite.text);
          _host = await widget.app.about(invitation.address);
          if (_host.needsSetup) {
            _startSetup(invitation.address, code: invitation.code);
          } else {
            _invitation = invitation;
            _offer = switch (_host.loginService) {
              final service? when widget.app.offersLogins => (
                address: invitation.address,
                host: _host,
                service: service,
              ),
              _ => null,
            };
            _look++;
            _step = _Step.register;
          }
        case _Step.hostCode:
          await _handIn();
        case _Step.noAccount:
          break;
        case _Step.register when _isWithLogin:
          await _handIn(newcomer: _newcomer);
        case _Step.register:
          final displayName = _displayName.text.trim();
          await widget.app.register(
            _invitation!,
            username: username,
            password: _password.text,
            displayName: displayName.isEmpty ? null : displayName,
          );
        case _Step.setUp:
          if (_password.text.runes.length < 10) {
            throw const FormatException(
              'The password needs at least 10 characters.',
            );
          }
          final displayName = _displayName.text.trim();
          await widget.app.setUp(
            _newServer!,
            // Whoever pastes `address#code` means the code.
            code: _code.text.split('#').last.trim(),
            username: username,
            password: _password.text,
            displayName: displayName.isEmpty ? null : displayName,
          );
      }
    } on FormatException catch (error) {
      _problem = error.message;
    } on ApiException catch (error) {
      if (_inHand != null) {
        _onLoginError(error);
        if (mounted) setState(() => _isBusy = false);
        return;
      }

      _problem = _step == _Step.code ? explainCode(error) : error.message;
      // The same for every account, so it gives nothing away.
      if (_step == _Step.signIn &&
          _offer != null &&
          error.problem == ApiProblem.signedOut) {
        _problem =
            '$_problem If your account is tied to your login, use the button '
            'below.';
      }
      if (error.problem == ApiProblem.offline) {
        _helpful = "The server doesn't answer";
      }
      if (error.problem == ApiProblem.codeNeeded) {
        // The first time, that is not a problem.
        final isFirst = _step == _Step.signIn;
        if (isFirst) _problem = null;
        _secondStep.clear();
        _step = _Step.code;
        _asked = error.secondStep;
        _unused = _asked;
        // There is nothing to choose, so it asks for the key or card right away.
        if (isFirst && _devices.length == 1 && !_asked!.hasApp) {
          setState(() => _isBusy = false);
          return _enter();
        }
      } else if (_step == _Step.code && error.problem == ApiProblem.signedOut) {
        // The password was changed in the meantime.
        _step = _Step.signIn;
      }
      if (_step == _Step.setUp && error.problem == ApiProblem.conflict) {
        // Someone else was first, so this one has to sign in like everybody.
        _address.text = '$_newServer';
        _step = _Step.signIn;
      }
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    // One may have come in the meantime.
    _takeLink();
  }

  /// What can be the second step in place of a code, on this device.
  List<ProofDevice> get _devices => devicesFor(_asked);

  /// Null if the person changed their mind.
  Future<Proof?> _useDevice(ServerAddress address, String username) async {
    var step = _unused;
    _unused = null;
    if (step == null) {
      try {
        if (_inHand != null) {
          await _handIn(
            newcomer: _cameFrom == _Step.register ? _newcomer : null,
          );
        } else {
          await widget.app.signIn(
            address,
            username: username,
            password: _password.text,
          );
        }
        // It was turned off in the meantime, so that was enough.
        return null;
      } on ApiException catch (error) {
        step = error.secondStep;
        if (devicesFor(step).isEmpty) rethrow;
      }
    }
    if (!mounted) return null;
    final device = _device;
    return proveWithDevice(
      context,
      address,
      step!,
      CardPurpose.signIn,
      device: devicesFor(step).contains(device) ? device : null,
    );
  }

  void _startSetup(ServerAddress address, {String? code}) {
    // The code of one server must not go to another.
    if (address != _newServer) _code.clear();
    if (code != null) _code.text = code;
    _newServer = address;
    _cameFrom = _step;
    _showsPassword = false;
    _step = _Step.setUp;
  }

  void _go(_Step step) => setState(() {
    if (_step == _Step.invite && _linked != null) {
      _linked = null;
      _invite.clear();
    }
    _step = step;
    _problem = null;
    _trouble = null;
    _inHand = null;
    _wantsPassword = false;
    // An invite belongs to the form that it opened, and may be for another server.
    if (step == _Step.signIn) {
      _invitation = null;
      _offer = null;
      unawaited(_lookForLogin());
    }
  });

  /// Whether the form for a new account leads to the login service.
  bool get _isWithLogin =>
      _step == _Step.register && _offer != null && !_wantsPassword;

  /// Shown below the form, so that nothing moves under the pointer.
  List<Widget> _otherWay(TextStyle small) {
    final offer = _offer;
    if (offer == null) return const [];
    final name = nameOfLogin(context, offer.service);
    return switch (_step) {
      _Step.signIn => [
        const OrLine(),
        Semantics(
          liveRegion: true,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.language),
            label: Text('Sign in with $name'),
            onPressed: _isBusy ? null : _useLogin,
          ),
        ),
        Text(
          'For people whose account here is tied to it. You sign in there, in '
          'your browser, and Null9 never sees that password.',
          style: small,
        ),
        if (widget.app.loginToOffer?.needsCode ?? false)
          OutlinedButton(
            onPressed: _isBusy ? null : () => _go(_Step.hostCode),
            child: const Text('I have a code'),
          ),
      ],
      // Only an invite gets someone an account with a password.
      _Step.register when _invitation != null && _inHand == null => [
        const OrLine(),
        OutlinedButton(
          onPressed: _isBusy
              ? null
              : () => setState(() {
                  _wantsPassword = !_wantsPassword;
                  _problem = null;
                  _trouble = null;
                }),
          child: Text(
            _wantsPassword ? 'Use $name instead' : 'Choose a password instead',
          ),
        ),
      ],
      _ => const [],
    };
  }

  List<Widget> _noAccount() {
    const style = TextStyle(fontSize: 16, height: 1.5);
    final isOpen = _offer?.service.isOpen ?? false;
    return [
      const Text(
        'Do you have an account here? Sign in with your Null9 password, and '
        'tie it in the settings under “Account”. Or use a code from the person '
        'who runs this server.',
        style: style,
      ),
      Text(
        isOpen
            ? 'Are you new? This server is open to everyone who can sign in '
                  'there.'
            : 'Are you new? Ask someone on this server for an invite.',
        style: style,
      ),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          OutlinedButton(
            onPressed: () => _go(_Step.hostCode),
            child: const Text('I have a code'),
          ),
          if (isOpen)
            OutlinedButton(
              onPressed: () {
                _host = _offer!.host;
                _invitation = null;
                _go(_Step.register);
              },
              child: const Text('Make an account'),
            )
          else
            OutlinedButton(
              onPressed: () => _go(_Step.invite),
              child: const Text('I have an invite'),
            ),
        ],
      ),
    ];
  }

  List<Widget> _hostCodeFields() {
    const style = TextStyle(fontSize: 16, height: 1.5);
    return [
      const Text(
        'This server has a new login service. The person who runs it has a code '
        'for your account.',
        style: style,
      ),
      LabelledField(
        key: const ValueKey('host code'),
        label: 'Your code',
        help: 'It works once, and for 7 days',
        controller: _hostCode,
        isEnabled: !_isBusy,
        onSubmitted: _enter,
      ),
      Text(
        'Next, you sign in at ${nameOfLogin(context, _offer?.service)}. After '
        'that, your account belongs to that login.',
        style: style,
      ),
    ];
  }

  List<Widget> _fields() {
    final isSetup = _step == _Step.setUp;
    final isNew = isSetup || _step == _Step.register;
    return [
      if (isSetup)
        LabelledField(
          key: const ValueKey('setup code'),
          label: 'Setup code',
          help:
              'The setup script showed it. It is also in secrets/setup-code on '
              'the server.',
          controller: _code,
          isEnabled: !_isBusy,
        ),
      if (isNew)
        LabelledField(
          key: const ValueKey('display name'),
          label: 'Name that others see',
          controller: _displayName,
          isEnabled: !_isBusy,
        )
      else
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (isIn) {
            if (!isIn) unawaited(_lookForLogin());
          },
          child: LabelledField(
            key: const ValueKey('address'),
            label: 'Server address',
            hint: 'voice.example.org',
            controller: _address,
            isEnabled: !_isBusy,
            keyboardType: TextInputType.url,
            onChanged: (_) => _forgetOffer(),
          ),
        ),
      LabelledField(
        key: const ValueKey('username'),
        label: 'Username',
        controller: _username,
        isEnabled: !_isBusy,
        autofillHints: [
          isNew ? AutofillHints.newUsername : AutofillHints.username,
        ],
        onSubmitted: _isWithLogin ? _enter : null,
      ),
      if (!_isWithLogin)
        LabelledField(
          key: const ValueKey('password'),
          label: isNew ? 'Password, at least 10 characters' : 'Password',
          controller: _password,
          isEnabled: !_isBusy,
          isSecret: !(isSetup && _showsPassword),
          // Nobody else can reset the first password in the app, so a typing mistake
          // would lock the owner out.
          button: isSetup
              ? IconButton(
                  icon: Icon(
                    _showsPassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  tooltip: _showsPassword ? 'Hide password' : 'Show password',
                  onPressed: () =>
                      setState(() => _showsPassword = !_showsPassword),
                )
              : null,
          autofillHints: [
            isNew ? AutofillHints.newPassword : AutofillHints.password,
          ],
          onSubmitted: _enter,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final small = TextStyle(fontSize: 15, height: 1.5, color: palette.muted);
    final problem = [
      if (_trouble case final trouble?) LoginNote(trouble),
      if (_problem case final problem?)
        if (_helpful case final title?)
          Row(
            spacing: 8,
            children: [
              Expanded(child: Problem(problem)),
              HelpScope(
                open: (answer) => showHelpBeforeSignIn(context, answer: answer),
                child: HelpSign(title),
              ),
            ],
          )
        else
          Problem(problem),
    ];
    final (title, action, busy, other, otherStep) = switch (_step) {
      _Step.signIn => (
        'Join a server',
        'Join server',
        'Joining…',
        'I have an invite',
        _Step.invite,
      ),
      _Step.code => (
        _asked?.takesDevice != true
            ? 'Enter your code'
            : 'Confirm that it is you',
        'Sign in',
        'Signing in…',
        'Back',
        _Step.signIn,
      ),
      _Step.invite when _linked != null => (
        'Join this server?',
        'Go on',
        'Looking for the server…',
        'Not now',
        _Step.signIn,
      ),
      _Step.invite => (
        'Use an invite',
        'Continue',
        'Looking for the server…',
        'I have an account',
        _Step.signIn,
      ),
      _Step.register => (
        'Make an account',
        _isWithLogin && _inHand == null
            ? 'Make it with ${nameOfLogin(context, _offer?.service)}'
            : 'Make account',
        'Joining…',
        'Back',
        _invitation == null ? _Step.signIn : _Step.invite,
      ),
      _Step.noAccount => (
        'No account here is tied to this login',
        '',
        '',
        'Back',
        _Step.signIn,
      ),
      _Step.hostCode => (
        'Bring your account along',
        _inHand == null ? 'Open the browser' : 'Go on',
        'One moment…',
        'Back',
        _Step.signIn,
      ),
      _Step.setUp => (
        'Set up this server',
        'Make account',
        'Setting up…',
        'Back',
        _cameFrom,
      ),
    };
    final isSecondStep = _step != _Step.signIn && _step != _Step.invite;
    return PopScope(
      canPop: !isSecondStep,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isBusy) _go(otherStep);
      },
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 20,
          children: [
            PageHeading(
              title,
              key: ValueKey(_step),
              size: 34,
              takesFocus: isSecondStep,
            ),
            if (widget.app.notice case final notice?) Note(text: notice),
            if (_linked case final invite? when _step == _Step.invite) ...[
              InviteAddress('${invite.address}'),
              ...problem,
              const Text(
                'Null9 contacts this server once you go on. It then sees your '
                'internet address. Only join a server of people you know.',
                style: TextStyle(fontSize: 16, height: 1.5),
              ),
            ] else if (_step == _Step.invite) ...[
              LabelledField(
                key: const ValueKey('invite'),
                label: 'Invite or setup code',
                hint: 'voice.example.org#code',
                controller: _invite,
                isEnabled: !_isBusy,
                keyboardType: TextInputType.url,
                onSubmitted: _enter,
              ),
              ...problem,
              Text(
                'Null9 contacts the server in the invite when you continue.',
                style: small,
              ),
            ] else if (_step == _Step.code) ...[
              Text(
                _inHand == null
                    ? 'Two-factor sign-in is on for '
                          '${_username.text.trim().toLowerCase()} '
                          'on ${_address.text.trim()}.'
                    : 'Two-factor sign-in is on for your account, so your login '
                          'alone is not enough.',
                style: const TextStyle(fontSize: 16, height: 1.5),
              ),
              if (_devices.isNotEmpty) ...[
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final device in _devices)
                      FilledButton.icon(
                        icon: Icon(device.icon),
                        label: Text('Use my ${device.label}'),
                        onPressed: _isBusy
                            ? null
                            : () {
                                _device = device;
                                _secondStep.clear();
                                _enter();
                              },
                      ),
                  ],
                ),
                const Text(
                  'Or type a code:',
                  style: TextStyle(fontSize: 16, height: 1.5),
                ),
              ] else if (_asked?.takesDevice ?? false)
                Text(
                  "This device can't use "
                  '${_asked?.key == null ? 'smart cards' : 'security keys'}, so '
                  'it takes a code.',
                  style: const TextStyle(fontSize: 16, height: 1.5),
                ),
              CodeField(
                controller: _secondStep,
                isEnabled: !_isBusy,
                hasApp: _asked?.hasApp ?? true,
                autofocus: _devices.isEmpty,
                onSubmitted: _enter,
              ),
              ...problem,
              Text(
                '${_asked?.takesDevice != true ? 'Lost both?' : 'Lost everything?'} The person who runs the server can turn it off for '
                'you.',
                style: small,
              ),
            ] else if (_step == _Step.noAccount)
              ..._noAccount()
            else if (_step == _Step.hostCode) ...[
              ..._hostCodeFields(),
              ...problem,
            ] else ...[
              if (_step == _Step.register)
                HostPanel(
                  info: _host,
                  joining: '${_invitation?.address ?? _offer!.address}',
                ),
              if (_step == _Step.setUp)
                Text(
                  '$_newServer is new and has no accounts yet. Yours will be the '
                  'first. It can create servers and invite people.',
                  style: const TextStyle(fontSize: 16, height: 1.5),
                ),
              ..._fields(),
              ...problem,
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (_step != _Step.noAccount)
                  FilledButton(
                    onPressed: _isBusy ? null : _enter,
                    child: Text(_isBusy ? busy : action),
                  ),
                OutlinedButton(
                  onPressed: _isBusy ? null : () => _go(otherStep),
                  child: Text(other),
                ),
              ],
            ),
            ..._otherWay(small),
            if (_step case _Step.signIn || _Step.register || _Step.setUp)
              Text(
                _step == _Step.setUp
                    ? 'You run this server, so you can read its text messages and '
                          'see who is in a call and when they talk. Calls are '
                          'encrypted between the people in them.\n\n'
                          'Not your server? Ask the person who runs it to set it '
                          'up first.'
                    : 'Whoever runs this server can read its text messages and see '
                          'who is in a call and when they talk. Calls are encrypted '
                          'between the people in them.',
                style: small,
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.help_outline),
                  label: const Text('Help'),
                  onPressed: () => showHelpBeforeSignIn(context),
                ),
                const _UpdatesButton(),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Leads to the updates before signing in, because an old version may no longer
/// be able to.
class _UpdatesButton extends StatelessWidget {
  const _UpdatesButton();

  @override
  Widget build(BuildContext context) {
    final checks = UpdateScope.maybeOf(context)!;
    return TextButton.icon(
      icon: const Icon(Icons.system_update_outlined),
      label: Text(
        checks.found.isEmpty
            ? 'Updates'
            : 'Null9 ${checks.found.first.version} is out',
      ),
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => UpdateScope(
            checks: checks,
            child: Scaffold(
              appBar: AppBar(title: const Text('Updates')),
              body: const SafeArea(child: UpdatesView()),
            ),
          ),
        ),
      ),
    );
  }
}
