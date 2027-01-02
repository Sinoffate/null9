import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/call_places.dart';
import '../state/session.dart';
import '../stream_windows/stream_windows.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'board_page.dart';
import 'board_room.dart';
import 'board_surface.dart';
import 'call_board.dart';
import 'open_board.dart';
import 'turned_board.dart';

const boardIcon = Icons.draw_outlined;

/// Leads to the open whiteboard of the call, or asks how a new one starts.
void openWhiteboard(BuildContext context, Session session) {
  final places = CallPlaces.of(context);
  final channel = session.callChannel;
  if (channel == null) return;
  if (session.boardOf(channel.id) != null) return places.openBoard();
  unawaited(
    showCallWindow<void>(
      context,
      OpenBoardWindow(
        session: session,
        channel: channel,
        onOpened: (_) => places.openBoard(),
      ),
      keepsCall: true,
    ),
  );
}

/// The whiteboard as the large thing on the page of a call.
class LargeBoard extends StatelessWidget {
  const LargeBoard({super.key, required this.board});

  final CallBoard board;

  Future<void> _open(BuildContext context, {bool isFullScreen = false}) async {
    final name = board.room!.name;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await board.openWindow(
        StreamWindows.maybeOf(context)!,
        isFullScreen: isFullScreen,
        // It stays when streamer mode turns on later, so it never holds an invite.
        title: StreamerScope.maybeOf(context)?.withoutInvites(name) ?? name,
      );
    } on PlatformException {
      messenger.showSnackBar(
        const SnackBar(content: Text("The window couldn't be opened")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = board.room!;
    if (board.hasWindow) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Text(
              '${StreamerScope.safeText(context, room.name)} is open in its own '
              'window',
            ),
            OutlinedButton(
              onPressed: board.closeWindow,
              child: const Text('Show it here'),
            ),
          ],
        ),
      );
    }
    final hasWindows = StreamWindows.maybeOf(context)?.isSupported ?? false;
    return BoardPage(
      room: room,
      buttons: [
        if (hasWindows) ...[
          IconButton(
            tooltip: 'Open in its own window',
            icon: const Icon(Icons.open_in_new),
            onPressed: () => unawaited(_open(context)),
          ),
          IconButton(
            tooltip: 'Full screen',
            icon: const Icon(Icons.fullscreen),
            onPressed: () => unawaited(_open(context, isFullScreen: true)),
          ),
        ] else
          // A tablet, or a phone that is held sideways.
          IconButton(
            tooltip: 'Full screen',
            icon: const Icon(Icons.fullscreen),
            onPressed: () => unawaited(turnBoard(context, board)),
          ),
      ],
    );
  }
}

/// The whiteboard, small, beside something else. A press leads to it.
class BoardTile extends StatelessWidget {
  const BoardTile({super.key, required this.room, required this.onPressed});

  final BoardRoom room;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) {
      final name = StreamerScope.safeText(context, room.name);
      return SmallTile(
        icon: boardIcon,
        title: name,
        // It must not look as private as the call around it.
        note: 'The server can read it',
        label: 'Whiteboard $name. Whoever runs this server can read it',
        onPressed: onPressed,
        child: BoardSurface(
          controller: room.board,
          nameOf: room.nameOf,
          background: room.background,
          hasGrid: room.details?.hasGrid ?? false,
        ),
      );
    },
  );
}

/// Something that could be large, in the shape of a screen. A press makes it large.
class SmallTile extends StatelessWidget {
  const SmallTile({
    super.key,
    required this.icon,
    required this.title,
    this.note,
    required this.label,
    required this.onPressed,
    required this.child,
  });

  final IconData icon;
  final String title;

  /// Stands below [title].
  final String? note;

  /// For a screen reader.
  final String label;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Semantics(
        button: true,
        label: label,
        onTap: onPressed,
        excludeSemantics: true,
        child: ClipRRect(
          borderRadius: palette.corners,
          child: Material(
            color: palette.bar,
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(child: ExcludeFocus(child: child)),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    margin: const EdgeInsets.all(6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: palette.panel,
                      borderRadius: palette.corners,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        Icon(icon, size: 16, color: palette.text),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: palette.text,
                                ),
                              ),
                              if (note case final note?)
                                Text(
                                  note,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.text,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: onPressed),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
