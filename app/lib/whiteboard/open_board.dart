import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/file_picker.dart';
import '../permissions/parts.dart';
import '../screens/call_places.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import 'board.dart';
import 'board_picture.dart';

/// Asks how a new whiteboard starts, and opens it.
class OpenBoardWindow extends StatefulWidget {
  const OpenBoardWindow({
    super.key,
    required this.session,
    required this.channel,
    required this.onOpened,
    this.picker = const SystemFilePicker(),
  });

  final Session session;
  final Channel channel;

  /// Called once the window is closed.
  final ValueChanged<BoardDetails> onOpened;
  final FilePicker picker;

  @override
  State<OpenBoardWindow> createState() => _OpenBoardWindowState();
}

class _OpenBoardWindowState extends State<OpenBoardWindow> {
  static const _plainName = 'Board';

  final _name = TextEditingController(text: _plainName);

  /// What the name was filled in with. Something that the person typed stays.
  String _filledIn = _plainName;
  Uint8List? _picture;
  String? _pictureName;
  bool _hasGrid = false;
  bool _isBusy = false;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _use(Uint8List? picture, String? name) => setState(() {
    _picture = picture;
    _pictureName = name;
    final plain = name?.replaceFirst(RegExp(r'\.[^.]*$'), '').trim() ?? '';
    // Cameras and screenshots name a picture after its time, which is nobody's business.
    final isNumbered = RegExp(r'\d').allMatches(plain).length >= 4;
    final next = plain.isEmpty || isNumbered
        ? _plainName
        : plain.characters.take(maxBoardName).string;
    if (_name.text == _filledIn) _name.text = next;
    _filledIn = next;
  });

  Future<void> _pick() async {
    setState(() => _problem = null);
    try {
      final picked = (await widget.picker.pick()).firstOrNull;
      if (picked == null) return;
      final picture = await boardPictureOf(picked);
      if (!mounted) return;
      if (picture == null) return setState(() => _problem = wrongBoardPicture);
      _use(picture, picked.name);
    } on IOException {
      if (mounted) setState(() => _problem = 'That file could not be read.');
    }
  }

  Future<void> _open() async {
    final name = _name.text.trim();
    if (name.isEmpty) return setState(() => _problem = 'Give it a name.');
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final Session(:api) = widget.session;
    final messenger = ScaffoldMessenger.maybeOf(context);
    // Not active any more once the person presses "Cancel".
    final window = ModalRoute.of(context)!;
    var isDone = false;
    BoardDetails? board;
    try {
      final made = board = await api.makeBoard(widget.channel.id, name);
      unawaited(
        window.popped.then((_) async {
          if (!isDone) await _takeBack(made, messenger);
        }),
      );
      if (_hasGrid && window.isActive) {
        await api.changeBoard(made.id, hasGrid: true);
      }
      if (_picture case final picture? when window.isActive) {
        await uploadBoardPicture(api, made, picture);
      }
    } on ApiException catch (error) {
      if (!mounted || !window.isActive) return;
      if (board == null) {
        return setState(() {
          _isBusy = false;
          _problem = problemText(widget.session, error);
        });
      }
      // It is open for everyone already. Its menu can add the rest.
      messenger?.showSnackBar(
        SnackBar(content: Text(problemText(widget.session, error))),
      );
    }
    if (!mounted || !window.isActive) return;
    isDone = true;
    Navigator.pop(context);
    widget.onOpened(board);
  }

  /// Others see the board since it was made, so it has to go again.
  Future<void> _takeBack(
    BoardDetails board,
    ScaffoldMessengerState? messenger,
  ) async {
    try {
      await widget.session.api.closeBoard(board.id);
    } on ApiException catch (error) {
      if (messenger == null || !messenger.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            "The whiteboard couldn't be closed again. "
            '${problemText(widget.session, error)}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => CallWindow(
    title: 'Open a whiteboard',
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _isBusy ? null : _open,
        child: const Text('Open'),
      ),
    ],
    children: [
      LabelledField(label: 'Name', controller: _name),
      const Text('Start with', style: TextStyle(fontSize: 15)),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          _Start(
            text: 'Empty',
            isChosen: _picture == null,
            onPressed: () => _use(null, null),
          ),
          if (_picture case final picture?)
            _Start(
              text: _pictureName!,
              isChosen: true,
              onPressed: () {},
              child: Image.memory(
                picture,
                fit: BoxFit.contain,
                cacheWidth: 480,
              ),
            ),
          _Start(
            text: _picture == null ? 'A picture…' : 'Another picture…',
            isChosen: false,
            onPressed: _pick,
            child: const Icon(Icons.image_outlined),
          ),
        ],
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Show a grid'),
        value: _hasGrid,
        onChanged: (shows) => setState(() => _hasGrid = shows),
      ),
      Muted(
        'Everyone in ${widget.channel.name} sees it, and those who may write here can '
        'draw. Whoever runs this server can read this board, unlike your voices.',
      ),
      if (_problem case final problem?) Problem(problem),
    ],
  );
}

class _Start extends StatelessWidget {
  const _Start({
    required this.text,
    required this.isChosen,
    required this.onPressed,
    this.child,
  });

  final String text;
  final bool isChosen;
  final VoidCallback onPressed;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: isChosen,
      child: SizedBox(
        width: 140,
        child: InkWell(
          onTap: onPressed,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              AspectRatio(
                aspectRatio: boardSize.aspectRatio,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: isChosen ? palette.accent : palette.line,
                      width: isChosen ? 3 : 1,
                    ),
                    borderRadius: palette.corners,
                  ),
                  child: ClipRRect(
                    borderRadius: palette.corners,
                    child: ColoredBox(color: boardColour, child: child),
                  ),
                ),
              ),
              Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: isChosen
                    ? const TextStyle(fontWeight: FontWeight.bold)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
