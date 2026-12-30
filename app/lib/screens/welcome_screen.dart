import 'package:material_ui/material_ui.dart';

import '../api/host_info.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../certificates/card_order.dart';
import '../guests/models.dart';
import '../invites/invite_links.dart';
import '../invites/invite_question.dart';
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
enum _Step { signIn, code, invite, register, setUp }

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
  bool _showsPassword = false;
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    widget.links?.addListener(_takeLink);
    _takeLink();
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
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _enter() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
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
          final address = ServerAddress.parse(_address.text);
          // An empty code means the key or card, for whoever has one.
          final withDevice =
              _devices.isNotEmpty && _secondStep.text.trim().isEmpty;
          final proof = withDevice
              ? await _useDevice(address, username)
              : CodeProof(_secondStep.text);
          if (proof != null) {
            await widget.app.signIn(
              address,
              username: username,
              password: _password.text,
              proof: proof,
            );
          }
        case _Step.invite
            when widget.app.settings.triesLater &&
                GuestLink.read(_invite.text.trim()) != null:
          widget.app.openGuestLink(GuestLink.read(_invite.text.trim())!);
          // Nobody needs it twice.
          _invite.clear();
        case _Step.invite:
          final invitation = Invitation.parse(_invite.text);
          _host = await widget.app.about(invitation.address);
          if (_host.needsSetup) {
            _startSetup(invitation.address, code: invitation.code);
          } else {
            _invitation = invitation;
            _step = _Step.register;
          }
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
      _problem = _step == _Step.code ? explainCode(error) : error.message;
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
        await widget.app.signIn(
          address,
          username: username,
          password: _password.text,
        );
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
  });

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
        LabelledField(
          key: const ValueKey('address'),
          label: 'Server address',
          hint: 'voice.example.org',
          controller: _address,
          isEnabled: !_isBusy,
          keyboardType: TextInputType.url,
        ),
      LabelledField(
        key: const ValueKey('username'),
        label: 'Username',
        controller: _username,
        isEnabled: !_isBusy,
        autofillHints: [
          isNew ? AutofillHints.newUsername : AutofillHints.username,
        ],
      ),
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
    final problem = [if (_problem case final problem?) Problem(problem)];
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
        'Make account',
        'Joining…',
        'Back',
        _Step.invite,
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
                'Two-factor sign-in is on for ${_username.text.trim().toLowerCase()} '
                'on ${_address.text.trim()}.',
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
            ] else ...[
              if (_step == _Step.register)
                HostPanel(info: _host, joining: '${_invitation!.address}'),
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
            if (_step != _Step.invite && _step != _Step.code)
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
            const _UpdatesButton(),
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
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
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
      ),
    );
  }
}
