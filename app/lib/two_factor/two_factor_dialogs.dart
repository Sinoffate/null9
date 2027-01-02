import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../certificates/card_dialog.dart';
import '../api/server_address.dart';
import '../certificates/card_order.dart';
import '../own_login/identity_field.dart';
import '../own_login/models.dart';
import '../screens/parts.dart';
import '../security_keys/key_dialog.dart';
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import 'device_proof.dart';
import 'models.dart';
import 'qr_picture.dart';

/// Says what went wrong with a code, a key or a card, for the sign-in screen too.
String explainCode(ApiException error) => switch (error.problem) {
  ApiProblem.codeWrong =>
    'That code is not right, or it was already used. Wait for the next one, '
        "and check that your device's clock is right.",
  ApiProblem.keyWrong => 'The server did not accept that key. Try again.',
  ApiProblem.cardWrong => 'The server did not accept that card. Try again.',
  ApiProblem.codeNeeded => 'Type a code. It is needed to go on.',
  ApiProblem.tooFast =>
    'Too many tries. Wait a few minutes, or use a recovery code.',
  _ => error.message,
};

/// Adds an authenticator app, in three steps: the password, the authenticator app, the recovery codes.
class TurnOnTwoFactor extends StatefulWidget {
  const TurnOnTwoFactor({
    super.key,
    required this.session,
    required this.status,
  });

  final Session session;
  final TwoFactorStatus status;

  @override
  State<TurnOnTwoFactor> createState() => _TurnOnTwoFactorState();
}

class _TurnOnTwoFactorState extends State<TurnOnTwoFactor> with _Asking {
  late final _who = IdentityController(isTied: widget.session.isTied);

  @override
  void _heard(ApiException error) => _who.heard(error);

  final _proof = TextEditingController();
  final _code = TextEditingController();
  bool _signsOutOthers = false;
  AuthenticatorKey? _key;
  List<String>? _recoveryCodes;

  @override
  void dispose() {
    _who.dispose();
    _proof.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _start() => prove(widget.session, widget.status, _proof.text, (
    proof,
  ) async {
    _key = await widget.session.api.startTwoFactor(_who.identity, proof: proof);
    _who.expire();
  });

  Future<void> _confirm() => ask(
    () async {
      final codes = await widget.session.api.confirmTwoFactor(
        _code.text,
        signOutOthers: _signsOutOthers,
      );
      if (codes.isNotEmpty) {
        _recoveryCodes = codes;
      } else if (mounted) {
        // Those from before still work.
        Navigator.pop(context);
      }
    },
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
    if (_recoveryCodes case final codes?) {
      return _RecoveryCodes(codes, lost: 'authenticator app');
    }
    final key = _key;
    if (key == null) {
      return _Step(
        key: const ValueKey('password'),
        title: widget.status.isOn
            ? 'Add an authenticator app'
            : 'Turn on two-factor sign-in',
        action: 'Continue',
        isBusy: isBusy,
        problem: problem,
        who: _who,
        onAction: _start,
        children: [
          Text(
            'You need an authenticator app, on your phone or in a password '
            'manager.'
            '${_who.isTied ? '' : ' First, enter your password for Null9.'}',
          ),
          IdentityField(
            session: widget.session,
            controller: _who,
            aim: LoginAim.changeSecondStep,
            isEnabled: !isBusy,
            autofocus: true,
            onSubmitted: widget.status.isOn ? null : _start,
          ),
          ..._proofFields(
            widget.status,
            _proof,
            isEnabled: !isBusy,
            onSubmitted: _start,
          ),
        ],
      );
    }
    return _Step(
      key: const ValueKey('app'),
      title: 'Add Null9 to your authenticator app',
      action: widget.status.isOn ? 'Add' : 'Turn on',
      isBusy: isBusy,
      problem: problem,
      onAction: _confirm,
      children: [
        const Text('Scan this with the app:'),
        Center(
          child: Covered(
            what: 'QR code',
            child: QrPicture(
              key.addressFor(
                widget.session.account.username,
                widget.session.address,
              ),
              label: 'QR code for your authenticator app. The key below does the same.',
            ),
          ),
        ),
        const Text("Can't scan it? Put this key in the app instead:"),
        _Copyable(
          text: key.inGroups,
          what: 'Key',
          button: 'Copy key',
          said: 'Key copied.',
        ),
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
        _SignOutOthers(
          isOn: _signsOutOthers,
          onChanged: isBusy
              ? null
              : (isOn) => setState(() => _signsOutOthers = isOn),
        ),
      ],
    );
  }
}

/// Replaces the recovery codes, and shows the new ones.
class NewRecoveryCodes extends StatefulWidget {
  const NewRecoveryCodes({
    super.key,
    required this.session,
    required this.status,
  });

