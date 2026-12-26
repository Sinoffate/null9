import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../api/server_address.dart';
import '../state/app_model.dart';
import '../theme/palette.dart';
import '../updates/update_question.dart';
import '../updates/updates_view.dart';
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
  bool _hasInvite = false;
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
      if (_hasInvite) {
        final invite = Invitation.parse(_invite.text);
        final displayName = _displayName.text.trim();
        await widget.app.register(
          invite,
          username: username,
          password: _password.text,
          displayName: displayName.isEmpty ? null : displayName,
        );
      } else {
        await widget.app.signIn(
          ServerAddress.parse(_address.text),
          username: username,
          password: _password.text,
        );
      }
    } on FormatException catch (error) {
      _problem = error.message;
    } on ApiException catch (error) {
      _problem = error.message;
    }
    if (mounted) setState(() => _isBusy = false);
  }

  void _switch() => setState(() {
    _hasInvite = !_hasInvite;
    _problem = null;
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AutofillGroup(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 20,
        children: [
          Semantics(
            header: true,
            child: Text(
              _hasInvite ? 'Use an invite' : 'Join a server',
              style: const TextStyle(fontSize: 34, fontWeight: FontWeight.bold),
            ),
          ),
          if (widget.app.notice case final notice?) Note(text: notice),
          if (_hasInvite) ...[
            LabelledField(
              key: const ValueKey('invite'),
              label: 'Invite',
              hint: 'voice.example.org#code',
              controller: _invite,
              isEnabled: !_isBusy,
              keyboardType: TextInputType.url,
            ),
            LabelledField(
              key: const ValueKey('display name'),
              label: 'Name that others see',
              controller: _displayName,
              isEnabled: !_isBusy,
            ),
          ] else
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
              _hasInvite ? AutofillHints.newUsername : AutofillHints.username,
            ],
          ),
          LabelledField(
            key: const ValueKey('password'),
            label: _hasInvite ? 'Password, at least 10 characters' : 'Password',
            controller: _password,
            isEnabled: !_isBusy,
            isSecret: true,
            autofillHints: [
              _hasInvite ? AutofillHints.newPassword : AutofillHints.password,
            ],
            onSubmitted: _enter,
          ),
          if (_problem case final problem?) Problem(problem),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton(
                onPressed: _isBusy ? null : _enter,
                child: Text(
                  _isBusy
                      ? 'Joining…'
                      : _hasInvite
                      ? 'Make account'
                      : 'Join server',
                ),
              ),
              OutlinedButton(
                onPressed: _isBusy ? null : _switch,
                child: Text(
                  _hasInvite ? 'I have an account' : 'I have an invite',
                ),
              ),
            ],
          ),
          Text(
            'Whoever runs this server can read its text messages and see who is '
            'in a call and when they talk. Calls are encrypted, but for now with '
            'a test key that everyone in the call types in.',
            style: TextStyle(fontSize: 15, height: 1.5, color: palette.muted),
          ),
          const _UpdatesButton(),
        ],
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
