import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../api/null9_api.dart';
import '../certificates/card_order.dart';
import '../own_login/models.dart';
import '../permissions/names.dart';
import '../state/app_model.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../two_factor/models.dart';
import '../two_factor/two_factor_dialogs.dart';
import 'backup_dialogs.dart' show backupTime;
import 'backup_parts.dart';
import 'compare_codes.dart';
import 'copy_card.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';

/// In place of the conversations, until this device can have them.
class AddThisDevice extends StatelessWidget {
  const AddThisDevice({super.key, required this.session, required this.direct});

  final Session session;
  final DirectMessages direct;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: direct,
    builder: (context, _) => Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(
          padding: context.palette.page(),
          children: [
            for (final part in _parts(context))
              Padding(padding: const EdgeInsets.only(bottom: 16), child: part),
          ],
        ),
      ),
    ),
  );

  List<Widget> _parts(BuildContext context) {
    const text = TextStyle(fontSize: 16, height: 1.5);
    final none = TextButton(
      onPressed: () => unawaited(showStartOver(context, session, direct)),
      child: const Text('I have no other device'),
    );
    final here = direct.ownDevices.where((one) => one.isThis).firstOrNull;
    return switch (direct.access) {
      DirectAccess.noKeyStore => const [
        DirectCard(
          icon: Icons.info_outline,
          title: 'Private messages need a key store',
          text:
              'Null9 keeps the keys of your conversations in the key store of the '
              'system, and this computer has none that works. On Linux, install '
              'GNOME Keyring or KWallet, sign in again, and start Null9.',
        ),
      ],
      DirectAccess.notApproved => [
        const Text(
          'Only your own devices can read your private messages. So one that you '
          'use already has to let this one in.',
          style: text,
        ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton(
              onPressed: () =>
                  unawaited(tryDirect(context, direct.askToBeApproved)),
              child: const Text('Ask my other device'),
            ),
            none,
          ],
        ),
      ],
      DirectAccess.waiting => switch (here == null
          ? null
          : direct.ownCode(here)) {
        final code? => [
          OwnCode(
            key: ValueKey(code),
            direct: direct,
            device: here!,
            code: code,
            onDifferent: () async {},
            onSignOut: () => tryDirect(context, () => direct.endDevice(here)),
          ),
        ],
        null => [
          const DirectCard(
            icon: Icons.hourglass_empty,
            title: 'Waiting for your other device',
            text:
                'Open Null9 there. It asks whether this new device is yours, and '
                'then both show a code.',
          ),
          Align(alignment: AlignmentDirectional.centerStart, child: none),
        ],
      },
      _ => const [],
    };
  }
}

/// A code that both devices of the person show, with the question whether it is the same.
class OwnCode extends StatefulWidget {
  const OwnCode({
    super.key,
    required this.direct,
    required this.device,
    required this.code,
    required this.onDifferent,
    this.onDone,
    this.onSignOut,
  });

  final DirectMessages direct;
  final OwnDevice device;
  final String code;
  final Future<void> Function() onDifferent;
  final VoidCallback? onDone;

  /// Only on the new device, which nobody let in.
  final VoidCallback? onSignOut;

  @override
  State<OwnCode> createState() => _OwnCodeState();
}

class _OwnCodeState extends State<OwnCode> {
  late final Timer _waiting;
  bool _mayAnswer = false;
  bool _isConfirmed = false;
  bool _isDifferent = false;

  @override
  void initState() {
    super.initState();
    _waiting = Timer(answerAfter, () => setState(() => _mayAnswer = true));
  }

  @override
  void dispose() {
    _waiting.cancel();
    super.dispose();
  }

  Future<void> _same() async {
    setState(() => _mayAnswer = false);
    var isDone = false;
    await tryDirect(
      context,
      () async => isDone = await widget.direct.confirmOwnCode(
        widget.device,
        seen: widget.code,
      ),
    );
    if (!mounted) return;
    if (isDone) widget.onDone?.call();
    setState(() {
      _isConfirmed = isDone;
      _mayAnswer = !isDone;
    });
  }

  Future<void> _different() async {
    setState(() => _isDifferent = true);
    await widget.onDifferent();
  }