  final Session session;
  final TwoFactorStatus status;

  @override
  State<NewRecoveryCodes> createState() => _NewRecoveryCodesState();
}

class _NewRecoveryCodesState extends State<NewRecoveryCodes> {
  List<String>? _codes;

  @override
  Widget build(BuildContext context) {
    if (_codes case final codes?) {
      return _RecoveryCodes(codes, lost: _mainStep(widget.status));
    }
    return PasswordAndProof(
      session: widget.session,
      status: widget.status,
      title: 'Make new recovery codes',
      text: 'The ones you have now stop working.',
      action: 'Make new codes',
      onAction: (who, proof) async {
        final codes = await widget.session.api.newRecoveryCodes(
          who,
          proof: proof,
        );
        if (mounted) setState(() => _codes = codes);
      },
    );
  }
}

/// What to call the loss of someone's second step.
String _mainStep(TwoFactorStatus status) => switch (status) {
  TwoFactorStatus(hasApp: true) => 'authenticator app',
  TwoFactorStatus(keys: [_, ...]) => ProofDevice.key.label,
  _ => ProofDevice.card.label,
};

/// Adds a security key or a smart card, and turns the second step on if it is the first
/// kind.
class AddDevice extends StatefulWidget {
  const AddDevice({
    super.key,
    required this.session,
    required this.status,
    required this.device,
  });

  final Session session;
  final TwoFactorStatus status;
  final ProofDevice device;

  @override
  State<AddDevice> createState() => _AddDeviceState();
}

class _AddDeviceState extends State<AddDevice> with _Asking {
  late final _who = IdentityController(isTied: widget.session.isTied);

  @override
  void _heard(ApiException error) => _who.heard(error);

  final _proof = TextEditingController();
  late final _name = TextEditingController(
    text: switch (widget.device) {
      ProofDevice.key => 'Security key ${widget.status.keys.length + 1}',
      ProofDevice.card => 'Smart card ${widget.status.cards.length + 1}',
    },
  );
  bool _signsOutOthers = false;
  List<String>? _recoveryCodes;

  String get _what => widget.device == ProofDevice.key ? 'key' : 'card';

