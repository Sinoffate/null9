import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// An icon that opens a panel while the mouse is over either or the keyboard is in either. A press
/// keeps the panel open, which is also the way for a finger. Escape, another press, or a
/// press somewhere else closes it. A press inside the panel keeps it open too, so that a
/// slider can be dragged past the edge.
class HoverPanel extends StatefulWidget {
  const HoverPanel({
    super.key,
    required this.label,
    required this.icon,
    required this.builder,
    this.foot,
    this.text,
    this.colour,
    this.onOpen,
    this.isSmall = false,
    this.isAbove = false,
  });

  /// What a screen reader calls the icon. There is no tooltip, because the panel would
  /// cover it.
  final String label;
  final IconData icon;

  /// Stands beside the icon.
  final String? text;

  /// The content, which can be scrolled if it is long. It is built only while it is open.
  final WidgetBuilder builder;

  /// Stands below [builder]. It gets what closes the panel.
  final Widget Function(VoidCallback close)? foot;
  final Color? colour;

  /// Hears when the panel opens and closes, also when it goes away while it is open.
  final ValueChanged<bool>? onOpen;

  /// Whether it is no higher than a line of text. Too small for a finger.
  final bool isSmall;

  /// Whether it always opens above the icon, because what is below may not be covered.
  final bool isAbove;

  @override
  State<HoverPanel> createState() => _HoverPanelState();
}

/// What a [HoverPanel] inside it leaves free on a phone, if it opens above.
class NeverCovered extends StatelessWidget {
  const NeverCovered({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _HoverPanelState extends State<HoverPanel> {
  static const _width = 340.0;
  static const _margin = 8.0;

  /// Lets the mouse go from the icon to the panel.
  static const _grace = Duration(milliseconds: 200);

  final _panel = OverlayPortalController();
  Timer? _leaving;
  bool _isHovered = false;
  bool _isFocused = false;
  bool _isPinned = false;
  bool _isOpen = false;

  @override
  void dispose() {
    _leaving?.cancel();
    if (_isOpen) {
      FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
      widget.onOpen?.call(false);
    }
    super.dispose();
  }

  void _update() {
    final isOpen = _isHovered || _isFocused || _isPinned;
    if (isOpen == _isOpen) return;
    setState(() => _isOpen = isOpen);
    if (isOpen) {
      _panel.show();
      FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    } else {
      _panel.hide();
      FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    }
    widget.onOpen?.call(isOpen);
  }

  void _close() {
    _leaving?.cancel();
    _isHovered = _isFocused = _isPinned = false;
    _update();
  }

  /// Before anything else, because Escape may also leave the full screen.
  KeyEventResult _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _close();
    return KeyEventResult.handled;
  }

  void _enter() {
    _leaving?.cancel();
    _isHovered = true;
    _update();
  }

  void _exit() {
    _leaving?.cancel();
    _leaving = Timer(_grace, () {
      _isHovered = false;
      _update();
    });
  }

  void _press() {
    if (_isPinned) return _close();
    _isPinned = true;
    _update();
  }

  void _focus(bool isFocused) {
    // A press gives the focus too, and is no reason to open it twice.
    _isFocused =
        isFocused &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    _update();
  }

  @override
  Widget build(BuildContext context) => TapRegion(
    groupId: this,
    onTapOutside: _isOpen ? (_) => _close() : null,
    // Tab goes from the icon into the panel, and only then to what comes next.
    child: FocusTraversalGroup(
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: _focus,
        child: OverlayPortal.overlayChildLayoutBuilder(
          controller: _panel,
          overlayChildBuilder: _place,
          child: MouseRegion(
            onEnter: (_) => _enter(),
            onExit: (_) => _exit(),
            child: Semantics(
              expanded: _isOpen,
              child: IconButton(
                color: widget.colour,
                iconSize: widget.isSmall ? 16 : null,
                style: widget.isSmall
                    ? IconButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(28, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      )
                    : null,
                onPressed: _press,
                icon: Builder(
                  builder: (context) => Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(widget.icon, semanticLabel: widget.label),
                      if (widget.text case final text?)
                        Flexible(
                          child: Text(
                            text,
                            style: TextStyle(
                              fontSize: widget.isSmall ? 14 : 15,
                              color: IconTheme.of(context).color,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// How far the icon is below the top of what may not be covered. Only on a phone, because a
  /// mouse could not get from the icon to a panel that is further away.
  double _belowTop() {
    if (!widget.isAbove ||
        Theme.of(context).platform != TargetPlatform.android) {
      return 0;
    }
    RenderObject? whole;
    context.visitAncestorElements((element) {
      if (element.widget is! NeverCovered) return true;
      whole = element.findRenderObject();
      return false;
    });
    final icon = context.findRenderObject();
    if (whole == null || icon is! RenderBox) return 0;
    return max(0, icon.localToGlobal(Offset.zero, ancestor: whole).dy);
  }

  /// Below the icon, or above it where there is more room or [HoverPanel.isAbove], and never outside the window.
  Widget _place(BuildContext context, OverlayChildLayoutInfo info) {
    final palette = context.palette;
    final room = info.overlaySize;
    final icon = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final width = min(_width, room.width - 2 * _margin);
    final left = (icon.right - width).clamp(
      _margin,
      max(_margin, room.width - width - _margin),
    );
    final below = room.height - icon.bottom - _margin;
    final top = icon.top - _belowTop();
    final isBelow = !widget.isAbove && below >= icon.top - _margin;
    return Positioned(
      left: left.toDouble(),
      width: width,
      top: isBelow ? icon.bottom : null,
      bottom: isBelow ? null : room.height - top,
      child: TapRegion(
        groupId: this,
        child: MouseRegion(
          onEnter: (_) => _enter(),
          onExit: (_) => _exit(),
          child: Listener(
            onPointerDown: (_) => _isPinned = true,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: max(0, isBelow ? below : top - _margin),
              ),
              child: Material(
                color: palette.panel,
                textStyle: Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(color: palette.text),
                elevation: 6,
                shape: RoundedRectangleBorder(
                  borderRadius: palette.corners,
                  side: BorderSide(color: palette.line),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      widget.builder(context),
                      ?widget.foot?.call(_close),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
