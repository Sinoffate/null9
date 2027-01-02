import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../files/image_check.dart';
import '../files/outgoing_file.dart';
import '../files/photo_details.dart';
import '../files/shared_picture.dart';
import '../streamer_mode/streamer_mode.dart';
import 'board.dart';
import 'board_connection.dart';
import 'safe_words.dart';

/// The server takes no larger picture under a board.
const _mostBytes = 10 * 1024 * 1024;

const wrongBoardPicture =
    'That is not a PNG, JPEG or WebP picture of up to 10 MB.';

/// Gets a picked picture ready to lie under a board, without place, time and camera. Null for
/// one that can't.
Future<Uint8List?> boardPictureOf(PickedFile picked) async {
  if (picked.size > _mostBytes) return null;
  final all = BytesBuilder(copy: false);
  await picked.read(_mostBytes).forEach(all.add);
  final bytes = all.takeBytes();
  final facts = readImageFacts(bytes);
  return facts == null ||
          facts.format == ImageFormat.gif ||
          !isSafeToDecode(facts)
      ? null
      : removePhotoDetails(bytes);
}

/// Puts a [picture] from [boardPictureOf] under an open board.
Future<void> uploadBoardPicture(
  Null9Api api,
  BoardDetails board,
  Uint8List picture,
) async {
  final id = await api.announceFile(
    board.channelId,
    // Its real name may say when or where it was taken.
    name: 'picture.${readImageFacts(picture)!.format.name}',
    size: picture.length,
  );
  await api.uploadFile(id, picture.length, Stream.value(picture));
  await api.setBoardBackground(board.id, id);
}

/// The picture under a board. It is untrusted, like every shared file.
Future<ui.Image> loadBoardPicture(
  Null9Api api,
  String fileId, {
  required int maxSide,
}) async {
  final bytes = await api.readFile(fileId, limit: _mostBytes);
  final codec = await openPicture(bytes, maxSide: maxSide);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// All of a board that is not open, as the app draws it.
class ClosedBoard {
  ClosedBoard(this.shapes, this.background, {required this.hasGrid});

  static Future<ClosedBoard> load(
    Null9Api api,
    String boardId, {
    required int maxSide,
  }) async {
    final (details, sent) = await api.board(boardId);
    final List<BoardShape> shapes;
    try {
      shapes = [for (final shape in sent) ?shapeFromJson(shape)];
    } on Object {
      throw ApiException.notNull9;
    }
    if (Board(shapes).isTooLarge) throw ApiException.notNull9;
    ui.Image? background;
    if (details.background case final file?) {
      try {
        background = await loadBoardPicture(api, file, maxSide: maxSide);
      } on Exception {
        // What was drawn is still worth seeing.
      }
    }
    return ClosedBoard(shapes, background, hasGrid: details.hasGrid);
  }

  final List<BoardShape> shapes;
  final ui.Image? background;
  final bool hasGrid;

  void dispose() => background?.dispose();
}

/// A board that is not open, small or large, without tools.
class BoardPreview extends StatefulWidget {
  const BoardPreview({
    super.key,
    required this.api,
    required this.board,
    this.maxSide = 640,
  });

  final Null9Api api;
  final BoardDetails board;

  /// The longest side of the picture under it.
  final int maxSide;

  @override
  State<BoardPreview> createState() => _BoardPreviewState();
}

class _BoardPreviewState extends State<BoardPreview> {
  ClosedBoard? _board;
  bool _hasFailed = false;
  final _safe = SafeWords();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final board = await ClosedBoard.load(
        widget.api,
        widget.board.id,
        maxSide: widget.maxSide,
      );
      if (!mounted) return board.dispose();
      setState(() => _board = board);
    } on ApiException {
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  @override
  void dispose() {
    _board?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final streamer = StreamerScope.maybeOf(context);
    final shapes = [
      for (final shape in _board?.shapes ?? const <BoardShape>[])
        _safe.of(shape, streamer),
    ];
    return AspectRatio(
      aspectRatio: boardSize.aspectRatio,
      child: Semantics(
        container: true,
        image: true,
        label: [
          'Whiteboard ${StreamerScope.safeText(context, widget.board.name)}',
          for (final shape in shapes)
            if (shape is BoardText) shape.words,
        ].join(', '),
        child: _hasFailed
            ? const ColoredBox(
                color: boardColour,
                child: Icon(Icons.broken_image_outlined),
              )
            : CustomPaint(
                painter: _PreviewPainter(
                  _board,
                  shapes,
                  isSafe: streamer?.hidesDetails ?? false,
                ),
              ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  const _PreviewPainter(this.board, this.shapes, {required this.isSafe});

  final ClosedBoard? board;

  /// Those of [board], as they may be on screen.
  final List<BoardShape> shapes;
  final bool isSafe;

  @override
  void paint(Canvas canvas, Size size) => paintBoard(
    canvas..scale(size.width / boardSize.width),
    shapes,
    background: board?.background,
    hasGrid: board?.hasGrid ?? false,
  );

  @override
  bool shouldRepaint(_PreviewPainter old) =>
      old.board != board || old.isSafe != isSafe;
}
