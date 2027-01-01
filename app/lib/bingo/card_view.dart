import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../permissions/parts.dart';
import '../theme/palette.dart';
import 'bingo.dart';
import 'bingo_play.dart';
import 'bingo_words.dart';

/// A person's own card, as fields or as a list. A press marks a thing or takes it back.
class CardView extends StatelessWidget {
  const CardView({
    super.key,
    required this.play,
    required this.card,
    required this.isList,
    required this.mayMark,
    required this.height,
  });

  static const _gap = 6.0;
  static const _lowest = 70.0, _highest = 130.0;

  final BingoPlay play;
  final BingoCard card;
  final bool isList;
  final bool mayMark;

  /// What the fields may take without scrolling. Infinite where there is no limit.
  final double height;

  @override
  Widget build(BuildContext context) {
    final marked = play.marked;
    final full = play.full;
    _Thing at(int row, int column) {
      final thing = card.fields[row * card.size + column];
      return _Thing(
        text: play.game.things[thing].text,
        marks: play.marksOf(thing),
        isMarked: marked.contains(thing),
        isInFullLine: full.contains(thing),
        onPressed: mayMark ? () => play.toggle(thing) : null,
      );
    }

    final places = [for (var place = 0; place < card.size; place++) place];
    if (isList) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final row in places) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: Semantics(header: true, child: Muted('Row ${row + 1}')),
            ),
            for (final column in places) _Line(at(row, column)),
          ],
        ],
      );
    }
    final fieldHeight = ((height - _gap * (card.size - 1)) / card.size).clamp(
      _lowest,
      _highest,
    );
    return Column(
      spacing: _gap,
      children: [
        for (final row in places)
          SizedBox(
            height: fieldHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: _gap,
              children: [
                for (final column in places)
                  Expanded(child: _Field(at(row, column))),
              ],
            ),
          ),
      ],
    );
  }
}

/// What a field shows.
class _Thing {
  const _Thing({
    required this.text,
    required this.marks,
    required this.isMarked,
    required this.isInFullLine,
    required this.onPressed,
  });

  final String text;
  final int marks;
  final bool isMarked;
  final bool isInFullLine;
  final VoidCallback? onPressed;

  /// The same to a screen reader, whatever it looks like.
  Widget spoken(Widget child) => Semantics(
    container: true,
    label: text,
    value: markedIt(marks),
    checked: isMarked,
    onTap: onPressed,
    child: ExcludeSemantics(child: child),
  );
}

class _Field extends StatelessWidget {
  const _Field(this.thing);

  final _Thing thing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final _Thing(:text, :marks, :isMarked, :isInFullLine, :onPressed) = thing;
    final ink = isMarked ? palette.onAccent : palette.text;
    return thing.spoken(
      // For a text that is cut off.
      Tooltip(
        message: text,
        child: Material(
          color: isMarked ? palette.accent : palette.panel,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners,
            side: isInFullLine
                ? BorderSide(color: palette.text, width: 3)
                : BorderSide(color: isMarked ? palette.accent : palette.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: LayoutBuilder(
              builder: (context, room) {
                final isSmall = room.maxWidth < 130;
                final side = isSmall ? 6.0 : 9.0;
                final size = isSmall ? 12.5 : 15.0;
                const foot = 16.0;
                final line = MediaQuery.textScalerOf(context).scale(size) * 1.2;
                return Padding(
                  padding: EdgeInsets.all(side),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          text,
                          maxLines: max(
                            1,
                            (room.maxHeight - 2 * side - foot) ~/ line,
                          ),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: size,
                            height: 1.2,
                            color: ink,
                            fontWeight: isMarked ? FontWeight.bold : null,
                          ),
                        ),
                      ),
                      SizedBox(
                        height: foot,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: SizedBox(
                            width: room.maxWidth - 2 * side,
                            child: Row(
                              children: [
                                if (marks > 0) ...[
                                  Icon(
                                    Icons.people_outline,
                                    size: 14,
                                    color: ink,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    '$marks',
                                    style: TextStyle(fontSize: 12, color: ink),
                                  ),
                                ],
                                const Spacer(),
                                if (isMarked)
                                  Icon(Icons.check, size: 15, color: ink),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// A field as a row, with its whole text.
class _Line extends StatelessWidget {
  const _Line(this.thing);

  final _Thing thing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return thing.spoken(
      Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: palette.corners,
          onTap: thing.onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                spacing: 12,
                children: [
                  Icon(
                    thing.isMarked
                        ? Icons.check_box_outlined
                        : Icons.check_box_outline_blank,
                    size: 20,
                    color: thing.isMarked ? palette.warning : palette.muted,
                  ),
                  Expanded(
                    child: Text(
                      thing.text,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: thing.isInFullLine ? FontWeight.bold : null,
                      ),
                    ),
                  ),
                  if (thing.marks > 0) Muted('${thing.marks}'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
