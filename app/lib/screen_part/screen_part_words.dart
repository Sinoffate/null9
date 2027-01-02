import '../call/screen_part.dart';

/// The size of [part], as the screen shows it.
String sizeInDots(ScreenPart part) => '${part.width} × ${part.height}';

String _size(ScreenPart part) => '${part.width} by ${part.height}';
String _left(ScreenPart part) => '${part.left} from the left';
String _top(ScreenPart part) => '${part.top} from the top';

/// The size and the place of [part], for a screen reader.
String partInWords(ScreenPart part) =>
    [_size(part), _left(part), _top(part)].join(', ');

/// Only what is different in [after]. At the edge of the screen, nothing is.
String changeInWords(ScreenPart before, ScreenPart after) {
  final changed = [
    if (after.size != before.size) _size(after),
    if (after.left != before.left) _left(after),
    if (after.top != before.top) _top(after),
  ];
  return changed.isEmpty ? 'It goes no further' : changed.join(', ');
}
