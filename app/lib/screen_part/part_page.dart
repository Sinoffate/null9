import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../call/part_in_screen.dart';
import '../call/screen_part.dart';
import '../call/share_preview.dart';
import '../call/share_support.dart';
import '../ui/in_reach.dart';
import 'screen_part_words.dart';

/// Opens the page on which the person draws a frame around what viewers may see. It starts
/// with [start], or in the middle. Null if they go back, or if the share ends meanwhile.
Future<ScreenPart?> choosePart(
  BuildContext context,
  ScreenLook look, {
  ScreenPart? start,
  bool isSharing = false,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(
    // The call goes on meanwhile. A press beside the window doesn't throw the frame away.
    InReachRoute<ScreenPart>(
      context: navigator.context,
      builder: (_) => OffInReach(
        child: PartPage(look: look, start: start, isSharing: isSharing),
      ),
    ),
  );
}

class PartPage extends StatefulWidget {
  const PartPage({
    super.key,
    required this.look,
    this.start,
    this.isSharing = false,
  });

  final ScreenLook look;
  final ScreenPart? start;

  /// Whether viewers see another part already.
  final bool isSharing;

  @override
  State<PartPage> createState() => _PartPageState();
}

/// What a pull on the frame does: which edges it takes along. All four move the frame.
typedef _Grip = ({bool left, bool top, bool right, bool bottom});

const _inside = (left: true, top: true, right: true, bottom: true);

class _PartPageState extends State<PartPage> {
  final _frameFocus = FocusNode(debugLabel: 'the part that viewers see');
  late ScreenPart _part;

  /// The pull that goes on: its grip, where it began, and the part at that time. No grip
  /// draws a new frame.
  (_Grip?, Offset, ScreenPart)? _pull;
  MouseCursor _cursor = SystemMouseCursors.precise;

  PictureSize get _screen => widget.look.size.value;

  @override
  void initState() {
    super.initState();
    _frameFocus.addListener(_redraw);
    widget.look.size.addListener(_onScreen);
    _part = switch (widget.start) {
      final start? when start.of == _screen => start,
      _ => ScreenPart.middle(_screen),
    };
    unawaited(widget.look.over.then((_) => _leave()));
  }

  @override
  void dispose() {
    widget.look.size.removeListener(_onScreen);
    _frameFocus
      ..removeListener(_redraw)
      ..dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  /// The frame was for another screen.
  void _onScreen() => setState(() {
    _pull = null;
    _part = ScreenPart.middle(_screen);
  });

  /// Nothing is captured any more, so there is nothing to choose.
  void _leave() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  // With the mouse or a finger

  _Grip? _gripAt(Offset at, Size size, PointerDeviceKind? kind) {
    final frame = FramePainter.placeOf(_part, size);
    final reach = kind == PointerDeviceKind.touch ? 24.0 : 10.0;
    if (!frame.inflate(reach).contains(at)) return null;
    // In a small frame, the middle still has to move it.
    final inner = min(reach, frame.shortestSide / 4);
    bool near(double from, double edge, {required bool isLow}) =>
        isLow ? from < edge + inner : from > edge - inner;
    final grip = (
      left: near(at.dx, frame.left, isLow: true),
      top: near(at.dy, frame.top, isLow: true),
      right: near(at.dx, frame.right, isLow: false),
      bottom: near(at.dy, frame.bottom, isLow: false),
    );
    return grip == (left: false, top: false, right: false, bottom: false)
        ? _inside
        : grip;
  }

  static MouseCursor _cursorOf(_Grip? grip) => switch (grip) {
    null => SystemMouseCursors.precise,
    _inside => SystemMouseCursors.move,
    (left: true, top: true, right: _, bottom: _) ||
    (
      left: _,
      top: _,
      right: true,
      bottom: true,
    ) => SystemMouseCursors.resizeUpLeftDownRight,
    (left: true, top: _, right: _, bottom: true) ||
    (
      left: _,
      top: true,
      right: true,
      bottom: _,
    ) => SystemMouseCursors.resizeUpRightDownLeft,
    (left: true, top: _, right: _, bottom: _) ||
    (
      left: _,
      top: _,
      right: true,
      bottom: _,
    ) => SystemMouseCursors.resizeLeftRight,
    _ => SystemMouseCursors.resizeUpDown,
  };

  void _hover(Offset at, Size size, PointerDeviceKind kind) {
    final cursor = _cursorOf(_gripAt(at, size, kind));
    if (cursor != _cursor) setState(() => _cursor = cursor);
  }

  void _startPull(Offset at, Size size, PointerDeviceKind? kind) =>
      _pull = (_gripAt(at, size, kind), at, _part);

  void _goOn(Offset at, Size size) {
    final pull = _pull;
    if (pull == null) return;
    final (grip, from, before) = pull;
    final x = _screen.width / size.width, y = _screen.height / size.height;
    final right = (at.dx - from.dx) * x, down = (at.dy - from.dy) * y;
    setState(() {
      _part = switch (grip) {
        null => ScreenPart.between(
          from.dx * x,
          from.dy * y,
          at.dx * x,
          at.dy * y,
          of: _screen,
        ),
        _inside => before.moved(right, down),
        final grip => before.stretched(
          left: grip.left ? right : 0,
          top: grip.top ? down : 0,
          right: grip.right ? right : 0,
          bottom: grip.bottom ? down : 0,
        ),
      };
    });
  }

  // With the keyboard

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight => const Offset(1, 0),
      LogicalKeyboardKey.arrowUp => const Offset(0, -1),
      LogicalKeyboardKey.arrowDown => const Offset(0, 1),
      _ => null,
    };
    if (direction == null) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final step = direction * (keys.isShiftPressed ? 100 : 10);
    final before = _part;
    setState(() {
      _part = keys.isControlPressed
          ? before.stretched(right: step.dx, bottom: step.dy)
          : before.moved(step.dx, step.dy);
    });
    SemanticsService.sendAnnouncement(
      View.of(context),
      changeInWords(before, _part),
      Directionality.of(context),
    );
    return KeyEventResult.handled;
  }

  Widget _picture(ThemeData theme) => AspectRatio(
    aspectRatio: _screen.width / _screen.height,
    child: LayoutBuilder(
      builder: (context, space) {
        final size = space.biggest;
        return Semantics(
          container: true,
          focusable: true,
          label: 'The part that viewers see',
          value: partInWords(_part),
          child: Focus(
            focusNode: _frameFocus,
            autofocus: true,
            includeSemantics: false,
            onKeyEvent: _onKey,
            child: MouseRegion(
              cursor: _cursor,
              onHover: (event) => _hover(event.localPosition, size, event.kind),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                dragStartBehavior: DragStartBehavior.down,
                onPanStart: (pull) =>
                    _startPull(pull.localPosition, size, pull.kind),
                onPanUpdate: (pull) => _goOn(pull.localPosition, size),
                onPanEnd: (_) => _pull = null,
                onPanCancel: () => _pull = null,
                child: CustomPaint(
                  foregroundPainter: FramePainter(
                    _part,
                    hasHandles: true,
                    focus:
                        _frameFocus.hasFocus &&
                            FocusManager.instance.highlightMode ==
                                FocusHighlightMode.traditional
                        ? theme.colorScheme.onSurface
                        : null,
                  ),
                  child: ColoredBox(
                    color: Colors.black,
                    child: PartPreview(
                      pictures: widget.look.pictures,
                      onSize: widget.look.onSize,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _readyMade(String name, ScreenPart part) => OutlinedButton(
    onPressed: () {
      setState(() => _part = part);
      SemanticsService.sendAnnouncement(
        View.of(context),
        partInWords(part),
        Directionality.of(context),
      );
    },
    child: Text(name),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The buttons of the call can take some of the window.
    return LayoutBuilder(
      builder: (context, room) => _window(theme, room.maxHeight),
    );
  }

  Widget _window(ThemeData theme, double height) {
    // An [AlertDialog] asks its content for its width, which a picture can't tell.
    return Dialog(
      // Escape does nothing by itself where a press beside the window doesn't.
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.pop(context),
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 750),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 14,
              children: [
                Semantics(
                  namesRoute: true,
                  header: true,
                  child: Text(
                    'Which part should viewers see?',
                    style:
                        theme.dialogTheme.titleTextStyle ??
                        theme.textTheme.headlineSmall,
                  ),
                ),
                Center(
                  child: ConstrainedBox(
                    // Everything below it has to stay in view.
                    constraints: BoxConstraints(
                      maxHeight: max(180, height - 380),
                    ),
                    child: _picture(theme),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _readyMade('Left half', ScreenPart.leftHalf(_screen)),
                    _readyMade('Middle', ScreenPart.middle(_screen)),
                    _readyMade('Right half', ScreenPart.rightHalf(_screen)),
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      // The frame itself reads it.
                      child: ExcludeSemantics(
                        child: Text(
                          sizeInDots(_part),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
                // It keeps its place, so that nothing jumps under the mouse.
                Visibility(
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  visible: _frameFocus.hasFocus,
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      Icon(Icons.info_outline, size: 20),
                      Expanded(
                        child: Text(
                          'Arrow keys move the frame. With Ctrl they change its '
                          'size, and with Shift the steps are larger.',
                        ),
                      ),
                    ],
                  ),
                ),
                const Text(
                  'What opens inside the frame is seen too, such as a '
                  'notification.',
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(widget.isSharing ? 'Cancel' : 'Back'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, _part),
                        child: const Text('Use this part'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
