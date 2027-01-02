import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:material_ui/material_ui.dart';

import '../interfaces/app_interface.dart';
import '../interfaces/title_trims.dart';
import '../theme/palette.dart';
import '../ui/edge_window.dart';
import '../ui/window_frame.dart';
import 'parts.dart';

/// Puts a title bar above the whole app, in its look, while the app draws the frame of its
/// window itself.
class FramedWindow extends StatelessWidget {
  const FramedWindow({
    super.key,
    required this.frame,
    required this.interface,
    required this.child,
  });

  final WindowFrame frame;

  /// Null in the normal view.
  final AppInterface? interface;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([frame, EdgeWindow.isOn]),
    child: child,
    builder: (context, child) {
      // The bar at the edge of the screen has no frame.
      final isDrawn = frame.isDrawn && !EdgeWindow.isOn.value;
      final media = MediaQuery.of(context);
      final hasEdges = isDrawn && frame.needsGrabs && !frame.isMaximized;
      // The same widgets in every case, so that the app below never starts over.
      return Stack(
        children: [
          Column(
            children: [
              if (isDrawn) TitleBar(frame: frame, interface: interface),
              Expanded(
                key: const ValueKey('app'),
                child: MediaQuery(
                  data: isDrawn
                      ? media.copyWith(
                          size: Size(
                            media.size.width,
                            media.size.height - WindowFrame.height,
                          ),
                        )
                      : media,
                  // Otherwise a page hides the title bar from screen readers.
                  child: Semantics(container: true, child: child),
                ),
              ),
            ],
          ),
          if (hasEdges) ...[
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _Outline(frameColour(context.palette)),
                ),
              ),
            ),
            // The corners last, so that they lie above the others.
            for (final isCorner in [false, true])
              for (final edge in WindowEdge.values)
                if (edge.isCorner == isCorner) _Edge(edge: edge, frame: frame),
          ],
        ],
      );
    },
  );
}

/// The line around the window.
Color frameColour(Palette palette) =>
    Color.lerp(palette.bar, palette.listText, 0.35)!;

/// A line along each edge. A border would be one shape as large as the window, which without a
/// fast graphics card doubles the work for every picture of the app.
class _Outline extends CustomPainter {
  const _Outline(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = colour;
    final Size(:width, :height) = size;
    for (final line in [
      Rect.fromLTRB(0, 0, width, 1),
      Rect.fromLTRB(0, height - 1, width, height),
      Rect.fromLTRB(0, 1, 1, height - 1),
      Rect.fromLTRB(width - 1, 1, width, height - 1),
    ]) {
      canvas.drawRect(line, paint);
    }
  }

  @override
  bool shouldRepaint(_Outline old) => old.colour != colour;
}

/// Resizes the window, where the desktop leaves that to the app.
class _Edge extends StatelessWidget {
  const _Edge({required this.edge, required this.frame});

  static const _thick = 5.0, _corner = 12.0;

  final WindowEdge edge;
  final WindowFrame frame;

  @override
  Widget build(BuildContext context) {
    final WindowEdge(:side, :isCorner) = edge;
    return Positioned(
      left: side.x > 0 ? null : 0,
      right: side.x < 0 ? null : 0,
      top: side.y > 0 ? null : 0,
      bottom: side.y < 0 ? null : 0,
      width: side.x == 0
          ? null
          : isCorner
          ? _corner
          : _thick,
      height: side.y == 0
          ? null
          : isCorner
          ? _corner
          : _thick,
      child: MouseRegion(
        cursor: edge.cursor,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (press) {
            if (press.buttons == kPrimaryButton) frame.resize(edge);
          },
        ),
      ),
    );
  }
}

/// The app's name and the buttons of the window. Screen readers and the keyboard have the
/// ways of the system for these as well.
class TitleBar extends StatelessWidget {
  const TitleBar({super.key, required this.frame, required this.interface});

  static const _baseline = 21.0;

