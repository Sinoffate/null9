import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../state/session.dart';
import '../state/settings.dart';
import '../theme/look.dart';
import '../theme/palette.dart';
import 'parts.dart';
import 'people_list.dart';

/// The people of the server beside the messages, as wide as the person likes.
class PeopleSidebar extends StatefulWidget {
  const PeopleSidebar({
    super.key,
    required this.session,
    required this.settings,
    required this.channel,
    required this.room,
  });

  final Session session;
  final Settings settings;

  /// The channel whose people it lists. Null for everyone on the server.
  final Channel? channel;

  /// The most it may take from the rest of the window.
  final double room;

  static const minWidth = 180.0;
  static const maxWidth = 400.0;
  static const _usualWidth = 240.0;
  static const _open = 'people.open';
  static const _width = 'people.width';

  static bool isOpen(Settings settings) => settings.choice<bool>(_open) ?? true;

  static void setOpen(Settings settings, {required bool isOpen}) =>
      settings.setChoice(_open, isOpen ? null : false);

  @override
  State<PeopleSidebar> createState() => _PeopleSidebarState();
}

class _PeopleSidebarState extends State<PeopleSidebar> {
  /// While the edge is dragged. Kept in the settings only at the end.
  double? _dragged;
  double _from = 0;
  double _grabbedAt = 0;

  double get _saved =>
      widget.settings.choice<num>(PeopleSidebar._width)?.toDouble() ??
      PeopleSidebar._usualWidth;

  double _fit(double width) => width.clamp(
    PeopleSidebar.minWidth,
    max(PeopleSidebar.minWidth, min(PeopleSidebar.maxWidth, widget.room)),
  );

  double get _width => _fit(_dragged ?? _saved);

  void _keep(double? width) =>
      widget.settings.setChoice(PeopleSidebar._width, width?.roundToDouble());

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // It stands across from the channel list.
    final isRight = palette.look.side == ListSide.left;
    final width = _width;
    final edge = _Edge(
      width: width,
      isRight: isRight,
      fit: _fit,
      onStep: (by) => _keep(_fit(_width + by)),
      onReset: () => _keep(null),
      onGrab: (x) {
        _from = width;
        _grabbedAt = x;
      },
      onDrag: (x) => setState(() {
        final moved = x - _grabbedAt;
        _dragged = _fit(_from + (isRight ? -moved : moved));
      }),
      onDrop: () {
        if (_dragged case final dragged?) _keep(dragged);
        setState(() => _dragged = null);
      },
    );
    return SizedBox(
      width: width,
      child: ColoredBox(
        color: palette.list,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isRight) edge,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 4, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: DefaultTextStyle.merge(
                            style: TextStyle(color: palette.listText),
                            child: const PageHeading('People', size: 18),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close the people list',
                          color: palette.listText,
                          onPressed: () => PeopleSidebar.setOpen(
                            widget.settings,
                            isOpen: false,
                          ),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PeopleList(
                      session: widget.session,
                      settings: widget.settings,
                      channel: widget.channel,
                      isOnList: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 12, 16),
                    ),
                  ),
                ],
              ),
            ),
            if (!isRight) edge,
          ],
        ),
      ),
    );
  }
}

/// The edge towards the messages, which changes the width.
class _Edge extends StatefulWidget {
  const _Edge({
    required this.width,
    required this.isRight,
    required this.fit,
    required this.onStep,
    required this.onReset,
    required this.onGrab,
    required this.onDrag,
    required this.onDrop,
  });

  final double width;

  /// Whether the sidebar is to the right of this edge.
  final bool isRight;
  final double Function(double width) fit;

  /// Makes the sidebar this much wider.
  final ValueChanged<double> onStep;
  final VoidCallback onReset;
  final ValueChanged<double> onGrab;
  final ValueChanged<double> onDrag;
  final VoidCallback onDrop;

  @override
  State<_Edge> createState() => _EdgeState();
}

class _EdgeState extends State<_Edge> {
  static const _step = 20.0;

  bool _isPointedAt = false;
  bool _hasFocus = false;

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // The edge goes where the arrow points.
    final towardsRight = widget.isRight ? -_step : _step;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        widget.onStep(-towardsRight);
      case LogicalKeyboardKey.arrowRight:
        widget.onStep(towardsRight);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  String _say(double width) => '${width.round()}';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final width = widget.width;
    final stands = _isPointedAt || _hasFocus;
    return Semantics(
      container: true,
      slider: true,
      label: 'Width of the people list',
      value: _say(width),
      increasedValue: _say(widget.fit(width + _step)),
      decreasedValue: _say(widget.fit(width - _step)),
      onIncrease: () => widget.onStep(_step),
      onDecrease: () => widget.onStep(-_step),
      child: Focus(
        onKeyEvent: _onKey,
        onFocusChange: (hasFocus) => setState(() => _hasFocus = hasFocus),
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeColumn,
          onEnter: (_) => setState(() => _isPointedAt = true),
          onExit: (_) => setState(() => _isPointedAt = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            // So that the edge stays under the pointer.
            dragStartBehavior: DragStartBehavior.down,
            onDoubleTap: widget.onReset,
            onHorizontalDragStart: (drag) =>
                widget.onGrab(drag.globalPosition.dx),
            onHorizontalDragUpdate: (drag) =>
                widget.onDrag(drag.globalPosition.dx),
            onHorizontalDragEnd: (_) => widget.onDrop(),
            onHorizontalDragCancel: widget.onDrop,
            child: Container(
              width: 10,
              alignment: widget.isRight
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: SizedBox(
                width: stands ? 3 : 1,
                height: double.infinity,
                child: ColoredBox(
                  color: stands ? palette.listAccent : palette.line,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
