import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../recording/recording_parts.dart';
import 'radio_look.dart';

/// A room on the dial.
typedef Station = ({
  String id,
  String name,

  /// Who is there, in few words.
  String people,
  bool isRecorded,
});

/// The glass with every room, and the needle that finds them.
///
/// It only says where the needle is. Nothing here joins a call.
class TuningDial extends StatefulWidget {
  const TuningDial({
    super.key,
    required this.stations,
    required this.at,
    required this.onTurned,
    required this.onLetGo,
  });

  final List<Station> stations;

  /// Where the needle is: 0 on the first room, 1 on the second, and between them on the
  /// way from one to the other.
  final double at;
  final ValueChanged<double> onTurned;

  /// Called when the hand leaves the needle.
  final VoidCallback onLetGo;

  @override
  State<TuningDial> createState() => _TuningDialState();
}

class _TuningDialState extends State<TuningDial> {
  final _focus = FocusNode();
  bool _hasFocus = false;

  /// Where the glass stands while a hand is on the needle, so that it does not slide away
  /// under the hand.
  double? _held;

  /// More rooms than this slide by under the needle.
  static const _most = 8;
  static const _least = 84.0;

  int get _last => widget.stations.length - 1;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _step(int by) {
    if (_last < 0) return;
    widget.onTurned((widget.at.round() + by).clamp(0, _last).toDouble());
    widget.onLetGo();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown => -1,
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp => 1,
      LogicalKeyboardKey.home => -_last,
      LogicalKeyboardKey.end => _last,
      _ => 0,
    };
    if (by == 0) return KeyEventResult.ignored;
    _step(by);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final stations = widget.stations;
    final here = _last < 0 ? 0 : widget.at.round().clamp(0, _last);
    String words(int index) =>
        '${stations[index].name}, ${stations[index].people}'
        '${stations[index].isRecorded ? ', being recorded' : ''}';
    return Semantics(
      container: true,
      slider: true,
      label: 'Tuning needle. It joins no room',
      value: _last < 0 ? 'No rooms' : words(here),
      increasedValue: here < _last ? words(here + 1) : null,
      decreasedValue: here > 0 ? words(here - 1) : null,
      onIncrease: here < _last ? () => _step(1) : null,
      onDecrease: here > 0 ? () => _step(-1) : null,
      excludeSemantics: true,
      child: Focus(
        focusNode: _focus,
        onKeyEvent: _onKey,
        onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _last < 0 ? RadioLook.glassOff : RadioLook.glassOn,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              width: _hasFocus ? 4 : 16,
              strokeAlign: BorderSide.strokeAlignOutside,
              color: _hasFocus ? RadioLook.cream : RadioLook.hollow,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: LayoutBuilder(builder: _glass),
          ),
        ),
      ),
    );
  }

  Widget _glass(BuildContext context, BoxConstraints box) {
    final stations = widget.stations;
    final width = box.maxWidth;
    // So that the first and the last name have room too.
    const name = 82.0;
    final step = max(
      _least,
      min(
        width / max(1, min(stations.length, _most)),
        // All of them at once, where that is enough for it.
        _last > 0 ? (width - name * 2) / _last : width,
      ),
    );
    final edge = max(step / 2, name);
    final all = max(width, edge * 2 + step * _last);
    double placeOf(double at) => edge + step * at;
    final wanted = (placeOf(widget.at) - width / 2).clamp(0.0, all - width);
    final from = _held ?? wanted;
    void turnTo(double x) => widget.onTurned(
      ((x + from - edge) / step).clamp(0, max(0, _last)).toDouble(),
    );
    void letGo() {
      setState(() => _held = null);
      widget.onLetGo();
    }

    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapUp: _last < 0
            ? null
            : (tap) {
                _focus.requestFocus();
                turnTo(tap.localPosition.dx);
                widget.onLetGo();
              },
        onHorizontalDragStart: _last < 0
            ? null
            : (_) {
                _focus.requestFocus();
                setState(() => _held = from);
              },
        onHorizontalDragUpdate: _last < 0
            ? null
            : (drag) {
                final x = drag.localPosition.dx;
                // At an edge, the rest of the rooms come in.
                if (x < 24 || x > width - 24) {
                  _held = (from + (x < 24 ? -12 : 12)).clamp(0.0, all - width);
                }
                turnTo(x);
              },
        onHorizontalDragEnd: _last < 0 ? null : (_) => letGo(),
        onHorizontalDragCancel: _held == null ? null : letGo,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _ScalePainter(from, step)),
            if (_last >= 0)
              Positioned(
                left: placeOf(widget.at) - from - 4,
                top: 0,
                bottom: 0,
                width: 13,
                child: const CustomPaint(painter: _NeedlePainter()),
              ),
            for (final (index, station) in stations.indexed)
              if (placeOf(index.toDouble()) - from case final x
                  when x > -step && x < width + step)
                Positioned(
                  left: x - step + 6,
                  width: step * 2 - 12,
                  // In two rows, so that long names have room.
                  top:
                      _scaleHeight +
                      (index.isEven
                          ? 12
                          : 6 + (box.maxHeight - _scaleHeight) / 2),
                  child: _Station(station),
                ),
          ],
        ),
      ),
    );
  }
}

