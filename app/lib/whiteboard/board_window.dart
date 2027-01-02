import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'board_page.dart';
import 'board_room.dart';

/// A whiteboard in a window of its own, or across a whole screen.
class BoardWindow extends StatelessWidget {
  const BoardWindow({super.key, required this.room, this.onLeave});

  final BoardRoom room;

  /// Leaves full screen. Null in a window.
  final VoidCallback? onLeave;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): ?onLeave},
    child: FocusScope(
      autofocus: true,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: BoardPage(
          room: room,
          buttons: [
            if (onLeave case final onLeave?)
              IconButton(
                tooltip: 'Leave full screen (Esc)',
                icon: const Icon(Icons.fullscreen_exit),
                onPressed: onLeave,
              ),
          ],
        ),
      ),
    ),
  );
}
