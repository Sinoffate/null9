import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import 'models.dart';
import 'qr_picture.dart';

/// Says what went wrong with a code, for the sign-in screen too.
String explainCode(ApiException error) => switch (error.problem) {
  ApiProblem.codeWrong =>
    'That code is not right, or it was already used. Wait for the next one, '
        "and check that your device's clock is right.",
  ApiProblem.tooFast =>
    'Too many tries. Wait a few minutes, or use a recovery code.',
  _ => error.message,
};

/// Turns it on, in three steps: the password, the authenticator app, the recovery codes.
class TurnOnTwoFactor extends StatefulWidget {
  const TurnOnTwoFactor({super.key, required this.session});

  final Session session;

  @override
  State<TurnOnTwoFactor> createState() => _TurnOnTwoFactorState();
}

class _TurnOnTwoFactorState extends State<TurnOnTwoFactor> with _Asking {
  final _password = TextEditingController();
  final _code = TextEditingController();
  bool _signsOutOthers = false;
  AuthenticatorKey? _key;
  List<String>? _recoveryCodes;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _start() => ask(() async {
    _key = await widget.session.api.startTwoFactor(_password.text);
    _password.clear();
  });

  Future<void> _confirm() => ask(
    () async => _recoveryCodes = await widget.session.api.confirmTwoFactor(
      _code.text,
      signOutOthers: _signsOutOthers,
    ),
    explain: (error) => switch (error.problem) {
      // Those are not needed yet, and there are none.
      ApiProblem.tooFast => 'Too many tries. Wait a minute, then try again.',
      ApiProblem.offline || ApiProblem.conflict =>
        '${error.message} It may be on already. Cancel to see. If it is, make '
            'new recovery codes.',
      _ => explainCode(error),
    },
  );

  @override
  Widget build(BuildContext context) {
    if (_recoveryCodes case final codes?) return _RecoveryCodes(codes);
    final key = _key;
    if (key == null) {
      return _Step(
        key: const ValueKey('password'),
        title: 'Turn on two-factor sign-in',
        action: 'Continue',
        isBusy: isBusy,
        problem: problem,
        onAction: _start,
        children: [
          const Text(
            'You need an authenticator app, on your phone or in a password '
            'manager. First, enter your password for Null9.',
          ),
          LabelledField(
            label: 'Password',
            controller: _password,
            isEnabled: !isBusy,
            isSecret: true,
            autofocus: true,
            autofillHints: const [AutofillHints.password],
            onSubmitted: _start,
          ),
        ],
      );
    }
    return _Step(
      key: const ValueKey('app'),
      title: 'Add Null9 to your authenticator app',
      action: 'Turn on',
      isBusy: isBusy,
      problem: problem,
      onAction: _confirm,
      children: [
        const Text('Scan this with the app:'),
        Center(
          child: QrPicture(
            key.addressFor(
              widget.session.account.username,
              widget.session.address,
            ),
            label: 'QR code for your authenticator app. The key below does the same.',
          ),
        ),
        const Text("Can't scan it? Put this key in the app instead:"),
        _Copyable(text: key.inGroups, button: 'Copy key', said: 'Key copied.'),
        const Text(
          'Keep both to yourself: whoever has them can make your codes.',
        ),
        LabelledField(
          label: 'The 6 digits that the app shows now',
          controller: _code,
          isEnabled: !isBusy,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          onSubmitted: _confirm,
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Sign out my other devices'),
          subtitle: const Text(
            'Do this if someone else may know your password.',
          ),
          value: _signsOutOthers,
          onChanged: isBusy
              ? null
              : (isOn) => setState(() => _signsOutOthers = isOn!),
        ),
      ],
    );
  }
}

/// Replaces the recovery codes, and shows the new ones.
class NewRecoveryCodes extends StatefulWidget {
  const NewRecoveryCodes({super.key, required this.session});

  final Session session;

  @override
  State<NewRecoveryCodes> createState() => _NewRecoveryCodesState();
}

class _NewRecoveryCodesState extends State<NewRecoveryCodes> {
  List<String>? _codes;

  @override
  Widget build(BuildContext context) {
    if (_codes case final codes?) return _RecoveryCodes(codes);
    return PasswordAndCode(
      title: 'Make new recovery codes',
      text: 'The ones you have now stop working.',
      action: 'Make new codes',
      onAction: (password, code) async {
        final codes = await widget.session.api.newRecoveryCodes(password, code);
        if (mounted) setState(() => _codes = codes);
      },
    );
  }
}

