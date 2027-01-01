import 'dart:async';
import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/reading.dart';
import '../interface_host.dart';
import 'dirt.dart';
import 'grim_colours.dart';
import 'grim_state.dart';
import 'still.dart';

/// Counts the seconds that the engine has moved, a few times a second. That suits an old
/// machine, and costs less than every frame of the screen.
class EngineClock extends ValueNotifier<double> {
  EngineClock() : super(0);

  static const _most = 20;

  /// Drawing takes at most a fifth of the time, so a computer that needs longer for a frame
  /// gets fewer of them.
  static int rateFor(Duration frame) =>
      (200000 ~/ max(1, frame.inMicroseconds)).clamp(1, _most);

  Timer? _timer;
  int _rate = _most;

  /// How long a frame takes, as an average that forgets.
  double _frame = 0;

  void _measure(List<FrameTiming> frames) {
    for (final one in frames) {
      final took = one.buildDuration + one.rasterDuration;
      _frame += (took.inMicroseconds - _frame) / 10;
    }
    final rate = rateFor(Duration(microseconds: _frame.round()));
    // Small differences are not worth a new timer.
    if ((rate - _rate).abs() * 5 <= _rate && rate != _most) return;
    if (rate == _rate) return;
    _rate = rate;
    _start();
  }

  void _start() {
    _timer?.cancel();
    final step = 1 / _rate;
    _timer = Timer.periodic(
      Duration(microseconds: 1000000 ~/ _rate),
      (_) => value += step,
    );
  }

  bool get isRunning => _timer != null;
  set isRunning(bool runs) {
    if (runs == isRunning) return;
    if (runs) {
      SchedulerBinding.instance.addTimingsCallback(_measure);
      _start();
    } else {
      SchedulerBinding.instance.removeTimingsCallback(_measure);
      _timer!.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    isRunning = false;
    super.dispose();
  }
}

/// Gives every part of the engine what it draws and how the toys stand.
class GrimScope extends InheritedWidget {
  const GrimScope({
    super.key,
    required this.host,
    required this.state,
    required this.clock,
    required this.onRepair,
    required super.child,
  });

  final InterfaceHost host;
  final GrimState state;
  final EngineClock clock;

  /// Opens the hatch to a broken part.
  final ValueChanged<GrimModule> onRepair;

  static GrimScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GrimScope>()!;

  @override
  bool updateShouldNotify(GrimScope old) =>
      old.host != host || old.state != state;
}

/// Builds again whenever a toy moves.
class ToyBuilder extends StatelessWidget {
  const ToyBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, GrimState state) builder;

  @override
  Widget build(BuildContext context) {
    final state = GrimScope.of(context).state;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => builder(context, state),
    );
  }
}

/// Moves to [value] like an old spring: past it, and back.
class Sprung extends StatelessWidget {
  const Sprung({
    super.key,
    required this.value,
    required this.builder,
    this.duration = const Duration(milliseconds: 380),
    this.curve = spring,
  });

  static const spring = Cubic(0.3, 1.9, 0.45, 1);

  final double value;
  final Duration duration;
  final Curve curve;
  final Widget Function(BuildContext context, double value) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: value),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : duration,
    curve: curve,
    builder: (context, value, _) => builder(context, value),
  );
}

/// Tilts with the "Gravity" switch.
class Tilted extends StatelessWidget {
  const Tilted({super.key, required this.degrees, required this.child});

  final double degrees;
  final Widget child;

  @override
  Widget build(BuildContext context) => ToyBuilder(
    builder: (context, state) => Sprung(
      value: state.isOn('Gravity') ? 0 : degrees,
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeInOut,
      builder: (context, degrees) =>
          Transform.rotate(angle: degrees * pi / 180, child: child),
    ),
  );
}

/// A plate of the machine: brass edge, four rivets and a lot of dirt.
class GrimPanel extends StatelessWidget {
  const GrimPanel({
    super.key,
    required this.colour,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(14, 11, 14, 11),
    this.label,
  });

  final Color colour;
  final EdgeInsets padding;

  /// What a screen reader calls it.
  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: Still(child: CustomPaint(painter: PlatePainter(colour))),
        ),
        Padding(padding: padding, child: child),
      ],
    ),
  );
}

