import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/call_service.dart';
import '../screens/call_places.dart';
import '../screens/watch_parts.dart' show viewersInWords;
import '../state/session.dart';
import '../stream_windows/stream_windows.dart';
import '../theme/palette.dart';
import 'own_terminal.dart';
import 'own_terminal_page.dart';
import 'terminals.dart';

/// Opens a terminal that nobody else sees yet, or null where that can't be now.
Future<void> Function()? terminalOf(BuildContext context, Session session) {
  final terminals = session.calls.watching.terminals;
  // Not [StreamWindows.maybeOf], because this also runs outside of a build.
  final windows = StreamWindows.findIn(context);
  return session.triesLater &&
          terminals.canOpen &&
          terminals.own == null &&
          (windows?.isSupported ?? false) &&
          session.calls.state.value.phase == CallPhase.inCall &&
          (session.callChannel?.may('share_screen') ?? false)
      ? () => _open(context, session, windows!)
      : null;
}

Future<void> _open(
  BuildContext context,
  Session session,
  StreamWindows windows,
) async {
  final terminals = session.calls.watching.terminals;
  final places = CallPlaces.of(context);
  final messenger = ScaffoldMessenger.of(context);
  if (terminals.open() == null) return;
  try {
    await windows.open(OwnTerminalWindow(session, places.around));
  } on PlatformException {
    terminals.closeOwn();
    messenger.showSnackBar(
      const SnackBar(content: Text("The window couldn't be opened")),
    );
  }
}

/// Stands in the call panel while this person shows a terminal, which may be behind other
/// windows.
class OwnTerminalPanel extends StatelessWidget {
  const OwnTerminalPanel({super.key, required this.terminals});

  final Terminals terminals;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: terminals,
    builder: (context, _) {
      final own = terminals.own;
      if (own == null || !own.isShared) return const SizedBox.shrink();
      final palette = context.palette;
      final isLive = own.phase == OwnTerminalPhase.live;
      final colour = isLive ? palette.listAccent : palette.listText;
      final style = OutlinedButton.styleFrom(
        foregroundColor: palette.listText,
        side: BorderSide(color: palette.listMuted),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(48, 44),
      );
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: isLive ? colour : palette.listMuted),
          borderRadius: palette.corners,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(Icons.terminal, size: 18, color: colour),
                Expanded(
                  child: Text(
                    isLive ? 'You show a terminal' : 'Your terminal is paused',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: colour,
                    ),
                  ),
                ),
                Text(
                  viewersInWords(terminals.ownViewers.length),
                  style: TextStyle(fontSize: 14, color: palette.listMuted),
                ),
              ],
            ),
            Row(
              spacing: 8,
              children: [
                if (isLive)
                  Expanded(
                    child: OutlinedButton.icon(
                      style: style,
                      onPressed: own.pause,
                      icon: const Icon(Icons.pause, size: 18),
                      label: const Text(
                        'Pause',
                        semanticsLabel: 'Pause your terminal',
                      ),
                    ),
                  ),
                Expanded(
                  child: OutlinedButton.icon(
                    style: style,
                    onPressed: own.stopSharing,
                    icon: const Icon(Icons.stop_outlined, size: 18),
                    label: const Text(
                      'Stop',
                      semanticsLabel: 'Stop showing your terminal',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
