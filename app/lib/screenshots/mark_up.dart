import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'drawing.dart';

/// A picture with the tools to draw on it. Everything works with a mouse, a finger or the
/// keyboard alone.
class MarkUp extends StatefulWidget {
  const MarkUp({super.key, required this.drawing});

  final Drawing drawing;

  @override
  State<MarkUp> createState() => _MarkUpState();
}

class _MarkUpState extends State<MarkUp> {
  /// Null moves what is there already.
  MarkKind? _tool = MarkKind.arrow;
  String _color = markColors.keys.first;
  final _focus = FocusNode(debugLabel: 'picture');
  ui.Image? _image;

  /// The mark that is being drawn, or moved, and not kept yet.
  Mark? _fresh;
  int? _moving;

  Drawing get _drawing => widget.drawing;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    final image = await imageOf(_drawing.pixels);
    if (!mounted) return image.dispose();
    setState(() => _image = image);
  }

  @override
  void dispose() {
    _focus.dispose();
    _image?.dispose();
    super.dispose();
  }

  Mark _newMark(MarkKind kind, List<Offset> points, {String text = ''}) => Mark(
    kind,
    points,
    // One that shows how much is hidden, and never looks like part of the drawing.
    color: kind == MarkKind.cover ? markColors['Black']! : markColors[_color]!,
    text: text,
  );

  void _down(Offset at, double room) {
    _focus.requestFocus();
    switch (_tool) {
      case null:
        _moving = _drawing.markAt(at, room);
        _drawing.chosen = _moving;
        if (_moving case final index?) {
          setState(() => _fresh = _drawing.marks[index]);
        }
      case MarkKind.text:
        break;
      case final kind:
        setState(
          () => _fresh = _newMark(kind, [at, if (kind != MarkKind.pen) at]),
        );
    }
  }

  void _drag(Offset to, Offset by) {
    final fresh = _fresh;
    if (fresh == null) return;
    setState(
      () => _fresh = _moving != null ? fresh.moved(by) : fresh.endingAt(to),
    );
  }

  void _up() {
    final fresh = _fresh;
    if (fresh == null) return;
    if (_moving case final index?) {
      if (fresh.points.first != _drawing.marks[index].points.first) {
        _drawing.change(index, fresh);
      }
    } else {
      _drawing.add(fresh);
    }
    _drop();
  }

  void _drop() => setState(() {
    _fresh = null;
    _moving = null;
  });

  Future<void> _write(Offset at) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _TextDialog(),
    );
    if (!mounted) return;
    if (text != null) _drawing.add(_newMark(MarkKind.text, [at], text: text));
    _focus.requestFocus();
  }

  /// Without a mouse, a mark starts in the middle, and the arrow keys take it from there.
  void _place() {
    final size = _drawing.size;
    final middle = size.center(Offset.zero);
    final reach = Offset(size.width, size.height) / 8;
    switch (_tool) {
      case null:
        final count = _drawing.marks.length;
        if (count > 0) {
          _drawing.chosen = ((_drawing.chosen ?? -1) + 1) % count;
        }
      case MarkKind.text:
        unawaited(_write(middle - reach));
      // A line that the keys can't bend would help nobody.
      case MarkKind.pen:
        break;
      case final kind:
        _drawing.add(_newMark(kind, [middle - reach, middle + reach]));
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final step = max(1.0, _drawing.size.longestSide / 200);
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
    final chosen = _drawing.chosen;
    if (by != null && chosen != null) {
      final mark = _drawing.marks[chosen];
      _drawing.change(
        chosen,
        keys.isShiftPressed ? mark.stretched(by) : mark.moved(by),
        isSmall: true,
      );
      return KeyEventResult.handled;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.enter ||
              LogicalKeyboardKey.numpadEnter ||
              LogicalKeyboardKey.space
          when event is KeyDownEvent:
        _place();
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace
          when chosen != null:
        _drawing.remove(chosen);
      case _:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
          _drawing.undo,
      const SingleActivator(LogicalKeyboardKey.keyY, control: true):
          _drawing.redo,
      const SingleActivator(
        LogicalKeyboardKey.keyZ,
        control: true,
        shift: true,
      ): _drawing.redo,
    },
    child: ListenableBuilder(
      listenable: _drawing,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        // On a phone, the thumb is at the bottom.
        children: isNarrow(context)
            ? [Expanded(child: _canvas()), _tools()]
            : [_tools(), Expanded(child: _canvas())],
      ),
    ),
  );

  static const _icons = {
    null: Icons.open_with,
    MarkKind.arrow: Icons.arrow_outward,
    MarkKind.box: Icons.crop_square,
    MarkKind.pen: Icons.edit_outlined,
    MarkKind.text: Icons.title,
    MarkKind.cover: Icons.visibility_off_outlined,
  };

  Widget _tools() {
    final palette = context.palette;
    return Wrap(
      spacing: 2,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final MapEntry(key: kind, value: icon) in _icons.entries)
          IconButton(
            tooltip: kind?.title ?? 'Move',
            isSelected: _tool == kind,
            style: IconButton.styleFrom(
              foregroundColor: palette.text,
              backgroundColor: _tool == kind ? palette.panel : null,
              side: _tool == kind ? BorderSide(color: palette.text) : null,
            ),
            icon: Icon(icon),
            onPressed: () => setState(() => _tool = kind),
          ),
        const SizedBox(width: 8),
        for (final MapEntry(key: name, value: color) in markColors.entries)
          IconButton(
            tooltip: name,
            isSelected: _color == name,
            style: IconButton.styleFrom(
              side: _color == name ? BorderSide(color: palette.text) : null,
            ),
            // A cover is always black.
            onPressed: _tool == MarkKind.cover
                ? null
                : () => setState(() => _color = name),
            icon: DecoratedBox(
              decoration: BoxDecoration(
                color: _tool == MarkKind.cover
                    ? color.withValues(alpha: 0.3)
                    : color,
                shape: BoxShape.circle,
                border: Border.all(color: palette.muted),
              ),
              child: const SizedBox.square(dimension: 20),
            ),
          ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Undo',
          color: palette.text,
          icon: const Icon(Icons.undo),
          onPressed: _drawing.canUndo ? _drawing.undo : null,
        ),
        IconButton(
          tooltip: 'Redo',
          color: palette.text,
          icon: const Icon(Icons.redo),
          onPressed: _drawing.canRedo ? _drawing.redo : null,
        ),
        IconButton(
          tooltip: 'Delete what is chosen',
          color: palette.text,
          icon: const Icon(Icons.delete_outline),
          onPressed: switch (_drawing.chosen) {
            final chosen? => () => _drawing.remove(chosen),
            null => null,
          },
        ),
      ],
    );
  }

  String get _state {
    final count = _drawing.marks.length;
    return [
      '${_drawing.pixels.width} by ${_drawing.pixels.height} pixels.',
      switch (count) {
        0 => 'Nothing is drawn on it.',
        1 => 'One thing is drawn on it.',
        _ => '$count things are drawn on it.',
      },
      if (_drawing.chosen case final chosen?)
        '${_drawing.marks[chosen].kind.title} is chosen.',
    ].join(' ');
  }

  Widget _canvas() => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: _onKey,
    child: Semantics(
      label: 'Picture',
      value: _state,
      hint:
          'Enter adds the chosen tool in the middle, or with Move goes to the next. '
          'The arrow keys move it, with Shift they resize it, and Delete removes it.',
      child: LayoutBuilder(
        builder: (context, box) {
          final size = _drawing.size;
          final scale = min(
            // A small picture is not made larger than it is on the screen.
            1 / MediaQuery.devicePixelRatioOf(context) * 2,
            min(box.maxWidth / size.width, box.maxHeight / size.height),
          );
          // What a finger needs around a thing to hit it.
          final room = 12 / scale;
          return Center(
            child: SizedBox(
              width: size.width * scale,
              height: size.height * scale,
              child: GestureDetector(
                // At once, so that a line starts where the person pressed.
                onPanDown: (at) => _down(at.localPosition / scale, room),
                onPanUpdate: (at) =>
                    _drag(at.localPosition / scale, at.delta / scale),
                onPanEnd: (_) => _up(),
                onPanCancel: _drop,
                onTapUp: _tool == MarkKind.text
                    ? (at) => unawaited(_write(at.localPosition / scale))
                    : null,
                child: ListenableBuilder(
                  listenable: _focus,
                  builder: (context, _) => CustomPaint(
                    painter: _Painter(
                      image: _image,
                      size: size,
                      marks: [
                        for (final (i, mark) in _drawing.marks.indexed)
                          if (i == _moving) ?_fresh else mark,
                        if (_moving == null) ?_fresh,
                      ],
                      chosen: _fresh == null ? _drawing.chosen : null,
                      frame: _focus.hasFocus ? context.palette.warning : null,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _Painter extends CustomPainter {
  const _Painter({
    required this.image,
    required this.size,
    required this.marks,
    required this.chosen,
    required this.frame,
  });

  final ui.Image? image;
  final Size size;
  final List<Mark> marks;
  final int? chosen;

  /// Shows that the picture has the keyboard.
  final Color? frame;

  @override
  void paint(Canvas canvas, Size box) {
    final image = this.image;
    if (image == null) return;
    final scale = box.width / size.width;
    canvas
      ..save()
      ..clipRect(Offset.zero & box)
      ..scale(scale)
      ..drawImage(
        image,
        Offset.zero,
        Paint()..filterQuality = FilterQuality.medium,
      );
    paintMarks(canvas, marks, size);
    if (chosen case final chosen? when chosen < marks.length) {
      final area = marks[chosen]
          .areaIn(size)
          .inflate(lineWidth(size) + 3 / scale);
      // Two colors, so that one of them shows on any picture.
      for (final (color, width) in const [
        (Color(0xFF000000), 3.0),
        (Color(0xFFFFFFFF), 1.0),
      ]) {
        canvas.drawRect(
          area,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = width / scale,
        );
      }
    }
    canvas.restore();
    if (frame case final frame?) {
      canvas.drawRect(
        (Offset.zero & box).inflate(2),
        Paint()
          ..color = frame
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}

class _TextDialog extends StatefulWidget {
  const _TextDialog();

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _text.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Write on the picture'),
    content: SizedBox(
      width: 380,
      child: TextField(
        controller: _text,
        autofocus: true,
        maxLength: longestText,
        onSubmitted: (_) => _done(),
        decoration: const InputDecoration(labelText: 'Text'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Add')),
    ],
  );
}

/// Whether this is as narrow as a phone.
bool isNarrow(BuildContext context) => MediaQuery.sizeOf(context).width < 600;

/// Asks before drawing is thrown away. Answers at once if there is none.
Future<bool> mayDrop(BuildContext context, Drawing drawing) async {
  if (!drawing.canUndo) return true;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Throw this picture away?'),
          content: const Text('What you drew is not sent or saved.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Keep drawing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Throw it away'),
            ),
          ],
        ),
      ) ??
      false;
}