class PlatePainter extends CustomPainter {
  PlatePainter(this.colour, {this.hasEdge = true, this.dirt = 1})
    : super(repaint: Dirt.one);

  final Color colour;
  final bool hasEdge;

  /// How dirty it is, from 0 to 1.
  final double dirt;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = colour);
    if (Dirt.one.value case final picture?) {
      canvas.drawRect(
        rect,
        Paint()
          ..color = Color.fromRGBO(0, 0, 0, dirt)
          ..shader = ImageShader(
            picture,
            TileMode.repeated,
            TileMode.repeated,
            // Each plate has another part of it, so that no stain comes twice.
            Matrix4.translationValues(
              -(size.width * 7 + colour.toARGB32() % 811).roundToDouble(),
              -(size.height * 3 + colour.toARGB32() % 577).roundToDouble(),
              0,
            ).storage,
          ),
      );
    }
    if (!hasEdge) return;
    final line = Paint()..style = PaintingStyle.stroke;
    for (final (inset, width, colour) in const [
      (1.5, 3.0, GrimColours.black),
      (4.0, 2.0, GrimColours.brass),
      (6.5, 3.0, Color(0xFF0B0808)),
      (8.5, 1.0, Color(0xFF4D3A1C)),
    ]) {
      canvas.drawRect(
        rect.deflate(inset),
        line
          ..color = colour
          ..strokeWidth = width,
      );
    }
    for (final corner in [
      const Offset(13, 13),
      Offset(size.width - 13, 13),
      Offset(13, size.height - 13),
      Offset(size.width - 13, size.height - 13),
    ]) {
      canvas
        ..drawCircle(corner, 4.5, Paint()..color = GrimColours.black)
        ..drawCircle(corner, 2.2, Paint()..color = const Color(0xFF8A7A5E));
    }
  }

  @override
  bool shouldRepaint(PlatePainter old) =>
      old.colour != colour || old.hasEdge != hasEdge || old.dirt != dirt;
}

/// The heading of a plate.
class PlateTitle extends StatelessWidget {
  const PlateTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Still(
      child: ReadingScope.fixed(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GrimFonts.titleStyle(23),
        ),
      ),
    ),
  );
}

/// Anything of the engine that can be pressed, with the mouse, the keyboard or a screen
/// reader. [label] takes the place of the words in it.
class GrimTap extends StatefulWidget {
  const GrimTap({
    super.key,
    required this.onTap,
    required this.child,
    this.label,
    this.isOn,
    this.tooltip,
    this.focusNode,
  });

  final VoidCallback? onTap;
  final String? label;

  /// For what can be on or off.
  final bool? isOn;
  final String? tooltip;
  final FocusNode? focusNode;
  final Widget child;

  @override
  State<GrimTap> createState() => _GrimTapState();
}

class _GrimTapState extends State<GrimTap> {
  bool _hasFocus = false;

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final tap = InkWell(
      onTap: widget.onTap,
      focusNode: widget.focusNode,
      mouseCursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      splashFactory: NoSplash.splashFactory,
      hoverColor: const Color(0x14FFFFFF),
      highlightColor: const Color(0x22000000),
      onFocusChange: (has) => setState(() => _hasFocus = has),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: _hasFocus ? Border.all(color: Colors.white, width: 3) : null,
        ),
        child: label == null
            ? widget.child
            : ExcludeSemantics(child: widget.child),
      ),
    );
    final said = MergeSemantics(
      child: Semantics(
        button: true,
        enabled: widget.onTap != null,
        toggled: widget.isOn,
        label: label,
        child: tap,
      ),
    );
    return switch (widget.tooltip) {
      final tooltip? => Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: said,
      ),
      null => said,
    };
  }
}

/// The sunk frame around a button.
const sunk = BoxDecoration(
  color: Color(0xFF120B0C),
  border: Border.fromBorderSide(BorderSide(color: GrimColours.black, width: 2)),
);

/// Makes a round gradient as flat as the [shape] it is for.
class FlatGradient extends GradientTransform {
  const FlatGradient(this.shape);

  final Rect shape;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    final Offset(:dx, :dy) = shape.center;
    final side = shape.shortestSide;
    return Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(shape.width / side, shape.height / side, 1, 1)
      ..translateByDouble(-dx, -dy, 0, 1);
  }
}