class TurnOffTwoFactor extends StatelessWidget {
  const TurnOffTwoFactor({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) => PasswordAndCode(
    title: 'Turn off two-factor sign-in',
    text:
        'Your password alone will be enough to sign in. Your recovery codes '
        'stop working, and you can remove Null9 from your authenticator app.',
    action: 'Turn off',
    onAction: (password, code) async {
      await session.api.turnOffTwoFactor(password, code);
      if (context.mounted) Navigator.pop(context);
    },
  );
}

/// Asks the server something, and keeps what went wrong.
mixin _Asking<T extends StatefulWidget> on State<T> {
  bool isBusy = false;
  String? problem;

  Future<void> ask(
    Future<void> Function() action, {
    String Function(ApiException error) explain = explainCode,
  }) async {
    if (isBusy) return;
    setState(() {
      isBusy = true;
      problem = null;
    });
    try {
      await action();
    } on ApiException catch (error) {
      problem = explain(error);
    }
    if (mounted) setState(() => isBusy = false);
  }
}

/// Asks again who someone is, before something that a stolen session must not do.
class PasswordAndCode extends StatefulWidget {
  const PasswordAndCode({
    super.key,
    required this.title,
    required this.text,
    required this.action,
    required this.onAction,
    this.asksCode = true,
  });

  final String title;
  final String text;
  final String action;
  final Future<void> Function(String password, String code) onAction;

  /// False for someone without two-factor sign-in.
  final bool asksCode;

  @override
  State<PasswordAndCode> createState() => _PasswordAndCodeState();
}

class _PasswordAndCodeState extends State<PasswordAndCode> with _Asking {
  final _password = TextEditingController();
  final _code = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _act() => ask(() => widget.onAction(_password.text, _code.text));

  @override
  Widget build(BuildContext context) => _Step(
    title: widget.title,
    action: widget.action,
    isBusy: isBusy,
    problem: problem,
    onAction: _act,
    children: [
      Text(widget.text),
      LabelledField(
        label: 'Password',
        controller: _password,
        isEnabled: !isBusy,
        isSecret: true,
        autofocus: true,
        autofillHints: const [AutofillHints.password],
        onSubmitted: widget.asksCode ? null : _act,
      ),
      if (widget.asksCode)
        CodeField(controller: _code, isEnabled: !isBusy, onSubmitted: _act),
    ],
  );
}

/// Takes a code from the app or a recovery code, so it can't ask for a number keyboard.
class CodeField extends StatelessWidget {
  const CodeField({
    super.key,
    required this.controller,
    required this.isEnabled,
    required this.onSubmitted,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final bool isEnabled;
  final bool autofocus;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) => LabelledField(
    label: 'Code from your authenticator app',
    help: "Can't use the app? Type one of your recovery codes instead.",
    controller: controller,
    isEnabled: isEnabled,
    autofocus: autofocus,
    autofillHints: const [AutofillHints.oneTimeCode],
    onSubmitted: onSubmitted,
  );
}

class _Step extends StatelessWidget {
  const _Step({
    super.key,
    required this.title,
    required this.action,
    required this.isBusy,
    required this.problem,
    required this.onAction,
    required this.children,
  });

  final String title;
  final String action;
  final bool isBusy;
  final String? problem;
  final VoidCallback onAction;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          ...children,
          if (problem case final problem?) Problem(problem),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: isBusy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: isBusy ? null : onAction,
        child: Text(isBusy ? 'One moment…' : action),
      ),
    ],
  );
}

/// Shows the codes, which nobody can show again.
class _RecoveryCodes extends StatelessWidget {
  const _RecoveryCodes(this.codes);

  final List<String> codes;

  @override
  Widget build(BuildContext context) => PopScope(
    // Only the button closes it, so that Escape or Back can't lose them.
    canPop: false,
    child: AlertDialog(
      title: const Text('Save your recovery codes'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            const Text(
              'Two-factor sign-in is on. If you lose your authenticator app, '
              'each of these lets you sign in once.',
            ),
            _Copyable(
              text: codes.join('\n'),
              button: 'Copy codes',
              said: 'Recovery codes copied.',
            ),
            const Text(
              'Keep them somewhere safe, and not only on the device with your '
              'authenticator app. Null9 cannot show them again. Without them '
              'and the app, only the person who runs the server can let you '
              'back in.',
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('I saved them'),
        ),
      ],
    ),
  );
}

/// Text to select, or to copy with a button.
class _Copyable extends StatefulWidget {
  const _Copyable({
    required this.text,
    required this.button,
    required this.said,
  });

  final String text;
  final String button;

  /// What the button says once the text is copied. A message below would be hidden
  /// behind the dialog.
  final String said;

  @override
  State<_Copyable> createState() => _CopyableState();
}

class _CopyableState extends State<_Copyable> {
  bool _isCopied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (mounted) setState(() => _isCopied = true);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      SelectableText(
        widget.text,
        style: const TextStyle(
          fontFamily: 'Atkinson Hyperlegible Mono',
          fontSize: 17,
          height: 1.6,
        ),
      ),
      Semantics(
        liveRegion: _isCopied,
        child: OutlinedButton.icon(
          icon: Icon(_isCopied ? Icons.check : Icons.copy_outlined),
          onPressed: _copy,
          label: Text(_isCopied ? widget.said : widget.button),
        ),
      ),
    ],
  );
}