  @override
  void dispose() {
    _who.dispose();
    _proof.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Lets the new one answer. Null if the person changed their mind.
  Future<List<String>?> _answer(Object asked) async {
    final api = widget.session.api;
    final address = widget.session.address;
    final name = _name.text.trim();
    switch (asked) {
      case final KeyChallenge asked:
        final answer = await addKey(context, address, asked);
        if (answer == null) return null;
        return api.confirmSecurityKey(
          answer,
          name: name,
          signOutOthers: _signsOutOthers,
        );
      case final CardChallenge asked:
        final answer = await addCard(context, address, asked);
        if (answer == null) return null;
        return api.confirmCard(
          answer,
          name: name,
          signOutOthers: _signsOutOthers,
        );
      default:
        return null;
    }
  }

  Future<void> _add() async {
    Object? challenge;
    await prove(widget.session, widget.status, _proof.text, (proof) async {
      if (_name.text.trim().isEmpty) {
        throw FormatException('Give the $_what a name.');
      }
      final api = widget.session.api;
      challenge = switch (widget.device) {
        ProofDevice.key => await api.startSecurityKey(
          _who.identity,
          proof: proof,
        ),
        ProofDevice.card => await api.startCard(_who.identity, proof: proof),
      };
    });
    final asked = challenge;
    if (asked == null || !mounted) return;
    await ask(
      () async {
        final codes = await _answer(asked);
        if (codes == null) return;
        if (codes.isNotEmpty) {
          _recoveryCodes = codes;
        } else if (mounted) {
          Navigator.pop(context);
        }
      },
      explain: (error) => switch (error.problem) {
        ApiProblem.offline =>
          '${error.message} The $_what may be added already. Cancel to see. If '
              'it is, make new recovery codes.',
        _ => explainCode(error),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_recoveryCodes case final codes?) {
      return _RecoveryCodes(codes, lost: widget.device.label);
    }
    return _Step(
      title: 'Add a ${widget.device.label}',
      action: 'Continue',
      isBusy: isBusy,
      problem: problem,
      who: _who,
      onAction: _add,
      children: [
        Text(switch (widget.device) {
          ProofDevice.key =>
            'You need a FIDO2 security key, such as a YubiKey. It works only '
                'with this server, at the address that you use now.',
          ProofDevice.card =>
            'You need a smart card with a certificate, or a YubiKey with one in '
                'its smart card (PIV) part. The server gets only the public key, '
                'not the names in the certificate. It does not check whether the '
                'certificate has ended or was revoked, so remove the card here if '
                'you lose it.',
        }),
        IdentityField(
          session: widget.session,
          controller: _who,
          aim: LoginAim.changeSecondStep,
          isEnabled: !isBusy,
          autofocus: true,
        ),
        ..._proofFields(widget.status, _proof, isEnabled: !isBusy),
        LabelledField(
          label: 'Name for this $_what',
          help: 'So that you can tell your ${_what}s apart.',
          controller: _name,
          isEnabled: !isBusy,
          onSubmitted: _add,
        ),
        _SignOutOthers(
          isOn: _signsOutOthers,
          onChanged: isBusy
              ? null
              : (isOn) => setState(() => _signsOutOthers = isOn),
        ),
      ],
    );
  }
}

class RemoveDevice extends StatelessWidget {
  const RemoveDevice({
    super.key,
    required this.session,
    required this.status,
    required this.device,
    required this.one,
  });

  final Session session;
  final TwoFactorStatus status;
  final ProofDevice device;
  final SecurityKey one;

  @override
  Widget build(BuildContext context) => PasswordAndProof(
    session: session,
    status: status,
    title: 'Remove a ${device.label}',
    text: status.hasApp || status.devices > 1
        ? '“${one.name}” will no longer let you sign in.'
        : '“${one.name}” is your only second step. Without it, '
              '${_alone(session)} will be enough to sign in, and your recovery '
              'codes stop working.',
    action: 'Remove',
    onAction: (who, proof) async {
      await switch (device) {
        ProofDevice.key => session.api.removeSecurityKey(
          one.id,
          who,
          proof: proof,
        ),
        ProofDevice.card => session.api.removeCard(one.id, who, proof: proof),
      };
      if (context.mounted) Navigator.pop(context);
    },
  );
}

class RemoveAuthenticatorApp extends StatelessWidget {
  const RemoveAuthenticatorApp({
    super.key,
    required this.session,
    required this.status,
  });

  final Session session;
  final TwoFactorStatus status;

  @override
  Widget build(BuildContext context) => PasswordAndProof(
    session: session,
    status: status,
    title: 'Remove the authenticator app',
    text:
        'Signing in will take ${_devicesOf(status)} or a recovery code. '
        '${status.devices == 1 ? 'You have only one, so add a second one first. ' : ''}'
        'If you lose all of them and the recovery codes, only the person who runs '
        'the server can let you back in.',
    action: 'Remove',
    onAction: (who, proof) async {
      await session.api.removeAuthenticatorApp(who, proof: proof);
      if (context.mounted) Navigator.pop(context);
    },
  );
}

class TurnOffTwoFactor extends StatelessWidget {
  const TurnOffTwoFactor({
    super.key,
    required this.session,
    required this.status,
  });

  final Session session;
  final TwoFactorStatus status;

  @override
  Widget build(BuildContext context) => PasswordAndProof(
    session: session,
    status: status,
    title: 'Turn off two-factor sign-in',
    text: status.devices == 0
        ? '${_alone(session, atStart: true)} will be enough to sign in. Your recovery codes '
              'stop working, and you can remove Null9 from your authenticator '
              'app.'
        : '${_alone(session, atStart: true)} will be enough to sign in. Your security keys '
              'and smart cards are removed, and your recovery codes stop working.',
    action: 'Turn off',
    onAction: (who, proof) async {
      await session.api.turnOffTwoFactor(who, proof: proof);
      if (context.mounted) Navigator.pop(context);
    },
  );
}

/// What someone signs in with apart from the second step.
String _alone(Session session, {bool atStart = false}) =>
    '${atStart ? 'Your' : 'your'} '
    '${session.isTied ? 'login service' : 'password'} alone';

/// Asks the server something, and keeps what went wrong.
mixin _Asking<T extends StatefulWidget> on State<T> {
  bool isBusy = false;
  String? problem;

  /// Takes the [error] in before anyone explains it.
  void _heard(ApiException error) {}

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
      _heard(error);
      problem = explain(error);
    } on FormatException catch (error) {
      problem = error.message;
    }
    if (mounted) setState(() => isBusy = false);
  }

