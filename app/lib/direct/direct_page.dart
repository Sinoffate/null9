import 'package:material_ui/material_ui.dart';

import '../profiles/person_picture.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'ask_to_connect.dart';
import 'backup_parts.dart';
import 'direct_messages.dart';
import 'direct_parts.dart';
import 'own_devices.dart';

/// The page of the settings about private conversations: who may write, who is blocked, and
/// the person's own devices.
class DirectPage extends StatelessWidget {
  const DirectPage({super.key, required this.session});

  final Session session;

  static const _choices = {
    WhoMayWrite.accepted: (
      'People I accept',
      'Messages of someone new wait until you accept them.',
    ),
    WhoMayWrite.everyone: (
      'Everyone who shares a server with me',
      'Their messages arrive at once.',
    ),
    WhoMayWrite.nobodyNew: (
      'Nobody new',
      'Only friends, and people you already write with.',
    ),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([session, session.direct]),
    builder: (context, _) {
      final direct = session.direct;
      if (direct == null) return const SizedBox.shrink();
      final muted = TextStyle(fontSize: 14, color: context.palette.muted);
      final blocked = [...?session.whisperChoices?.blocked];
      return Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: Material(
            type: MaterialType.transparency,
            child: ListView(
              padding: context.palette.page(),
              children: [
                const PageHeading('Who may write to you'),
                RadioGroup<WhoMayWrite>(
                  groupValue: direct.whoMayWrite,
                  onChanged: (choice) =>
                      tryDirect(context, () => direct.setWhoMayWrite(choice!)),
                  child: Column(
                    children: [
                      for (final MapEntry(key: choice, value: (title, about))
                          in _choices.entries)
                        RadioListTile(
                          contentPadding: EdgeInsets.zero,
                          value: choice,
                          title: Text(title),
                          subtitle: Text(about),
                        ),
                    ],
                  ),
                ),
                if (direct.connectDirectly case final isOn?) ...[
                  const SizedBox(height: 24),
                  const PageHeading('How messages travel'),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: isOn,
                    title: const Text('Connect directly'),
                    subtitle: const Text(
                      '$aboutConnecting If it is off, or no direct way works, the '
                      'server passes everything on, sealed.',
                    ),
                    onChanged: (isOn) => tryDirect(
                      context,
                      () => direct.setConnectDirectly(isOn),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                PageHeading(
                  blocked.isEmpty ? 'Blocked' : 'Blocked, ${blocked.length}',
                ),
                const SizedBox(height: 8),
                for (final id in blocked)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: _blocked(context, id),
                  ),
                Text(
                  "People you block are not told. They can't write to you, whisper "
                  'to you or poke you. You block someone in their menu or in a '
                  'conversation.',
                  style: muted,
                ),
                const SizedBox(height: 24),
                const PageHeading('Your devices'),
                const SizedBox(height: 8),
                OwnDevices(session: session),
                if (direct.access == DirectAccess.ready) ...[
                  const SizedBox(height: 24),
                  const PageHeading('Locked backup'),
                  const SizedBox(height: 8),
                  BackupSettings(session: session, direct: direct),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _blocked(BuildContext context, String id) {
    final name =
        session.currentNameOf(id) ??
        [
          for (final chat in session.direct?.chats ?? const <DirectChat>[])
            for (final person in chat.others)
              if (person.id == id) person.name,
        ].firstOrNull ??
        'Someone on none of your servers';
    return Row(
      spacing: 12,
      children: [
        PersonPicture(id: id, name: name, size: 34),
        Expanded(child: Text(name, style: const TextStyle(fontSize: 16))),
        OutlinedButton(
          onPressed: () => tryDirect(
            context,
            () => session.setWhispersBlocked(id, blocked: false),
          ),
          child: Text('Unblock', semanticsLabel: 'Unblock $name'),
        ),
      ],
    );
  }
}