const _scaleHeight = 40.0;

class _Station extends StatelessWidget {
  const _Station(this.station);

  final Station station;

  @override
  Widget build(BuildContext context) => Center(
    // The needle goes on behind the words, or it would hide the room that it found.
    child: DecoratedBox(
      decoration: const BoxDecoration(
        color: RadioLook.glassOn,
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: _words(),
      ),
    ),
  );

  Widget _words() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        station.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: RadioLook.title.copyWith(fontSize: 21, color: RadioLook.print),
      ),
      Text(
        station.people,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: RadioLook.label.copyWith(fontSize: 15, color: RadioLook.print),
      ),
      if (station.isRecorded)
        const RecordingMark(colour: RadioLook.print, fontSize: 14),
    ],
  );
}

/// Lines and numbers as on a real radio. They mean nothing.
class _ScalePainter extends CustomPainter {
  const _ScalePainter(this.from, this.step);

  final double from;
  final double step;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = RadioLook.print
      ..strokeWidth = 2.5;
    canvas.drawLine(
      const Offset(0, _scaleHeight),
      Offset(size.width, _scaleHeight),
      ink,
    );
    const parts = 4;
    final small = step / parts;
    for (var n = (from / small).floor(); n * small < from + size.width; n++) {
      final x = n * small - from;
      final isLong = n % parts == parts ~/ 2;
      canvas.drawLine(
        Offset(x, _scaleHeight - (isLong ? 16 : 8)),
        Offset(x, _scaleHeight),
        ink,
      );
      if (!isLong) continue;
      final number = TextPainter(
        text: TextSpan(
          text: '${88 + n ~/ parts * 2}',
          style: RadioLook.label.copyWith(fontSize: 14, color: RadioLook.print),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      number
        ..paint(canvas, Offset(x - number.width / 2, 5))
        ..dispose();
    }
  }

  @override
  bool shouldRepaint(_ScalePainter old) => old.from != from || old.step != step;
}

class _NeedlePainter extends CustomPainter {
  const _NeedlePainter();

  @override
  void paint(Canvas canvas, Size size) {
    const round = Radius.circular(4);
    canvas
      ..drawRRect(
        RRect.fromLTRBR(5, 0, 13, size.height, round),
        Paint()..color = const Color(0x47501E00),
      )
      ..drawRRect(
        RRect.fromLTRBR(0, 0, 8, size.height, round),
        Paint()..color = RadioLook.needle,
      );
  }

  @override
  bool shouldRepaint(_NeedlePainter old) => false;
}
