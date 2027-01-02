import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../files/file_saver.dart';
import '../permissions/parts.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import '../ui/in_reach.dart';
import 'board.dart';
import 'board_picture.dart';

/// The whiteboards that were kept in a voice channel. Everyone who can see the channel sees
/// them, in the call or not.
class KeptBoards extends StatelessWidget {
  const KeptBoards({
    super.key,
    required this.session,
    required this.channel,
    required this.boards,
    required this.onDeleted,
    required this.onOpened,
    this.saver = const SystemFileSaver(),
  });

  final Session session;
  final Channel channel;
  final List<BoardDetails> boards;
  final AsyncCallback onDeleted;

  /// One of them is open again.
  final ValueChanged<BoardDetails> onOpened;
  final FileSaver saver;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final board in boards)
          Padding(
            key: ValueKey(board.id),
            padding: const EdgeInsets.only(bottom: 16),
            child: _Kept(
              session: session,
              channel: channel,
              board: board,
              saver: saver,
              onOpened: onOpened,
              onDeleted: onDeleted,
            ),
          ),
      ],
    ),
  );
}

class _Kept extends StatefulWidget {
  const _Kept({
    required this.session,
    required this.channel,
    required this.board,
    required this.saver,
    required this.onOpened,
    required this.onDeleted,
  });

  final Session session;
  final Channel channel;
  final BoardDetails board;
  final FileSaver saver;
  final ValueChanged<BoardDetails> onOpened;
  final AsyncCallback onDeleted;

  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> {
  String? _problem;

  Session get _session => widget.session;
  BoardDetails get _board => widget.board;

  /// What may be on screen now.
  String get _name => StreamerScope.safeText(context, _board.name);

  Future<void> _save() async {
    setState(() => _problem = null);
    try {
      final board = await ClosedBoard.load(
        _session.api,
        _board.id,
        maxSide: 1920,
      );
      try {
        final picture = await pictureOfBoard(
          board.shapes,
          background: board.background,
          hasGrid: board.hasGrid,
        );
        await widget.saver.save(
          'whiteboard.png',
          (file) => file.writeAsBytes(picture, flush: true),
        );
      } finally {
        board.dispose();
      }
    } on FileSystemException {
      _fail('The picture could not be saved there. Try another folder.');
    } on Exception catch (error) {
      _fail('$error');
    }
  }

  void _fail(String problem) {
    if (mounted) setState(() => _problem = problem);
  }

  Future<void> _delete() async {
    final isDone = await showBesideCall<bool>(
      context,
      ActionDialog(
        session: _session,
        title: 'Delete this whiteboard?',
        action: 'Delete it',
        onAction: () => _session.api.deleteBoard(_board.id),
        isHarmful: true,
        children: [
          Builder(
            builder: (context) => Text(
              '"${StreamerScope.safeText(context, _board.name)}" and the picture behind '
              "it are deleted for everyone. This can't be undone.",
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ],
      ),
    );
    if (isDone ?? false) await widget.onDeleted();
  }

  Future<void> _open() => attempt(context, _session, () async {
    final board = await _session.api.openBoard(_board.id);
    if (mounted) widget.onOpened(board);
  });

  void _showLarge() => unawaited(
    showBesideCall<void>(
      context,
      Builder(
        builder: (context) => AlertDialog(
          title: Text(StreamerScope.safeText(context, _board.name)),
          content: SizedBox(
            width: 1200,
            child: BoardPreview(
              api: _session.api,
              board: _board,
              maxSide: 1920,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final mayDraw = channel.may('send_messages') && channel.may('connect');
    final mayDelete =
        (mayDraw && _board.openedBy == _session.account.id) ||
        channel.may('manage_messages');
    final isHere = _session.callChannel?.id == channel.id;
    final day = MaterialLocalizations.of(context)
        .formatMediumDate(_board.createdAt);
    final by = switch (_board.openedBy) {
      final id? => 'Opened by ${_session.nameIn(channel.id, id)}, $day',
      null => 'Opened on $day',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        ClipRRect(
          borderRadius: context.palette.corners,
          child: InkWell(
            onTap: _showLarge,
            child: BoardPreview(api: _session.api, board: _board),
          ),
        ),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Muted(by),
                ],
              ),
            ),
            if (isHere && mayDraw)
              OutlinedButton(
                // The server takes one at a time.
                onPressed: _session.boardOf(channel.id) == null
                    ? () => unawaited(_open())
                    : null,
                child: const Text('Open'),
              ),
            MenuAnchor(
              menuChildren: [
                MenuItemButton(
                  leadingIcon: const Icon(Icons.save_alt),
                  onPressed: () => unawaited(_save()),
                  child: const Text('Save as a picture…'),
                ),
                if (mayDelete)
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.delete_outline),
                    onPressed: () => unawaited(_delete()),
                    child: const Text('Delete…'),
                  ),
              ],
              builder: (context, menu, _) => IconButton(
                tooltip: 'More about $_name',
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                icon: const Icon(Icons.more_horiz),
              ),
            ),
          ],
        ),
        if (_problem case final problem?) Note(text: problem, isError: true),
      ],
    );
  }
}