  @override
  Widget build(BuildContext context) {
    const text = TextStyle(fontSize: 16, height: 1.5);
    if (_isDifferent) {
      return DirectCard(
        icon: Icons.warning_amber_rounded,
        isWarning: true,
        title: 'This device was not let in',
        text:
            'Someone else may have tried to get in. Press “It is different” on '
            'your other device too, and change your password.',
        actions: [
          if (widget.onSignOut case final signOut?)
            OutlinedButton(
              onPressed: signOut,
              child: const Text('Sign out here'),
            ),
        ],
      );
    }
    final isHere = widget.device.isThis;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Text(
          isHere
              ? 'Open Null9 on your other device. Both show a code. Is it the same?'
              : 'Look at “${widget.device.name}”. Both show a code. Is it the same?',
          style: text,
        ),
        CodeBox(widget.code),
        if (_isConfirmed)
          const Text('Now confirm it on your other device too.', style: text)
        else
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton(
                onPressed: () => unawaited(_different()),
                child: const Text('It is different'),
              ),
              FilledButton(
                onPressed: _mayAnswer ? () => unawaited(_same()) : null,
                child: const Text('It is the same'),
              ),
            ],
          ),
      ],
    );
  }
}

/// Goes on without the devices before, after the password and the second step.
Future<void> showStartOver(
  BuildContext context,
  Session session,
  DirectMessages direct,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final TwoFactorStatus status;
  try {
    status = await session.api.twoFactor();
  } on ApiException catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => PasswordAndProof(
      session: session,
      status: status,
      title: 'Start over without your other device?',
      text:
          'Your older messages stay behind. If you kept a locked backup, its code '
          'brings them back after this. People you write with see that no device '
          'of yours confirmed this one.',
      action: 'Start over',
      purpose: CardPurpose.startOver,
      aim: LoginAim.startOver,
      onAction: (who, proof) => direct.startOver(who, proof: proof),
    ),
  );
}

/// Ends the sign-in of a device that is not the person's.
Future<void> _refuse(
  BuildContext context,
  DirectMessages direct,
  OwnDevice device,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var letIn = const <OwnDevice>[];
  if (!await tryDirect(
    context,
    () async => letIn = await direct.endDevice(device),
  )) {
    return;
  }
  if (!navigator.mounted) return;
  final names = listed([for (final one in letIn) '“${one.name}”']);
  final endsMore = await showDialog<bool>(
    context: navigator.context,
    builder: (context) => AlertDialog(
      title: Text('“${device.name}” is signed out'),
      content: SizedBox(
        width: 420,
        child: Text(
          [
            'If someone else used it, they know your password. Change your password '
                'now, in the settings under Account.',
            if (letIn.isNotEmpty)
              'It let in $names, and none of your other devices did. If '
                  '${letIn.length == 1 ? 'that is' : 'those are'} not yours, end '
                  '${letIn.length == 1 ? 'that sign-in' : 'those sign-ins'} too.',
          ].join('\n\n'),
          style: const TextStyle(fontSize: 16, height: 1.5),
        ),
      ),
      actions: [
        if (letIn.isNotEmpty)
          TextButton(
            style: harmful(context),
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              letIn.length == 1
                  ? 'End that sign-in too'
                  : 'End those sign-ins too',
            ),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );
  if (endsMore != true) return;
  for (final one in letIn) {
    if (!navigator.mounted) return;
    await _refuse(navigator.context, direct, one);
  }
}

/// Lets [device] in after the person compared its code.
Future<void> showApprove(
  BuildContext context,
  DirectMessages direct,
  OwnDevice device,
) async {
  final isDifferent = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text('Add “${device.name}”'),
      content: SizedBox(
        width: 440,
        child: ListenableBuilder(
          listenable: direct,
          builder: (context, _) => switch (direct.ownCode(device)) {
            final code? => OwnCode(
              key: ValueKey(code),
              direct: direct,
              device: device,
              code: code,
              onDifferent: () async => Navigator.pop(context, true),
              onDone: () => Navigator.pop(context),
            ),
            null => const Text(
              'Waiting for the other device…',
              style: TextStyle(fontSize: 16),
            ),
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Not now'),
        ),
      ],
    ),
  );
  if (isDifferent == true && context.mounted) {
    await _refuse(context, direct, device);
  }
}

/// The person's own devices in a window.
Future<void> showOwnDevices(BuildContext context, Session session) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Your devices'),
        content: SizedBox(width: 480, child: OwnDevices(session: session)),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );

/// The person's own devices, with what can be done about each.
class OwnDevices extends StatelessWidget {
  const OwnDevices({super.key, required this.session});

  final Session session;

