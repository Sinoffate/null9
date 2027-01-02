import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../times/moment.dart' show weekdayName;
import 'free_times.dart';
import 'free_words.dart';

/// All days beside each other, with a row for each half hour. For a mouse and a keyboard.
class TimeGrid extends StatefulWidget {
  const TimeGrid({
    super.key,
    required this.table,
    required this.cell,
    required this.labelOf,
    required this.onStroke,
    this.onMany,
  });

  final DayTable table;

  /// How a half hour looks.
  final Widget Function(BuildContext context, Slot slot) cell;

  /// What a screen reader says about it, after its day and time.
  final String Function(Slot slot) labelOf;

  /// Someone went from one half hour to another. [isNew] is false while they go on.
  final void Function(Slot from, Slot to, {required bool isNew}) onStroke;

  /// Someone pressed the name of a day or an hour. Null if that does nothing.
  final void Function(List<Slot> slots)? onMany;

  /// All that lies between two half hours.
  static List<Slot> between(DayTable table, Slot from, Slot to) {
    final rows = [table.rowOf(from), table.rowOf(to)]..sort();
    final days = [from.day, to.day]..sort();
    return [
      for (var day = days.first; day <= days.last; day++)
        for (var row = rows.first; row <= rows.last; row++)
          if (table.rows[row].places[day] case final at?) (day: day, at: at),
    ];
  }

  @override
  State<TimeGrid> createState() => _TimeGridState();
}

class _TimeGridState extends State<TimeGrid> {
  final _focus = FocusNode();
  final _cursorKey = GlobalKey();
  final _area = GlobalKey();

  /// Where the keyboard is.
  late Slot _cursor = (day: 0, at: 0);

  /// Where the stroke began that goes on now.
  Slot? _start;
  Slot? _last;
  double _dayWidth = 0;

  static const _least = 46.0, _gap = 3.0;

  DayTable get _table => widget.table;
  double get _scale => MediaQuery.textScalerOf(context).scale(16) / 16;
  double get _hours => 62 * _scale;
  double get _rowHeight => 30 * _scale;
  double get _breakHeight => 26 * _scale;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Whether the date changes above this row.
  bool _isBreak(int row) =>
      row > 0 && _table.rows[row].daysLater > _table.rows[row - 1].daysLater;

  Slot? _slotAt(Offset global) {
    final box = _area.currentContext!.findRenderObject()! as RenderBox;
    final at = box.globalToLocal(global);
    final day = ((at.dx - _hours) / _dayWidth).floor();
    if (day < 0 || day >= _table.days.length) return null;
    var bottom = 0.0;
    for (final (number, row) in _table.rows.indexed) {
      if (_isBreak(number)) bottom += _breakHeight;
      if (at.dy < bottom) return null;
      bottom += _rowHeight;
      if (at.dy >= bottom) continue;
      final place = row.places[day];
      return place == null ? null : (day: day, at: place);
    }
    return null;
  }

  void _stroke(Slot to, {required bool isNew}) {
    if (isNew) _start = to;
    if (!isNew && to == _last) return;
    _last = to;
    setState(() => _cursor = to);
    widget.onStroke(_start!, to, isNew: isNew);
  }

  void _press(Slot slot) {
    _focus.requestFocus();
    _stroke(slot, isNew: true);
    _start = null;
  }

