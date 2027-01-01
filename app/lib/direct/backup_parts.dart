import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../files/file_list.dart' show sizeText;
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'backup_dialogs.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';

const _needsNewCode = 'Your backup needs a new code';

String _whyNewCode(DirectBackup backup) => backup.wasOpened
    ? 'A device that you lost may still have the key of your backup. Nothing is '
          'added to it until you make a new code. The old code then stops working.'
    : 'A device whose sign-in you ended had the key of your backup. Nothing is '
          'added to it until you make a new code. The old code then stops working.';

/// Above the conversations: asks about the locked backup, if there is something to ask.
class BackupCard extends StatelessWidget {
  const BackupCard({super.key, required this.session, required this.direct});

  final Session session;
  final DirectMessages direct;

  @override
  Widget build(BuildContext context) {
    final backup = direct.backup;
    Widget notNow(String text) => OutlinedButton(
      onPressed: () => unawaited(tryDirect(context, direct.putOffBackup)),
      child: Text(text),
    );
    return switch (backup.state) {
      DirectBackupState.off => DirectCard(
        icon: Icons.lock_outline,
        title: 'Keep a locked backup of your private messages?',
        text:
            'If you lose all your devices, a code brings the messages back. '
            'Without it, they are gone.',
        actions: [
          notNow('Not now'),
          FilledButton(
            onPressed: () =>
                unawaited(showTurnOnBackup(context, session, direct)),
            child: const Text('Tell me more'),
          ),
        ],
      ),
      DirectBackupState.locked => DirectCard(
        icon: Icons.lock_outline,
        title: 'Bring back your messages?',
        text: switch (backup.updatedAt) {
          final time? =>
            'There is a locked backup from ${backupTime(context, time)}. Its '
                'code opens it.',
          null => 'There is a locked backup. Its code opens it.',
        },
        actions: [
          notNow('Not now'),
          FilledButton(
            onPressed: () =>
                unawaited(showRestoreBackup(context, session, direct)),
            child: const Text('Enter the code'),
          ),
        ],
      ),
      DirectBackupState.needsNewCode => DirectCard(
        icon: Icons.warning_amber_rounded,
        isWarning: true,
        title: _needsNewCode,
        text: _whyNewCode(backup),
        actions: [
          notNow('Later'),
          FilledButton(
            onPressed: () =>
                unawaited(showTurnOnBackup(context, session, direct)),
            child: const Text('Make a new code'),
          ),
        ],
      ),
      DirectBackupState.unknown ||
      DirectBackupState.on => const SizedBox.shrink(),
    };
  }
}

/// The part of the settings about the locked backup.
class BackupSettings extends StatelessWidget {
  const BackupSettings({
    super.key,
    required this.session,
    required this.direct,
  });

  final Session session;
  final DirectMessages direct;

  @override
  Widget build(BuildContext context) {
    final backup = direct.backup;
    final state = backup.state;
    final muted = TextStyle(fontSize: 14, color: context.palette.muted);
    final isOn =
        state == DirectBackupState.on ||
        state == DirectBackupState.needsNewCode;
    void turnOn() => unawaited(showTurnOnBackup(context, session, direct));
    void delete() => unawaited(showDeleteBackup(context, session, direct));
    void restore({required bool hasKey}) =>
        unawaited(showRestoreBackup(context, session, direct, hasKey: hasKey));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state == DirectBackupState.locked) ...[
          Text(
            _about(context, backup),
            style: const TextStyle(fontSize: 16, height: 1.5),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(
              onPressed: () => restore(hasKey: false),
              child: const Text('Enter the code'),
            ),
          ),
        ] else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep a locked backup'),
            subtitle: Text(_about(context, backup)),
            value: isOn,
            onChanged: state == DirectBackupState.unknown
                ? null
                : (on) => on ? turnOn() : delete(),
          ),
        if (backup.problem.isNotEmpty) Problem(backup.problem),
        if (state == DirectBackupState.needsNewCode)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_whyNewCode(backup), style: muted),
          ),
        if (isOn)
          _Choice(Icons.edit_outlined, 'Make a new code', onPressed: turnOn),
        if (state == DirectBackupState.on && backup.updatedAt != null)
          _Choice(
            Icons.history,
            'Bring back messages from it',
            onPressed: () => restore(hasKey: true),
          ),
        if (isOn || state == DirectBackupState.locked)
          _Choice(
            Icons.delete_outline,
            'Delete the backup',
            onPressed: delete,
            isHarmful: true,
          ),
        if (isOn)
          Text(
            "The code can't be shown again. If you lost it, make a new one while you "
            'still have this device.',
            style: muted,
          ),
      ],
    );
  }

  String _about(BuildContext context, DirectBackup backup) {
    final when = switch (backup.updatedAt) {
      final time? => backupTime(context, time),
      null => null,
    };
    return switch (backup.state) {
      DirectBackupState.unknown =>
        'Null9 finds out whether you have one. This needs a connection.',
      DirectBackupState.off =>
        'If you lose all your devices, a code brings your messages back.',
      DirectBackupState.on || DirectBackupState.needsNewCode =>
        when == null
            ? 'Null9 makes it now. Its code opens nothing until that is done.'
            : 'Last added $when, ${sizeText(backup.size)}.',
      DirectBackupState.locked =>
        "There is a backup${when == null ? '' : ' from $when'} that this "
            'device can not open without its code.',
    };
  }
}

class _Choice extends StatelessWidget {
  const _Choice(
    this.icon,
    this.text, {
    required this.onPressed,
    this.isHarmful = false,
  });

  final IconData icon;
  final String text;
  final VoidCallback onPressed;
  final bool isHarmful;

  @override
  Widget build(BuildContext context) {
    final color = isHarmful ? context.palette.danger : null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(text, style: TextStyle(color: color)),
      onTap: onPressed,
    );
  }
}
