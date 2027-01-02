import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../permissions/parts.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/covered.dart';
import '../theme/palette.dart';
import 'game_address.dart';
import 'game_server.dart';
import 'game_server_words.dart';

/// Opens a window that leaves the buttons of the call free. Escape closes it.
Future<T?> _show<T>(
  BuildContext context,
  Widget window, {

  /// Whether a button in it has the keyboard at first.
  bool hasFocus = false,
}) => showCallWindow<T>(
  context,
  Builder(
    builder: (context) => CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
      },
      child: Focus(autofocus: !hasFocus, skipTraversal: true, child: window),
    ),
  ),
  keepsCall: true,
);

/// Shows where to join, which is on no page, because someone may be sharing the screen.
Future<void> showAddressWindow(
  BuildContext context,
  GameServer one,
  GameAddress? address, {
  required VoidCallback onCopy,
}) => _show(
  context,
  CallWindow(
    title: one.name,
    close: 'Close',
    actions: [
      if (address != null)
        FilledButton(onPressed: onCopy, child: const Text('Copy address')),
    ],
    children: [
      if (address == null)
        const Text(
          'This address does not work. Whoever runs this server can correct it',
          style: TextStyle(fontSize: 16),
        )
      else
        Covered(
          what: 'The address',
          child: SelectableText(
            '$address',
            style: const TextStyle(fontSize: 18),
          ),
        ),
    ],
  ),
);

/// Shows the names that people have in a game.
Future<void> showPlayersWindow(
  BuildContext context,
  Session session,
  String serverId,
  GameServer one,
) => _show(
  context,
  ListenableBuilder(
    listenable: session.gameServers,
    builder: (context, _) {
      final now = session.gameServers.find(serverId, one.id);
      return CallWindow(
        title: one.name,
        close: 'Close',
        children: now == null
            ? const [Text('It is no longer shown here.')]
            : [
                Text(
                  gameServerSays(
                    context,
                    session.gameServers,
                    serverId,
                    now,
                  ).text,
                  style: const TextStyle(fontSize: 16),
                ),
                ?_names(now),
              ],
      );
    },
  ),
);

/// Null where the game or the host says none.
Widget? _names(GameServer one) {
  final names = [
    for (final name in one.playerNames ?? const <String>[])
      if (oneLine(name) case final name when name.isNotEmpty) name,
  ];
  if (names.isEmpty) return null;
  final more = (one.players ?? 0) - names.length;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      const Muted('Their names in the game'),
      Covered(
        what: 'The names',
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final name in names) _Name(name),
            if (more > 0) Muted('and $more more'),
          ],
        ),
      ),
    ],
  );
}

class _Name extends StatelessWidget {
  const _Name(this.name);

  final String name;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 220),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    decoration: BoxDecoration(
      color: context.palette.line,
      borderRadius: context.palette.corners,
    ),
    child: Text(
      name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15),
    ),
  );
}

/// Asks before a restart, and says who is playing. True once it was asked for.
Future<bool> showRestartWindow(
  BuildContext context,
  Session session,
  String serverId,
  GameServer one,
) async {
  unawaited(session.gameServers.load(serverId));
  return await _show<bool>(
        context,
        _RestartWindow(session: session, serverId: serverId, one: one),
        hasFocus: true,
      ) ??
      false;
}

class _RestartWindow extends StatefulWidget {
  const _RestartWindow({
    required this.session,
    required this.serverId,
    required this.one,
  });

  final Session session;
  final String serverId;
  final GameServer one;

  @override
  State<_RestartWindow> createState() => _RestartWindowState();
}

class _RestartWindowState extends State<_RestartWindow> {
  bool _isBusy = false;
  String? _problem;

  Future<void> _restart() async {
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await widget.session.gameServers.restart(widget.serverId, widget.one.id);
      if (mounted) Navigator.pop(context, true);
      return;
    } on ApiException catch (error) {
      _problem = problemText(widget.session, error);
    }
    if (mounted) setState(() => _isBusy = false);
  }

  Widget _playing(BuildContext context, GameServer? now) {
    final says = now == null
        ? null
        : gameServerSays(
            context,
            widget.session.gameServers,
            widget.serverId,
            now,
          );
    final count = says?.canJoin ?? false ? now?.players : null;
    final (title, text) = switch (count) {
      null => (
        "Null9 can't see whether anyone is playing.",
        'Better ask first.',
      ),
      0 => ('Nobody is playing now', null),
      _ => (
        count == 1
            ? '1 person is playing now'
            : '$count people are playing now',
        'They lose the connection and can come back once it runs again.',
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        if (count != 0)
          Icon(
            Icons.warning_amber_rounded,
            size: 26,
            color: context.palette.danger,
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (text != null) Muted(text, size: 15),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session.gameServers,
    builder: (context, _) {
      final palette = context.palette;
      final now = widget.session.gameServers.find(
        widget.serverId,
        widget.one.id,
      );
      return CallWindow(
        title: 'Restart ${widget.one.name}?',
        actions: [
          OutlinedButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: palette.leave,
              foregroundColor: palette.onLeave,
            ),
            onPressed: _isBusy || now == null ? null : _restart,
            child: const Text('Restart'),
          ),
        ],
        children: [
          _playing(context, now),
          if (now != null) ?_names(now),
          const Muted(
            'The game gets time to save, up to two minutes or more. What it '
            'does not save is lost. Everyone here sees that you restarted it, '
            'and it is in the log.',
            size: 15,
          ),
          if (_problem case final problem?) Problem(problem),
        ],
      );
    },
  );
}
