import '../streamer_mode/streamer_mode.dart';
import 'board.dart';

/// What is on a board, as it may be on screen now: in streamer mode, words show no invite and
/// no address of the server.
class SafeWords {
  /// The same words always give the same object, so that a board draws them only once.
  final _safe = Expando<BoardShape>();

  /// [mode] is null where nothing has to be hidden.
  BoardShape of(BoardShape shape, StreamerMode? mode) {
    if (shape is! BoardText || mode == null || !mode.hidesDetails) return shape;
    return _safe[shape] ??= switch (mode.withoutInvites(shape.words)) {
      final words when words == shape.words => shape,
      final words => BoardText(
        id: shape.id,
        author: shape.author,
        colour: shape.colour,
        width: shape.width,
        start: shape.start,
        words: words,
      ),
    };
  }
}
