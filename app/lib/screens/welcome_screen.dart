import 'package:material_ui/material_ui.dart';

import '../api/host_info.dart';
import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../state/app_model.dart';
import '../theme/palette.dart';
import '../updates/update_question.dart';
import '../updates/updates_view.dart';
import 'host_panel.dart';
import 'parts.dart';

/// Signing in, or making an account with an invite.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, required this.app});

  final AppModel app;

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
            child: _Form(app: app),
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
/// runs it.
enum _Step { signIn, invite, register }

class _Form extends StatefulWidget {
  const _Form({required this.app});

  final AppModel app;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  final _address = TextEditingController();
  final _invite = TextEditingController();
  final _displayName = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  _Step _step = _Step.signIn;

  /// What the invite led to. Set in the last step.
  Invitation? _invitation;
  HostInfo _host = HostInfo.nothing;
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    for (final field in [
      _address,
      _invite,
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
          await widget.app.signIn(
            ServerAddress.parse(_address.text),
            username: username,
            password: _password.text,
          );
        case _Step.invite:
          final invitation = Invitation.parse(_invite.text);
          _host = await widget.app.about(invitation.address);
          _invitation = invitation;
          _step = _Step.register;
        case _Step.register:
          final displayName = _displayName.text.trim();
          await widget.app.register(
            _invitation!,
            username: username,
            password: _password.text,
            displayName: displayName.isEmpty ? null : displayName,
          );
      }
    } on FormatException catch (error) {
      _problem = error.message;
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  void _go(_Step step) => setState(() {
    _step = step;
    _problem = null;
  });

  List<Widget> _fields() {
    final isNew = _step == _Step.register;
    return [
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
        isSecret: true,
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
    };
    return PopScope(
      canPop: _step != _Step.register,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isBusy) _go(_Step.invite);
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
              takesFocus: _step == _Step.register,
            ),
            if (widget.app.notice case final notice?) Note(text: notice),
            if (_step == _Step.invite) ...[
              LabelledField(
                key: const ValueKey('invite'),
                label: 'Invite',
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
            ] else ...[
              if (_step == _Step.register)
                HostPanel(info: _host, joining: '${_invitation!.address}'),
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
            if (_step != _Step.invite)
              Text(
                'Whoever runs this server can read its text messages and see who '
                'is in a call and when they talk. Calls are encrypted between the '
                'people in them.',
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
