import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../files/file_picker.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import 'board_connection.dart';
import 'board_room.dart';
import 'board_view.dart';

/// The open whiteboard of a voice channel, with its tools.
class BoardPage extends StatelessWidget {
  const BoardPage({
    super.key,
    required this.room,
    this.buttons = const [],
    this.hasTools = true,
    this.picker = const SystemFilePicker(),
  });

  final BoardRoom room;

  /// The ways to see it larger.
  final List<Widget> buttons;
  final bool hasTools;
  final FilePicker picker;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) {
      final details = room.details;
      return BoardView(
        controller: room.board,
        name: room.name,
        channel: room.channel?.name ?? '',
        nameOf: room.nameOf,
        background: room.background,
        hasGrid: details?.hasGrid ?? false,
        isKept: details?.isKept ?? false,
        onKeep: () => unawaited(room.keep()),
        onRename: (name) => unawaited(room.rename(name)),
        onShowGrid: (shows) => unawaited(room.showGrid(shows: shows)),
        onPickBackground: room.isUploading
            ? null
            : () => unawaited(room.pickBackground(picker)),
        onRemoveBackground: details?.background == null
            ? null
            : () => unawaited(room.removeBackground()),
        onClose: () => unawaited(room.close()),
        buttons: buttons,
        hasTools: hasTools,
        notes: [
          if (room.isUploading) const Muted('The picture is on its way…'),
          if (room.refusal case final refusal?) Note(text: _wordsOf(refusal)),
          if (room.problem case final problem?)
            Note(text: problem, isError: true),
          if (room.isBackgroundMissing)
            Note(
              text: 'The picture could not be loaded',
              action: TextButton(
                onPressed: room.loadBackgroundAgain,
                child: const Text('Try again'),
              ),
            ),
        ],
      );
    },
  );

  static String _wordsOf(BoardRefusal refusal) => switch (refusal) {
    BoardRefusal.tooMuch => 'Slow down for a moment',
    BoardRefusal.full => 'This board is full. Erase something to draw more.',
    BoardRefusal.notAllowed => 'You may not do that on this board.',
    BoardRefusal.gone => 'That is not on the board any more.',
    BoardRefusal.invalid =>
      'The server did not take that. It may need a newer version of Null9.',
  };
}