  final WindowFrame frame;
  final AppInterface? interface;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = frame.isActive ? palette.listText : palette.listMuted;
    Widget name = Container(
      height: WindowFrame.height,
      padding: const EdgeInsets.only(left: 12),
      child: LayoutBuilder(
        builder: (context, space) => Row(
          spacing: 10,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Both stand on one line, whatever the font.
            const Padding(
              padding: EdgeInsets.only(top: _baseline - 13.5),
              child: ExcludeSemantics(child: Mark(width: 26)),
            ),
            // Whole or not at all.
            if (space.maxWidth >= 100)
              Baseline(
                baseline: _baseline,
                baselineType: TextBaseline.alphabetic,
                child: Text(
                  'Null9',
                  textScaler: TextScaler.noScaling,
                  style: palette.heading(15, colour: ink),
                ),
              ),
          ],
        ),
      ),
    );
    if (frame.needsGrabs) {
      name = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => frame.move(),
        onDoubleTap: frame.maximize,
        onSecondaryTapDown: (_) => frame.openMenu(),
        child: name,
      );
    }
    return SizedBox(
      height: WindowFrame.height,
      child: DefaultTextStyle(
        style: TextStyle(
          fontFamily: palette.font,
          color: ink,
          decoration: TextDecoration.none,
        ),
        child: CustomPaint(
          painter: _Ground(palette, interface?.trim, isActive: frame.isActive),
          child: Row(
            children: [
              Expanded(child: name),
              _Button(
                label: 'Minimize',
                glyph: _Glyph.minimize,
                ink: ink,
                onPressed: frame.minimize,
              ),
              _Button(
                label: frame.isMaximized ? 'Restore' : 'Maximize',
                glyph: frame.isMaximized ? _Glyph.restore : _Glyph.maximize,
                ink: ink,
                told: frame.maximizeButton,
                onPressed: frame.maximize,
              ),
              _Button(
                label: 'Close',
                glyph: _Glyph.close,
                ink: ink,
                onPressed: frame.close,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Ground extends CustomPainter {
  const _Ground(this.palette, this.trim, {required this.isActive});

  final Palette palette;

  /// Without the keyboard, the window looks quieter.
  final bool isActive;
  final TitleTrim? trim;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..clipRect(Offset.zero & size)
      ..drawColor(palette.bar, BlendMode.src);
    if (trim case final trim?) {
      if (!isActive) {
        canvas.saveLayer(null, Paint()..color = const Color(0x73000000));
      }
      trim(canvas, size, palette);
      if (!isActive) canvas.restore();
    } else {
      canvas.drawRect(
        Rect.fromLTWH(0, size.height - 1, size.width, 1),
        Paint()..color = palette.selection,
      );
    }
  }

  @override
  bool shouldRepaint(_Ground old) =>
      old.palette != palette || old.trim != trim || old.isActive != isActive;
}

enum _Glyph { minimize, maximize, restore, close }

class _Button extends StatefulWidget {
  const _Button({
    required this.label,
    required this.glyph,
    required this.ink,
    required this.onPressed,
    this.told = ButtonState.idle,
  });

  final String label;
  final _Glyph glyph;
  final Color ink;
  final VoidCallback onPressed;

  /// What the system says about the mouse, where it does not come to the app.
  final ButtonState told;

  @override
  State<_Button> createState() => _ButtonState();
}

class _ButtonState extends State<_Button> {
  var _own = ButtonState.idle;

  void _set(ButtonState state) => setState(() => _own = state);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final state = widget.told == ButtonState.idle ? _own : widget.told;
    final isClose = widget.glyph == _Glyph.close;
    final fill = isClose ? Palette.leaveColour : palette.selection;
    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onPressed,
      child: MouseRegion(
        onEnter: (_) => _set(ButtonState.hovered),
        onExit: (_) => _set(ButtonState.idle),
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _set(ButtonState.pressed),
          onTapUp: (_) => _set(ButtonState.hovered),
          onTapCancel: () => _set(ButtonState.idle),
          onTap: widget.onPressed,
          child: CustomPaint(
            size: const Size(WindowFrame.buttonWidth, WindowFrame.height),
            painter: _GlyphPainter(
              widget.glyph,
              ink: isClose && state != ButtonState.idle
                  ? const Color(0xFF1A0A06)
                  : widget.ink,
              fill: switch (state) {
                ButtonState.idle => null,
                ButtonState.hovered => fill,
                ButtonState.pressed => Color.lerp(fill, palette.bar, 0.35)!,
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, {required this.ink, required this.fill});

  final _Glyph glyph;
  final Color ink;

  /// Null shows the bar behind it.
  final Color? fill;

  @override
  void paint(Canvas canvas, Size size) {
    // Leaves the line at the bottom of the bar.
    if (fill case final fill?) {
      canvas.drawRect(
        Offset.zero & Size(size.width, size.height - 3),
        Paint()..color = fill,
      );
    }
    final middle = Offset(size.width / 2, size.height / 2 - 1);
    final box = Rect.fromCenter(center: middle, width: 10, height: 10);
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    switch (glyph) {
      case _Glyph.minimize:
        canvas.drawLine(box.centerLeft, box.centerRight, line);
      case _Glyph.maximize:
        canvas.drawRect(box, line);
      case _Glyph.restore:
        canvas
          ..drawRect(box.topLeft + const Offset(0, 3) & const Size(7, 7), line)
          ..drawPath(
            Path()
              ..moveTo(box.left + 3, box.top + 3)
              ..lineTo(box.left + 3, box.top)
              ..lineTo(box.right, box.top)
              ..lineTo(box.right, box.bottom - 3)
              ..lineTo(box.right - 3, box.bottom - 3),
            line,
          );
      case _Glyph.close:
        canvas
          ..drawLine(box.topLeft, box.bottomRight, line)
          ..drawLine(box.topRight, box.bottomLeft, line);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.ink != ink || old.fill != fill;
}