  /// Does [action] with the second step, if the account has one: with the code that was
  /// typed, or else with a security key or a smart card.
  Future<void> prove(
    Session session,
    TwoFactorStatus status,
    String code,
    Future<void> Function(Proof? proof) action, {
    CardPurpose purpose = CardPurpose.change,
  }) => ask(() async {
    if (!status.isOn) return action(null);
    if (code.trim().isNotEmpty || status.devices == 0) {
      return action(CodeProof(code));
    }
    try {
      await action(null);
    } on ApiException catch (error) {
      final step = error.secondStep;
      if (step == null || devicesFor(step).isEmpty || !mounted) rethrow;
      final proof = await proveWithDevice(
        context,
        session.address,
        step,
        purpose,
      );
      if (proof != null) await action(proof);
    }
  });
}

class _SignOutOthers extends StatelessWidget {
  const _SignOutOthers({required this.isOn, required this.onChanged});

  final bool isOn;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    title: const Text('Sign out my other devices'),
    subtitle: const Text('Do this if someone else may know your password.'),
    value: isOn,
    onChanged: onChanged == null ? null : (isOn) => onChanged!(isOn!),
  );
}

/// Asks again who someone is, before something that a stolen session must not do. Takes the
/// second step too, if the account has one.
class PasswordAndProof extends StatefulWidget {
  const PasswordAndProof({
    super.key,
    required this.session,
    required this.status,
    required this.title,
    required this.text,
    required this.action,
    required this.onAction,
    this.purpose = CardPurpose.change,
    this.aim = LoginAim.changeSecondStep,
  });

  final Session session;
  final TwoFactorStatus status;
  final String title;
  final String text;
  final String action;

  /// What the server takes the second step for.
  final CardPurpose purpose;

  /// The same for a fresh sign-in, if the account is tied.
  final LoginAim aim;
  final Future<void> Function(Identity who, Proof? proof) onAction;

  @override
  State<PasswordAndProof> createState() => _PasswordAndProofState();
}

class _PasswordAndProofState extends State<PasswordAndProof> with _Asking {
  late final _who = IdentityController(isTied: widget.session.isTied);

  @override
  void _heard(ApiException error) => _who.heard(error);

  final _code = TextEditingController();

  @override
  void dispose() {
    _who.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _act() => prove(
    widget.session,
    widget.status,
    _code.text,
    (proof) => widget.onAction(_who.identity, proof),
    purpose: widget.purpose,
  );

  @override
  Widget build(BuildContext context) => _Step(
    title: widget.title,
    action: widget.action,
    isBusy: isBusy,
    problem: problem,
    who: _who,
    onAction: _act,
    children: [
      Text(widget.text),
      IdentityField(
        session: widget.session,
        controller: _who,
        aim: widget.aim,
        isEnabled: !isBusy,
        autofocus: true,
        onSubmitted: widget.status.isOn ? null : _act,
      ),
      ..._proofFields(
        widget.status,
        _code,
        isEnabled: !isBusy,
        onSubmitted: _act,
      ),
    ],
  );
}

List<ProofDevice> _kindsOf(TwoFactorStatus status) => [
  if (status.keys.isNotEmpty) ProofDevice.key,
  if (status.cards.isNotEmpty) ProofDevice.card,
];

List<ProofDevice> _usable(TwoFactorStatus status) => [
  ..._kindsOf(status).where((one) => one.worksHere),
];

/// Does [action], and once more with the second step if the server asks for it. Answers
/// false if the person changed their mind.
Future<bool> withSecondStep(
  BuildContext context, {
  required ServerAddress server,
  required CardPurpose purpose,
  required Future<void> Function(Proof? proof) action,
}) async {
  try {
    await action(null);
    return true;
  } on ApiException catch (error) {
    if (error.problem != ApiProblem.codeNeeded || !context.mounted) rethrow;
    final isDone = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SecondStepDialog(
        server: server,
        purpose: purpose,
        asked: error.secondStep,
        action: action,
      ),
    );
    return isDone ?? false;
  }
}

class _SecondStepDialog extends StatefulWidget {
  const _SecondStepDialog({
    required this.server,
    required this.purpose,
    required this.asked,
    required this.action,
  });

  final ServerAddress server;
  final CardPurpose purpose;
  final SecondStep? asked;
  final Future<void> Function(Proof? proof) action;

  @override
  State<_SecondStepDialog> createState() => _SecondStepDialogState();
}

class _SecondStepDialogState extends State<_SecondStepDialog> with _Asking {
  final _code = TextEditingController();

  /// Good for one try.
  late SecondStep? _unused = widget.asked;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<Proof?> _prove() async {
    if (_code.text.trim().isNotEmpty || devicesFor(widget.asked).isEmpty) {
      return CodeProof(_code.text);
    }
    var step = _unused;
    _unused = null;
    if (step == null) {
      try {
        await widget.action(null);
        if (mounted) Navigator.pop(context, true);
        return null;
      } on ApiException catch (error) {
        step = error.secondStep;
        if (step == null) rethrow;
      }
    }
    if (!mounted) return null;
    return proveWithDevice(context, widget.server, step, widget.purpose);
  }

