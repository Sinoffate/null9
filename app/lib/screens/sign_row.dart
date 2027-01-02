import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/session.dart';
import '../theme/palette.dart';
import '../timer/timer_sign.dart';
import '../waiting_list/waiting_parts.dart';
import 'call_places.dart';
import 'parts.dart';

/// The small signs above the people in a call, in one row: what is going on beside talking.
/// `docs/design/where-things-go.md` says what belongs here. Another one is one more entry
/// in [_signs].
class SignRow extends StatelessWidget {
  const SignRow({super.key, required this.session});

  final Session session;

  static List<Widget> _signs(Session session) => [
    if (session.waiting.list != null) WaitingSign(session: session),
    if (session.timer.timer != null) TimerSign(timers: session.timer),
  ];

  /// Whether there is any. Changes with what [changesOf] says.
  static bool hasAny(Session session) => _signs(session).isNotEmpty;

  static Listenable changesOf(Session session) =>
      Listenable.merge([session.timer, session.waiting]);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: changesOf(session),
    builder: (context, _) =>
        Wrap(spacing: 8, runSpacing: 8, children: _signs(session)),
  );
}

/// One of the [SignRow]. A press opens the rest of it in a panel below the sign, or on a
/// phone in a sheet above the buttons of the call. One with [onPressed] does that instead.
class CallSign extends StatefulWidget {
  const CallSign({
    super.key,
    required this.leading,
    required this.text,
    this.detail = '',
    required this.label,
    this.builder,
    this.onPressed,
    this.isLoud = false,
  }) : assert((builder == null) != (onPressed == null));

  final Widget leading;

  /// The most important part. Its digits are equally wide, so that nothing jumps.
  final String text;
  final String detail;

  /// What a screen reader says for the whole sign.
  final String label;

  /// What a press opens. [close] closes it.
  final Widget Function(BuildContext context, VoidCallback close)? builder;
  final VoidCallback? onPressed;

  /// Whether it has the colour of what this person should not miss.
  final bool isLoud;

  @override
  State<CallSign> createState() => _CallSignState();
}

class _CallSignState extends State<CallSign> {
  static const _width = 340.0, _margin = 8.0;

  final _panel = OverlayPortalController();
  bool _isOpen = false;

  @override
  void dispose() {
    if (_isOpen) FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }

  void _press({required bool isPhone}) {
    if (widget.onPressed case final onPressed?) return onPressed();
    final sheet = CallPlaces.of(context).sheet;
    if (isPhone && sheet.hasPlace) {
      return unawaited(
        sheet.show(
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: Builder(
              builder: (context) => widget.builder!(context, sheet.close),
            ),
          ),
        ),
      );
    }
    if (_isOpen) return _close();
    setState(() => _isOpen = true);
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    _panel.show();
  }

  void _close() {
    if (!_isOpen || !mounted) return;
    setState(() => _isOpen = false);
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _panel.hide();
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

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isPhone = MediaQuery.sizeOf(context).width < phoneWidth;
    return TapRegion(
      groupId: this,
      onTapOutside: _isOpen ? (_) => _close() : null,
      child: FocusTraversalGroup(
        child: OverlayPortal.overlayChildLayoutBuilder(
          controller: _panel,
          overlayChildBuilder: _place,
          child: Semantics(
            button: true,
            expanded: widget.onPressed == null ? _isOpen : null,
            label: widget.label,
            onTap: () => _press(isPhone: isPhone),
            excludeSemantics: true,
            child: Material(
              color: widget.isLoud
                  ? palette.accent
                  : _isOpen
                  ? palette.selection
                  : palette.panel,
              borderRadius: palette.corners,
              child: InkWell(
                onTap: () => _press(isPhone: isPhone),
                borderRadius: palette.corners,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: isPhone ? 48 : 40),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    child: _words(palette),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _words(Palette palette) {
    final colour = widget.isLoud
        ? palette.onAccent
        : _isOpen
        ? palette.listText
        : palette.text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        IconTheme.merge(
          data: IconThemeData(color: widget.isLoud ? colour : null),
          child: widget.leading,
        ),
        Flexible(
          child: Text(
            widget.text,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: colour,
            ),
          ),
        ),
        if (widget.detail.isNotEmpty)
          Flexible(
            child: Text(
              widget.detail,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                color: _isOpen ? palette.listMuted : palette.muted,
              ),
            ),
          ),
      ],
    );
  }

  Widget _place(BuildContext context, OverlayChildLayoutInfo info) {
    final palette = context.palette;
    final room = info.overlaySize;
    final sign = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    final width = min(_width, room.width - 2 * _margin);
    final left = sign.left.clamp(
      _margin,
      max(_margin, room.width - width - _margin),
    );
    final top = sign.bottom + _margin;
    return Positioned(
      left: left.toDouble(),
      width: width,
      top: top,
      child: TapRegion(
        groupId: this,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: max(0, room.height - top - _margin),
          ),
          child: Semantics(
            container: true,
            explicitChildNodes: true,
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
                child: widget.builder!(context, _close),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
