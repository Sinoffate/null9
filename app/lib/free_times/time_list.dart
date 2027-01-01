import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'free_look.dart';
import 'free_times.dart';
import 'free_words.dart';

/// All half hours below each other, with three choices each. For a screen reader, and for
/// whoever likes it better.
class MarkList extends StatelessWidget {
  const MarkList({
    super.key,
    required this.table,
    required this.marks,
    required this.onMark,
  });

  final DayTable table;
  final Marks marks;
  final void Function(Slot slot, FreeMark mark) onMark;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (place, day) in table.days.indexed) ...[
        Padding(
          padding: EdgeInsets.only(top: place == 0 ? 0 : 16, bottom: 4),
          child: Semantics(
            header: true,
            child: Text(
              dayText(day.startsAt),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ),
        for (final row in table.rows)
          if (row.places[place] case final at?)
            _Row(
              time:
                  '${row.daysLater > 0 ? '${dayText(day.at(at))}, ' : ''}'
                  '${clockText(context, day.at(at))}'
                  '${row.isSecond ? ' again' : ''}',
              mark: marks[place][at],
              onMark: (mark) => onMark((day: place, at: at), mark),
            ),
      ],
    ],
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.time, required this.mark, required this.onMark});

  static const _order = [FreeMark.free, FreeMark.ifNeedBe, FreeMark.not];

  final String time;
  final FreeMark mark;
  final ValueChanged<FreeMark> onMark;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (by == 0) return KeyEventResult.ignored;
    final next = _order.indexOf(mark) + by;
    if (next >= 0 && next < _order.length) onMark(_order[next]);
    return KeyEventResult.handled;
  }

  Widget _choice(BuildContext context, FreeMark one) {
    final palette = context.palette;
    final isChosen = one == mark;
    void choose() => onMark(one);
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: true,
      checked: isChosen,
      label: '$time, ${markText(one).toLowerCase()}',
      excludeSemantics: true,
      onTap: choose,
      child: Material(
        type: MaterialType.transparency,
        shape: RoundedRectangleBorder(
          borderRadius: palette.corners * 0.6,
          side: isChosen
              ? BorderSide(color: palette.warning, width: 2)
              : BorderSide(color: palette.line),
        ),
        child: InkWell(
          canRequestFocus: false,
          onTap: choose,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Text(
              markText(one),
              style: TextStyle(
                fontSize: 14,
                fontWeight: isChosen ? FontWeight.bold : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    onKeyEvent: _onKey,
    child: Builder(
      builder: (context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(
            width: 2,
            color: Focus.of(context).hasFocus
                ? context.palette.warning
                : Colors.transparent,
          ),
          borderRadius: context.palette.corners,
        ),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            // Each choice says it to a screen reader.
            ExcludeSemantics(
              child: Text(time, style: const TextStyle(fontSize: 16)),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [for (final one in _order) _choice(context, one)],
            ),
          ],
        ),
      ),
    ),
  );
}