  Future<void> _goOn() => ask(() async {
    final proof = await _prove();
    if (proof == null) return;
    await widget.action(proof);
    if (mounted) Navigator.pop(context, true);
  });

  @override
  Widget build(BuildContext context) {
    final devices = devicesFor(widget.asked);
    return _Step(
      title: devices.isEmpty ? 'Enter your code' : 'Confirm that it is you',
      action: 'Go on',
      isBusy: isBusy,
      problem: problem,
      onAction: _goOn,
      children: [
        if (devices.isNotEmpty)
          Text(
            'Null9 then asks for your '
            '${devices.map((one) => one.label).join(' or ')}. '
            "Don't have it with you? Type a code instead.",
          ),
        CodeField(
          controller: _code,
          isEnabled: !isBusy,
          hasApp: widget.asked?.hasApp ?? true,
          autofocus: devices.isEmpty,
          onSubmitted: _goOn,
        ),
      ],
    );
  }
}

/// Such as "a security key or a smart card".
String _devicesOf(TwoFactorStatus status, {bool many = false}) =>
    _kindsOf(status)
        .map((one) => many ? '${one.label}s' : 'a ${one.label}')
        .join(' or ');

/// What to fill in for the second step, if the account has one.
List<Widget> _proofFields(
  TwoFactorStatus status,
  TextEditingController code, {
  required bool isEnabled,
  VoidCallback? onSubmitted,
}) => [
  if (status.isOn) ...[
    if (status.devices > 0)
      Text(
        _usable(status).isEmpty
            ? "This device can't use ${_devicesOf(status, many: true)}, so it "
                  'takes a code.'
            : 'Null9 then asks for your '
                  '${_usable(status).map((one) => one.label).join(' or ')}. '
                  "Don't have it with you? Type a code instead.",
      ),
    CodeField(
      controller: code,
      isEnabled: isEnabled,
      hasApp: status.hasApp,
      onSubmitted: onSubmitted,
    ),
  ],
];

/// Takes a code from the app or a recovery code, so it can't ask for a number keyboard.
class CodeField extends StatelessWidget {
  const CodeField({
    super.key,
    required this.controller,
    required this.isEnabled,
    required this.onSubmitted,
    this.hasApp = true,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final bool isEnabled;

  /// Whether the account has an authenticator app. Otherwise only recovery codes work.
  final bool hasApp;
  final bool autofocus;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => LabelledField(
    label: hasApp ? 'Code from your authenticator app' : 'Recovery code',
    help: hasApp
        ? "Can't use the app? Type one of your recovery codes instead."
        : 'Each one works once.',
    controller: controller,
    isEnabled: isEnabled,
    autofocus: autofocus,
    autofillHints: hasApp ? const [AutofillHints.oneTimeCode] : null,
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
    this.who,
  });

  /// Until it is ready, the button does nothing.
  final IdentityController? who;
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
      ListenableBuilder(
        listenable: who ?? const AlwaysStoppedAnimation(null),
        builder: (_, _) => FilledButton(
          onPressed: isBusy || !(who?.isReady ?? true) ? null : onAction,
          child: Text(isBusy ? 'One moment…' : action),
        ),
      ),
    ],
  );
}

/// Shows the codes, which nobody can show again.
class _RecoveryCodes extends StatelessWidget {
  const _RecoveryCodes(this.codes, {required this.lost});

  final List<String> codes;

  /// What they are for the loss of.
  final String lost;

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
            Text(
              'Two-factor sign-in is on. If you lose your $lost, '
              'each of these lets you sign in once.',
            ),
            _Copyable(
              text: codes.join('\n'),
              what: 'Recovery codes',
              button: 'Copy codes',
              said: 'Recovery codes copied.',
            ),
            Text(
              'Keep them somewhere safe, and not only together with your $lost. '
              'Null9 cannot show them again. Without them and your $lost, only '
              'the person who runs the server can let you back in.',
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
    required this.what,
    required this.button,
    required this.said,
  });

  final String text;

  /// What the text is, for when streamer mode hides it.
  final String what;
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
      Covered(
        what: widget.what,
        child: SelectableText(
          widget.text,
          style: const TextStyle(
            fontFamily: 'Atkinson Hyperlegible Mono',
            fontSize: 17,
            height: 1.6,
          ),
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
