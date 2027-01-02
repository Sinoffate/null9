import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/palette.dart';

/// Whether this is a TV, or a box for one, with Android.
Future<bool> isTv() async {
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  const device = MethodChannel('null9/device');
  return await device.invokeMethod<bool>('isTv') ?? false;
}

/// Keeps the screen of a TV on, or lets it go dark again.
Future<void> keepScreenOn(bool isOn) async {
  const device = MethodChannel('null9/device');
  await device.invokeMethod<void>('keepScreenOn', isOn);
}

/// Makes the app work with the arrows and the middle button of a remote. A keyboard also has
/// Tab, so without this a remote can't leave a text field. A frame stands around what the
/// middle button would press, because the light tint of a button can't be seen from a couch.
class RemoteKeys extends StatelessWidget {
  const RemoteKeys({super.key, this.isQuiet = _never, required this.child});

  /// Whether the app marks what is selected itself, so that no frame is needed.
  final bool Function() isQuiet;
  final Widget child;

  static bool _never() => false;

  static const _shortcuts = {
    SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
      TraversalDirection.up,
      ignoreTextFields: false,
    ),
    SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(
      TraversalDirection.down,
      ignoreTextFields: false,
    ),
    SingleActivator(LogicalKeyboardKey.select): _PressIntent(),
  };

  @override
  Widget build(BuildContext context) => MediaQuery(
    // Then up and down leave a slider too, in place of moving it.
    data: MediaQuery.of(context)
        .copyWith(navigationMode: NavigationMode.directional),
    child: Shortcuts(
      shortcuts: _shortcuts,
      child: Actions(
        actions: {_PressIntent: _PressAction()},
        child: _FocusFrame(isQuiet: isQuiet, child: child),
      ),
    ),
  );
}

class _PressIntent extends Intent {
  const _PressIntent();
}

/// Presses what has the focus. In a text field, that opens the keyboard again after "Back"
/// closed it.
class _PressAction extends Action<_PressIntent> {
  @override
  void invoke(_PressIntent intent) {
    final focused = primaryFocus?.context;
    if (focused == null) return;
    if (focused.findAncestorStateOfType<EditableTextState>() case final text?) {
      text.requestKeyboard();
    } else {
      Actions.maybeInvoke(focused, const ActivateIntent());
    }
  }
}

class _FocusFrame extends StatefulWidget {
  const _FocusFrame({required this.isQuiet, required this.child});

  final bool Function() isQuiet;
  final Widget child;

  @override
  State<_FocusFrame> createState() => _FocusFrameState();
}

class _FocusFrameState extends State<_FocusFrame> {
  final _place = ValueNotifier<Rect?>(null);

  @override
  void initState() {
    super.initState();
    // Flutter takes the keys of some remotes, such as the ones on a phone, for a keyboard on
    // the screen, and would then show no focus.
    FocusManager.instance
      ..highlightStrategy = FocusHighlightStrategy.alwaysTraditional
      ..addListener(_look);
    _follow();
  }

  @override
  void dispose() {
    FocusManager.instance
      ..highlightStrategy = FocusHighlightStrategy.automatic
      ..removeListener(_look);
    _place.dispose();
    super.dispose();
  }

  /// Looks again after each frame, because things also move when a list scrolls. This asks for
  /// no frames of its own.
  void _follow() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    _look();
    _follow();
  });

  void _look() {
    final focus = primaryFocus;
    final context = focus?.context;
    // Pages and headings can hold the focus too, but there is nothing to press. A text field
    // draws its own frame.
    final canPress =
        !widget.isQuiet() &&
        focus != null &&
        context != null &&
        context.mounted &&
        focus is! FocusScopeNode &&
        !focus.skipTraversal &&
        context.findAncestorStateOfType<EditableTextState>() == null;
    final box = canPress ? context.findRenderObject() : null;
    _place.value = box is RenderBox && box.attached && box.hasSize
        ? focus!.rect
        : null;
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _FramePainter(_place, context.palette.text),
    child: widget.child,
  );
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.place, this.colour) : super(repaint: place);

  final ValueListenable<Rect?> place;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final place = this.place.value;
    if (place == null) return;
    // Whole on the screen, also around something at its edge.
    final frame = place.inflate(3).intersect((Offset.zero & size).deflate(2));
    if (frame.isEmpty) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(frame, const Radius.circular(10)),
      Paint()
        ..color = colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.colour != colour;
}
