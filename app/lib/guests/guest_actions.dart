import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/names.dart';
import '../permissions/parts.dart';
import '../screens/menu_parts.dart';
import '../state/session.dart';

/// What a member can do about a guest in the call in [channel], as menu entries. There is
/// no account, so nothing else can be done.
List<Widget> guestActions(
  BuildContext context,
  Session session,
  String userId,
  Channel channel,
) {
  final caller = session.callers(channel.id)[userId];
  final api = session.api.permissions;
  return [
    if (caller != null && channel.may('mute_members'))
      MenuRow(
        icon: caller.isMuted ? Icons.mic_none : Icons.mic_off_outlined,
        text: caller.isMuted ? 'End mute for everyone' : 'Mute for everyone',
        onPressed: () => attempt(
          context,
          session,
          () =>
              api.setMutedInCall(channel.id, userId, isMuted: !caller.isMuted),
        ),
      ),
    if (channel.may('take_out_members'))
      MenuRow(
        icon: Icons.logout,
        text: 'Take out and end the pass…',
        onPressed: () => _takeOut(context, session, userId, channel),
      ),
  ];
}

Future<void> _takeOut(
  BuildContext context,
  Session session,
  String userId,
  Channel channel,
) async {
  final api = session.api.permissions;
  final name = session.nameOf(userId);
  final from = switch (session.guestSignOf(userId)?.host) {
    final host? => 'The pass from $host',
    null => 'Their pass',
  };
  // Not everyone who may take people out sees the passes.
  List<String>? others;
  try {
    others = [
      for (final pass in await api.guestPasses(channel.id))
        if (pass.guests.any((one) => one.id == userId))
          for (final one in pass.guests)
            if (one.id != userId) one.name,
    ];
  } on ApiException {
    others = null;
  }
  if (!context.mounted) return;
  await askFirst(
    context,
    session,
    title: 'Take $name out?',
    text: switch (others) {
      null || [] =>
        '$from ends too, so the link no longer works. '
            '${others == null ? 'Anyone else who came with it is out as well. ' : ''}'
            'Coming back takes a new one.',
      [final other] =>
        '$from ends, and $other came with it too. Both are taken out.',
      _ =>
        '$from ends, and ${listed(others)} came with it too. All of them are '
            'taken out.',
    },
    action: switch (others?.length ?? 0) {
      0 => 'Take out',
      1 => 'Take both out',
      _ => 'Take all out',
    },
    onAction: () async {
      await api.setTakenOut(channel.id, userId, isTakenOut: true);
      await session.reload();
    },
  );
}