  static String _about(OwnDevice device) => switch (device.state) {
    _ when device.isThis => 'This device',
    OwnDeviceState.isNew when device.startedOver =>
      'Started over. None of your devices confirmed it',
    OwnDeviceState.isNew => "Can't read your private messages",
    OwnDeviceState.waiting => 'Waits to be let in',
    OwnDeviceState.comparing => 'Compare its code',
    OwnDeviceState.approved => 'Reads your private messages',
    OwnDeviceState.ended => 'Signed out, but its key is still trusted',
  };

  @override
  Widget build(BuildContext context) {
    final direct = session.direct;
    if (direct == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: direct,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          for (final device in direct.ownDevices)
            Row(
              key: ValueKey(device.sessionId),
              spacing: 12,
              children: [
                const Icon(Icons.devices_outlined),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(device.name, style: const TextStyle(fontSize: 16)),
                      Text(
                        _about(device),
                        style: TextStyle(
                          fontSize: 14,
                          color: context.palette.muted,
                        ),
                      ),
                      if (_mayCopy(direct, device))
                        TextButton(
                          // In line with the words above it.
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          onPressed: () => unawaited(
                            startCopy(context, direct, device.sessionId),
                          ),
                          child: Text(
                            'Copy your messages to it',
                            semanticsLabel:
                                'Copy your messages to ${device.name}',
                          ),
                        ),
                    ],
                  ),
                ),
                if (!device.isThis) _button(context, direct, device),
              ],
            ),
        ],
      ),
    );
  }

  /// Nothing can be copied before this device may read anything itself.
  static bool _mayCopy(DirectMessages direct, OwnDevice device) =>
      !device.isThis &&
      device.state == OwnDeviceState.approved &&
      direct.access == DirectAccess.ready &&
      direct.chats.isNotEmpty &&
      direct.copies.every((copy) => copy.sessionId != device.sessionId);

  Widget _button(
    BuildContext context,
    DirectMessages direct,
    OwnDevice device,
  ) => switch (device.state) {
    OwnDeviceState.waiting || OwnDeviceState.comparing => FilledButton(
      onPressed: () => unawaited(_approve(context, direct, device)),
      child: const Text('Let it in'),
    ),
    OwnDeviceState.ended => OutlinedButton(
      onPressed: () => unawaited(_end(context, direct, device)),
      child: const Text('Stop trusting'),
    ),
    _ => OutlinedButton(
      onPressed: () => unawaited(_end(context, direct, device)),
      child: const Text('End its sign-in'),
    ),
  };

  Future<void> _end(
    BuildContext context,
    DirectMessages direct,
    OwnDevice device,
  ) {
    final hasEnded = device.state == OwnDeviceState.ended;
    return askThenDo(
      context,
      session,
      title: hasEnded
          ? 'Stop trusting “${device.name}”?'
          : 'End the sign-in of “${device.name}”?',
      action: hasEnded ? 'Stop trusting' : 'End it',
      onAction: () => direct.endDevice(device),
      children: const [
        Text(
          "It can't read anything new. People you write with are told not to "
          'trust it any more, also if it comes back.',
          style: TextStyle(fontSize: 16, height: 1.5),
        ),
        Text(
          'What was on it stays on it. Its screen lock protects that.',
          style: TextStyle(fontSize: 16, height: 1.5),
        ),
      ],
    );
  }
}

Future<void> _approve(
  BuildContext context,
  DirectMessages direct,
  OwnDevice device,
) async {
  if (device.state != OwnDeviceState.comparing &&
      !await tryDirect(context, () => direct.beginApproval(device))) {
    return;
  }
  if (context.mounted) await showApprove(context, direct, device);
}

/// Above everything else: a device that the person has to say something about.
class DirectNotes extends StatelessWidget {
  const DirectNotes({
    super.key,
    required this.session,
    required this.open,
    required this.onChat,
  });

  final Session session;

  /// The conversation on screen, which has its own warning.
  final DirectChat? open;
  final void Function(DirectChat chat) onChat;

  /// Changes when there is something else to say.
  static Object? newsOf(Session session) => switch (session.direct) {
    final direct? => [
      for (final chat in direct.chats)
        if (chat.hold is HoldOwnDevice) chat.key,
      for (final OwnDevice(:sessionId, :state) in direct.ownDevices)
        (sessionId, state),
      for (final copy in direct.copies) (copy.sessionId, copy.state),
      direct.backup.state,
    ].join(),
    null => null,
  };