  void _onDown(PointerDownEvent event) {
    // A finger scrolls, and only presses.
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton) {
      return;
    }
    final slot = _slotAt(event.position);
    if (slot == null) return;
    _focus.requestFocus();
    _stroke(slot, isNew: true);
  }

  void _onMove(PointerMoveEvent event) {
    if (_start == null || event.kind != PointerDeviceKind.mouse) return;
    if (_slotAt(event.position) case final slot?) _stroke(slot, isNew: false);
  }

  /// The next half hour in one direction, over what some days don't have.
  Slot? _beside(Slot from, int days, int rows) {
    var day = from.day + days, row = _table.rowOf(from) + rows;
    while (day >= 0 &&
        day < _table.days.length &&
        row >= 0 &&
        row < _table.rows.length) {
      if (_table.rows[row].places[day] case final at?) {
        return (day: day, at: at);
      }
      day += days;
      row += rows;
    }
    return null;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      if (event.logicalKey == LogicalKeyboardKey.shiftLeft ||
          event.logicalKey == LogicalKeyboardKey.shiftRight) {
        _start = null;
      }
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.enter) {
      if (event is KeyDownEvent) _press(_cursor);
      return KeyEventResult.handled;
    }
    final (int, int)? way = switch (key) {
      LogicalKeyboardKey.arrowUp => (0, -1),
      LogicalKeyboardKey.arrowDown => (0, 1),
      LogicalKeyboardKey.arrowLeft => (-1, 0),
      LogicalKeyboardKey.arrowRight => (1, 0),
      _ => null,
    };
    if (way == null) return KeyEventResult.ignored;
    final next = _beside(_cursor, way.$1, way.$2);
    if (next == null) return KeyEventResult.handled;
    if (HardwareKeyboard.instance.isShiftPressed) {
      if (_start == null) _stroke(_cursor, isNew: true);
      _stroke(next, isNew: false);
    } else {
      _start = null;
      setState(() => _cursor = next);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_cursorKey.currentContext case final cell?) {
        Scrollable.ensureVisible(
          cell,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
        Scrollable.ensureVisible(
          cell,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
    return KeyEventResult.handled;
  }

  Widget _many(
    List<Slot> slots, {
    required String label,
    required Widget child,
  }) {
    final onMany = widget.onMany;
    return onMany == null
        ? child
        : Semantics(
            label: label,
            button: true,
            excludeSemantics: true,
            onTap: () => onMany(slots),
            child: InkWell(
              canRequestFocus: false,
              borderRadius: context.palette.corners * 0.5,
              onTap: () => onMany(slots),
              child: child,
            ),
          );
  }

  Widget _heading(int place) {
    final day = _table.days[place];
    final local = day.startsAt.toLocal();
    return SizedBox(
      width: _dayWidth,
      child: _many(
        [for (var at = 0; at < day.halfHours; at++) (day: place, at: at)],
        label: 'All of ${dayText(local)}',
        child: Column(
          children: [
            Text(
              weekdayName(local).substring(0, 3),
              style: TextStyle(fontSize: 14, color: context.palette.muted),
            ),
            Text(
              '${local.day}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hour(int number) {
    final row = _table.rows[number];
    if (number > 0 && row.minute >= 30) return SizedBox(width: _hours);
    final next = number + 1 < _table.rows.length
        ? _table.rows[number + 1]
        : null;
    final text = TimeOfDay(hour: row.hour, minute: row.minute).format(context);
    return SizedBox(
      width: _hours,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: _many(
          [
            for (final one in [
              row,
              if (next != null &&
                  next.minutes == row.minutes + 30 &&
                  next.isSecond == row.isSecond)
                next,
            ])
              for (final (day, at) in one.places.indexed)
                if (at != null) (day: day, at: at),
          ],
          label: '$text on every day',
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: 6, start: 4),
            child: Text(
              text,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(fontSize: 13, color: context.palette.muted),
            ),
          ),
        ),
      ),
    );
  }

  /// The date of the next day, in each column.
  Widget _break(int number) => SizedBox(
    height: _breakHeight,
    child: Row(
      children: [
        SizedBox(width: _hours),
        for (final (place, day) in _table.days.indexed)
          SizedBox(
            width: _dayWidth,
            child: switch (_table.rows[number].places[place]) {
              final at? => Center(
                child: Text(
                  '${weekdayName(day.at(at).toLocal()).substring(0, 3)} '
                  '${day.at(at).toLocal().day}',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 12, color: context.palette.muted),
                ),
              ),
              null => null,
            },
          ),
      ],
    ),
  );

  Widget _cell(Slot slot) {
    final palette = context.palette;
    final at = _table.days[slot.day].at(slot.at);
    final isCursor = _focus.hasFocus && slot == _cursor;
    void press() => _press(slot);
    return Semantics(
      key: isCursor ? _cursorKey : null,
      container: true,
      button: true,
      label:
          '${dayText(at)}, ${clockText(context, at)}, ${widget.labelOf(slot)}',
      excludeSemantics: true,
      onTap: press,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.unknown,
        },
        onTap: press,
        child: Padding(
          padding: const EdgeInsets.only(right: _gap, bottom: _gap),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: isCursor
                  ? Border.all(color: palette.warning, width: 3)
                  : null,
              borderRadius: BorderRadius.circular(3),
            ),
            child: widget.cell(context, slot),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final days = _table.days.length;
      final least = _hours + days * _least * _scale;
      final width = box.maxWidth < least ? least : box.maxWidth;
      // A question about one day needs no cells as wide as the window.
      _dayWidth = ((width - _hours) / days).clamp(0, 160);
      return Scrollbar(
        notificationPredicate: (scroll) => scroll.metrics.axis == Axis.vertical,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    SizedBox(width: _hours),
                    for (var day = 0; day < days; day++) _heading(day),
                  ],
                ),
                const SizedBox(height: 4),
                Flexible(
                  child: SingleChildScrollView(
                    child: Focus(
                      focusNode: _focus,
                      onKeyEvent: _onKey,
                      child: Listener(
                        key: _area,
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: _onDown,
                        onPointerMove: _onMove,
                        onPointerUp: (_) => _start = null,
                        onPointerCancel: (_) => _start = null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (number, row)
                                in _table.rows.indexed) ...[
                              if (_isBreak(number)) _break(number),
                              SizedBox(
                                height: _rowHeight,
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _hour(number),
                                    for (final (day, at) in row.places.indexed)
                                      SizedBox(
                                        width: _dayWidth,
                                        child: at == null
                                            ? null
                                            : _cell((day: day, at: at)),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// The days below each other, with a button for each half hour. For a finger.
class TimeButtons extends StatelessWidget {
  const TimeButtons({
    super.key,
    required this.table,
    required this.look,
    required this.labelOf,
    required this.onPress,
    this.onMany,
  });

  final DayTable table;

  /// How a half hour looks, around the text with its time.
  final Widget Function(BuildContext context, Slot slot, Widget time) look;
  final String Function(Slot slot) labelOf;
  final ValueChanged<Slot> onPress;
  final void Function(List<Slot> slots)? onMany;

  Widget _button(BuildContext context, Slot slot, {required bool isSecond}) {
    final at = table.days[slot.day].at(slot.at);
    final time = '${clockText(context, at)}${isSecond ? ' again' : ''}';
    void press() => onPress(slot);
    return Semantics(
      container: true,
      button: true,
      label: '${dayText(at)}, $time, ${labelOf(slot)}',
      excludeSemantics: true,
      onTap: press,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: context.palette.corners * 0.6,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: press,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: look(
              context,
              slot,
              Text(time, maxLines: 1, softWrap: false),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final least = MediaQuery.textScalerOf(context).scale(78);
      final columns = (box.maxWidth / least).floor().clamp(1, 8);
      final width = (box.maxWidth - (columns - 1) * 6) / columns;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (place, day) in table.days.indexed) ...[
            if (place > 0) const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      dayText(day.startsAt),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                if (onMany case final onMany?)
                  TextButton(
                    onPressed: () => onMany([
                      for (var at = 0; at < day.halfHours; at++)
                        (day: place, at: at),
                    ]),
                    child: Text(
                      'All of it',
                      semanticsLabel: 'All of ${dayText(day.startsAt)}',
                      style: const TextStyle(
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (number, row) in table.rows.indexed)
                  if (row.places[place] case final at?) ...[
                    if (at > 0 &&
                        row.daysLater >
                            table.rows
                                .take(number)
                                .lastWhere((one) => one.places[place] != null)
                                .daysLater)
                      SizedBox(
                        width: box.maxWidth,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            dayText(day.at(at)),
                            style: TextStyle(color: context.palette.muted),
                          ),
                        ),
                      ),
                    SizedBox(
                      width: width,
                      child: _button(context, (
                        day: place,
                        at: at,
                      ), isSecond: row.isSecond),
                    ),
                  ],
              ],
            ),
          ],
        ],
      );
    },
  );
}
