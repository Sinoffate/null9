import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../permissions/models.dart';
import '../theme/palette.dart';
import 'arrange_channels.dart';

/// What is being dragged in the channel list, and where it would land.
class ChannelDrag extends ChangeNotifier {
  ChannelDrag({required this.server, required this.onDropped});

  /// The server as it is now, which can change during a drag.
  final ServerDetails? Function() server;
  final void Function(Movable item, DropSpot spot) onDropped;

  Movable? _place;
  DropSpot? _spot;
  _StoppableDrag? _drag;
  EdgeDraggingAutoScroller? _scroller;

  Movable? get place => _place;
  DropSpot? get spot => _spot;

  Drag? _start(Movable place, Drag? Function() start) {
    final inner = start();
    if (inner == null) return null;
    _place = place;
    HardwareKeyboard.instance.addHandler(_onKey);
    notifyListeners();
    return _drag = _StoppableDrag(inner, _end);
  }

  bool _onKey(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.escape) return false;
    if (event is KeyDownEvent) _drag?.cancel();
    return true;
  }

  void _over(BuildContext context, Object item, Offset pointer) {
    final place = _place;
    final server = this.server();
    if (place == null || server == null) return;
    final box = context.findRenderObject()! as RenderBox;
    _show(
      dropSpot(
        server,
        place,
        item,
        isLower: box.globalToLocal(pointer).dy > box.size.height / 2,
      ),
    );
    final scrollable = Scrollable.of(context);
    if (_scroller?.scrollable != scrollable) {
      _scroller?.stopAutoScroll();
      _scroller = EdgeDraggingAutoScroller(scrollable, velocityScalar: 20);
    }
    _scroller!.startAutoScrollIfNecessary(
      Rect.fromCenter(center: pointer, width: 1, height: 48),
    );
  }

  void _leave() {
    _scroller?.stopAutoScroll();
    _show(null);
  }

  void _show(DropSpot? spot) {
    if (spot == _spot) return;
    _spot = spot;
    notifyListeners();
  }

  void _drop() {
    if ((_place, _spot) case (final place?, final spot?)) {
      onDropped(place, spot);
    }
  }

  void _end() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _scroller?.stopAutoScroll();
    _scroller = null;
    _drag = null;
    _place = null;
    _spot = null;
    notifyListeners();
  }

  @override
  void dispose() {
    final drag = _drag;
    if (drag != null) {
      _drag = null;
      HardwareKeyboard.instance.removeHandler(_onKey);
      _scroller?.stopAutoScroll();
    }
    super.dispose();
  }
}

/// One heading, channel or spacer of the list. Something can be dropped on it, and with [place]
/// it can be dragged itself.
class ArrangeItem extends StatelessWidget {
  const ArrangeItem({
    super.key,
    required this.drag,
    required this.item,
    required this.groupId,
    required this.name,
    required this.child,
    this.place,
    this.isLast = false,
    this.indent = 0,
  });

  final ChannelDrag drag;

  /// As in [DropSpot.item].
  final Object item;

  /// The group it belongs to, or that it is the heading of.
  final String? groupId;
  final String name;
  final Movable? place;

  /// Whether it ends its group.
  final bool isLast;

  /// How far it stands to the right.
  final double indent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final corners = palette.corners;
    final isHeading = item == (groupId == null ? null : Place.group(groupId!));
    final marked = ListenableBuilder(
      listenable: drag,
      builder: (context, child) {
        final spot = drag.spot;
        final isHere = spot?.item == item;
        final line = BorderSide(color: palette.accent, width: 3);
        final isDragged = switch (drag.place) {
          null => false,
          Place(isGroup: true, :final id) => id == groupId,
          final place => place == item,
        };
        return DecoratedBox(
          decoration: BoxDecoration(
            color: groupId != null && spot?.groupId == groupId
                ? palette.selection.withValues(alpha: 0.4)
                : null,
            // The rows of a group are lit as one area.
            borderRadius: BorderRadius.vertical(
              top: isHeading ? corners.topLeft : Radius.zero,
              bottom: isLast ? corners.bottomLeft : Radius.zero,
            ),
          ),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border(
                top: isHere && !spot!.isBelow ? line : BorderSide.none,
                bottom: isHere && spot!.isBelow ? line : BorderSide.none,
              ),
            ),
            child: Opacity(opacity: isDragged ? 0.4 : 1, child: child),
          ),
        );
      },
      child: child,
    );
    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: _target(marked),
    );
  }

  Widget _target(Widget marked) {
    final place = this.place;
    return Builder(
      builder: (context) => DragTarget<Movable>(
        onMove: (details) => drag._over(context, item, details.offset),
        onLeave: (_) => drag._leave(),
        onAcceptWithDetails: (_) => drag._drop(),
        builder: (context, _, _) => place == null
            ? marked
            : _MouseDraggable(
                drag: drag,
                data: place,
                feedback: _Feedback(name),
                child: marked,
              ),
      ),
    );
  }
}

/// The name of what is dragged, beside the pointer.
class _Feedback extends StatelessWidget {
  const _Feedback(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(left: 14, top: 8),
      child: Material(
        color: palette.selection,
        elevation: 4,
        borderRadius: palette.corners,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 240),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, color: palette.listText),
            ),
          ),
        ),
      ),
    );
  }
}

/// Drags with a mouse only, because a finger scrolls the list and opens menus. Starts
/// late, so that a hand that slips during a click still clicks.
class _MouseDraggable extends Draggable<Movable> {
  const _MouseDraggable({
    required this.drag,
    required Movable super.data,
    required super.feedback,
    required super.child,
  }) : super(
         dragAnchorStrategy: pointerDragAnchorStrategy,
         maxSimultaneousDrags: 1,
       );

  final ChannelDrag drag;

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) =>
      _LateDragRecognizer()
        ..onStart = (position) => drag._start(data!, () => onStart(position));
}

class _LateDragRecognizer extends MultiDragGestureRecognizer {
  _LateDragRecognizer()
    : super(
        debugOwner: null,
        supportedDevices: const {PointerDeviceKind.mouse},
        allowedButtonsFilter: _isPrimary,
      );

  static bool _isPrimary(int buttons) => buttons == kPrimaryButton;

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _LatePointer(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'late mouse drag';
}

class _LatePointer extends MultiDragPointerState {
  _LatePointer(super.initialPosition, super.kind, super.gestureSettings);

  static const _slip = 6.0;

  @override
  void checkForResolutionAfterMove() {
    if (pendingDelta!.distance > _slip) {
      resolve(GestureDisposition.accepted);
    }
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}

/// A drag that can end before the mouse button is up. The rest of it does nothing.
class _StoppableDrag implements Drag {
  _StoppableDrag(this._inner, this._onEnd);

  Drag? _inner;
  final VoidCallback _onEnd;

  void _finish(void Function(Drag inner) how) {
    final inner = _inner;
    if (inner == null) return;
    _inner = null;
    how(inner);
    _onEnd();
  }

  @override
  void update(DragUpdateDetails details) => _inner?.update(details);

  @override
  void end(DragEndDetails details) => _finish((inner) => inner.end(details));

  @override
  void cancel() => _finish((inner) => inner.cancel());
}