  @override
  Widget build(BuildContext context) {
    final direct = session.direct;
    if (direct == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: direct,
      builder: (context, _) => Column(
        children: [
          if (direct.access == DirectAccess.ready)
            for (final note in _notes(context, direct))
              Padding(padding: context.palette.notice, child: note),
        ],
      ),
    );
  }

  List<Widget> _notes(BuildContext context, DirectMessages direct) => [
    for (final chat in direct.chats)
      if (chat.hold is HoldOwnDevice && chat != open)
        DirectCard(
          key: ValueKey(('unknown', chat.key)),
          icon: Icons.warning_amber_rounded,
          isWarning: true,
          title: "A device that you don't know can read a private conversation",
          actions: [
            OutlinedButton(
              onPressed: () => onChat(chat),
              child: const Text('Look'),
            ),
          ],
        ),
    for (final device in direct.ownDevices)
      if (device.isThis)
        ...const []
      else if (device.startedOver && device.state == OwnDeviceState.isNew)
        DirectCard(
          key: ValueKey(('over', device.sessionId)),
          icon: Icons.warning_amber_rounded,
          isWarning: true,
          title: 'Someone started over with your account',
          text:
              '“${device.name}” goes on without your other devices. If that was '
              'not you, end its sign-in and change your password.',
          actions: [
            FilledButton(
              style: harmful(context),
              onPressed: () => unawaited(_refuse(context, direct, device)),
              child: const Text('End that sign-in'),
            ),
          ],
        )
      else if (device.state == OwnDeviceState.waiting ||
          device.state == OwnDeviceState.comparing)
        DirectCard(
          key: ValueKey(('new', device.sessionId)),
          icon: Icons.shield_outlined,
          title: 'Is this new device yours?',
          text: '“${device.name}” wants to read your conversations.',
          actions: [
            OutlinedButton(
              onPressed: () => unawaited(_refuse(context, direct, device)),
              child: const Text('Not mine'),
            ),
            FilledButton(
              onPressed: () => unawaited(_approve(context, direct, device)),
              child: const Text('It is mine'),
            ),
          ],
        ),
    for (final copy in direct.copies)
      CopyCard(
        key: ValueKey(('copy', copy.sessionId, copy.state)),
        direct: direct,
        copy: copy,
      ),
    if (direct.backup.asks)
      BackupCard(
        key: ValueKey(('backup', direct.backup.state)),
        session: session,
        direct: direct,
      ),
  ];
}

/// What signing out of the last device does to the messages.
String _lastDevice(
  BuildContext context,
  DirectBackup backup,
) => switch (backup) {
  DirectBackup(
    state: DirectBackupState.on ||
        DirectBackupState.needsNewCode ||
        DirectBackupState.locked,
    :final updatedAt?,
  ) =>
    'When you sign out, your direct messages are deleted here. Your locked '
        'backup from ${backupTime(context, updatedAt)} stays on the server, and '
        'only its code opens it. What came after that is gone.',
  _ =>
    'When you sign out, your direct messages are deleted here. Nobody can bring '
        'them back, not even whoever runs the server.',
};

/// Signs out, after a question if private messages are on this device, or [alwaysAsks].
Future<void> signOutOf(
  BuildContext context,
  AppModel app,
  Session session, {
  bool alwaysAsks = false,
}) async {
  final direct = session.readyDirect;
  if (direct == null && !alwaysAsks) return app.signOut();
  final isLast =
      direct != null &&
      !direct.ownDevices.any(
        (one) => !one.isThis && one.state == OwnDeviceState.approved,
      );
  final isSure = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: isLast
          ? Icon(Icons.warning_amber_rounded, color: context.palette.danger)
          : null,
      title: Text(isLast ? 'This is your last device' : 'Sign out here?'),
      content: SizedBox(
        width: 440,
        child: Text(
          direct == null
              ? 'You need your password to come back.'
              : isLast
              ? _lastDevice(context, direct.backup)
              : 'Your direct messages are deleted here. They stay on your other '
                    'devices.',
          style: const TextStyle(fontSize: 16, height: 1.5),
        ),
      ),
      actions: [
        Careful(
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ),
        FilledButton(
          style: isLast ? harmful(context) : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(isLast ? 'Sign out and delete' : 'Sign out'),
        ),
      ],
    ),
  );
  if (isSure == true) await app.signOut();
}
