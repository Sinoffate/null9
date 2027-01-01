import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../theme/palette.dart';
import '../times/moment.dart' show firstWeekday, monthNames, weekdayName;
import 'free_draft.dart';

/// Two weeks from which someone picks days, one by one or by dragging. Days have no zone here:
/// each is midnight in UTC, so that none is longer than another.
class DayPicker extends StatefulWidget {
  const DayPicker({
    super.key,
    required this.days,
    required this.first,
    required this.last,
    required this.today,
    required this.onChanged,
  });

  final Set<DateTime> days;

  /// The days that can be picked, from the first one to the last.
  final DateTime first, last;
  final DateTime today;

  /// Null while nothing can change.
  final ValueChanged<Set<DateTime>>? onChanged;

  @override
  State<DayPicker> createState() => _DayPickerState();
}

class _DayPickerState extends State<DayPicker> {
  static const _shown = 14;
  final _area = GlobalKey();

  /// How many pages of two weeks after the first one.
  int _page = 0;

  /// Where a drag began, what was picked then, and whether it adds days.
  DateTime? _start;
  Set<DateTime> _before = const {};
  bool _adds = true;

  static DateTime _after(DateTime day, int days) =>
      DateTime.utc(day.year, day.month, day.day + days);

  DateTime get _from {
    final country = View.of(context).platformDispatcher.locale.countryCode;
    final passed = (widget.today.weekday - firstWeekday(country)) % 7;
    return _after(widget.today, _page * _shown - passed);
  }

  bool _isOpen(DateTime day) =>
      !day.isBefore(widget.first) && !day.isAfter(widget.last);

  DateTime? _dayAt(Offset global) {
    final box = _area.currentContext!.findRenderObject()! as RenderBox;
    final at = box.globalToLocal(global);
    final column = (at.dx / box.size.width * 7).floor();
    final row = (at.dy / box.size.height * _shown / 7).floor();
    if (column < 0 || column > 6 || row < 0 || row >= _shown ~/ 7) return null;
    return _after(_from, row * 7 + column);
  }

  void _drag(DateTime to) {
    final start = _start!;
    final (from, last) = to.isBefore(start) ? (to, start) : (start, to);
    final days = {..._before};
    for (var day = from; !day.isAfter(last); day = _after(day, 1)) {
      if (!_adds) {
        days.remove(day);
      } else if (_isOpen(day) && days.length < mostDays) {
        days.add(day);
      }
    }
    widget.onChanged!(days);
  }

  void _press(DateTime day) {
    _begin(day);
    _start = null;
  }

  void _begin(DateTime day) {
    _start = day;
    _before = widget.days;
    _adds = !widget.days.contains(day);
    _drag(day);
  }

  void _onDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton ||
        widget.onChanged == null) {
      return;
    }
    final day = _dayAt(event.position);
    if (day != null && _isOpen(day)) _begin(day);
  }

  void _onMove(PointerMoveEvent event) {
    if (_start == null || event.kind != PointerDeviceKind.mouse) return;
    if (_dayAt(event.position) case final day?) _drag(day);
  }

  String get _months {
    final first = _from, last = _after(first, _shown - 1);
    final from = monthNames[first.month - 1], to = monthNames[last.month - 1];
    return from == to
        ? '$from ${last.year}'
        : first.year == last.year
        ? '$from and $to ${last.year}'
        : '$from ${first.year} and $to ${last.year}';
  }

  Widget _day(DateTime day) {
    final palette = context.palette;
    final isPicked = widget.days.contains(day);
    final isFull = !isPicked && widget.days.length >= mostDays;
    final press = _isOpen(day) && !isFull && widget.onChanged != null
        ? () => _press(day)
        : null;
    final isToday = day == widget.today;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Semantics(
        container: true,
        button: true,
        enabled: press != null,
        selected: isPicked,
        label:
            '${weekdayName(day)}, ${dayInWords(day)}'
            '${isToday ? ', today' : ''}',
        excludeSemantics: true,
        onTap: press,
        child: Material(
          color: isPicked ? palette.accent : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: palette.corners * 0.8,
            side: isToday ? BorderSide(color: palette.muted) : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            // A mouse has already picked it when its button went down.
            onTap: press == null ? null : () => _tap(day),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '${day.day}',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: isPicked ? FontWeight.bold : null,
                    color: isPicked
                        ? palette.onAccent
                        : _isOpen(day)
                        ? palette.text
                        : palette.muted.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _isByMouse = false;

  void _tap(DateTime day) {
    if (!_isByMouse) _press(day);
  }

  @override
  Widget build(BuildContext context) {
    final from = _from;
    final small = TextStyle(fontSize: 13, color: context.palette.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: const Text(
                  'Which days',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            Text(
              '${widget.days.length} of $mostDays',
              style: small.copyWith(fontSize: 14),
            ),
            IconButton(
              tooltip: 'Two weeks earlier',
              icon: const Icon(Icons.keyboard_arrow_up),
              onPressed: _page == 0 ? null : () => setState(() => _page--),
            ),
            IconButton(
              tooltip: 'Two weeks later',
              icon: const Icon(Icons.keyboard_arrow_down),
              onPressed: _after(from, _shown).isAfter(widget.last)
                  ? null
                  : () => setState(() => _page++),
            ),
          ],
        ),
        Semantics(liveRegion: true, child: Text(_months, style: small)),
        const SizedBox(height: 6),
        // Each day says its name to a screen reader.
        ExcludeSemantics(
          child: Row(
            children: [
              for (var day = 0; day < 7; day++)
                Expanded(
                  child: Text(
                    weekdayName(_after(from, day)).substring(0, 3),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    softWrap: false,
                    style: small,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Listener(
          key: _area,
          onPointerDown: (event) {
            _isByMouse =
                event.kind == PointerDeviceKind.mouse &&
                event.buttons == kPrimaryMouseButton;
            _onDown(event);
          },
          onPointerMove: _onMove,
          onPointerUp: (_) {
            _start = null;
            // After the press that this ends. The keyboard presses too.
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _isByMouse = false,
            );
            WidgetsBinding.instance.ensureVisualUpdate();
          },
          onPointerCancel: (_) {
            _start = null;
            _isByMouse = false;
          },
          child: Column(
            children: [
              for (var week = 0; week < _shown ~/ 7; week++)
                Row(
                  children: [
                    for (var day = 0; day < 7; day++)
                      Expanded(child: _day(_after(from, week * 7 + day))),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
