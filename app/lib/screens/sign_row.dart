import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../counters/counter_signs.dart';
import '../state/session.dart';
import '../theme/palette.dart';
import '../timer/timer_sign.dart';
import 'call_places.dart';
import 'parts.dart';

/// The small signs above the people in a call, in one row: what is going on beside talking.
/// `docs/design/where-things-go.md` says what belongs here. Another one is one more entry
/// in [_signs]. Counters come last, because there can be many.
class SignRow extends StatelessWidget {
  const SignRow({super.key, required this.session});

  final Session session;

  static List<Widget> _signs(Session session) => [
    if (session.timer.timer != null) TimerSign(timers: session.timer),
  ];

  /// Whether there is any. Changes with what [changesOf] says.
  static bool hasAny(Session session) =>
      _signs(session).isNotEmpty || _counters(session).isNotEmpty;

  /// Those of the channel of the call.
  static List<Counter> _counters(Session session) =>
      switch (session.callChannel) {
        final channel? when session.hasCountersIn(channel.id) =>
          session.counters.of(channel.id) ?? const [],
        _ => const [],
      };

  static Listenable changesOf(Session session) =>
      Listenable.merge([session.timer, session.counters, session.liveStatus]);

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: changesOf(session),
    builder: (context, _) {
      final signs = _signs(session);
      final counters = _counters(session);
      if (counters.isEmpty) {
        return Wrap(spacing: _gap, runSpacing: _gap, children: signs);
      }
      final row = CounterSigns(
        session: session,
        channel: session.callChannel!,
        counters: counters,
      );
      if (signs.isEmpty) return row;
      return LayoutBuilder(
        builder: (context, box) {
          final free =
              box.maxWidth -
              CounterSigns.leastWidth(context) -
              signs.length * _gap;
          return Row(
            spacing: _gap,
            children: [
              for (final sign in signs)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: max(0, free / signs.length),
                  ),
                  child: sign,
                ),
              Expanded(child: row),
            ],
          );
        },
      );
    },
  );
}

/// One of the [SignRow]. A press opens the rest of it in a panel below the sign, or on a
/// phone in a sheet above the buttons of the call.
class CallSign extends StatefulWidget {
  const CallSign({
    super.key,
    this.leading,
    this.name,
    required this.text,
    this.detail = '',
    required this.label,
    this.action,
    required this.builder,
  });

  /// At both ends of a sign, and between its parts.
  static const inset = 13.0, spacing = 10.0;
  static const textStyle = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.bold,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// The group of [TapRegion]s of the panel around [context]. Whatever opens from there
  /// needs it, or a press would close the panel. Null on a phone.
  static Object? groupOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_PanelGroup>()?.group;

  final Widget? leading;

  /// What [text] is about, in front of it. It is the first to get shorter.
  final String? name;

  /// The most important part. Its digits are equally wide, so that nothing jumps.
  final String text;
  final String detail;

  /// What a screen reader says for the whole sign.
  final String label;

  /// A button at the end that does something without opening the rest.
  final Widget? action;

  /// What a press opens. [close] closes it.
  final Widget Function(BuildContext context, VoidCallback close) builder;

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
    final sheet = CallPlaces.of(context).sheet;
    if (isPhone && sheet.hasPlace) {
      return unawaited(
        sheet.show(
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: Builder(
              builder: (context) => widget.builder(context, sheet.close),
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
          child: Material(
            color: _isOpen ? palette.selection : palette.panel,
            borderRadius: palette.corners,
            child: widget.action == null
                ? _opener(palette, isPhone: isPhone)
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: _opener(palette, isPhone: isPhone)),
                      Padding(
                        padding: const EdgeInsets.only(right: 2),
                        child: widget.action,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _opener(Palette palette, {required bool isPhone}) => Semantics(
    button: true,
    expanded: _isOpen,
    label: widget.label,
    onTap: () => _press(isPhone: isPhone),
    excludeSemantics: true,
    child: InkWell(
      onTap: () => _press(isPhone: isPhone),
      borderRadius: palette.corners,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: isPhone ? 48 : 40),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: CallSign.inset),
          child: _words(palette),
        ),
      ),
    ),
  );

  Widget _words(Palette palette) {
    final colour = _isOpen ? palette.listText : palette.text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: CallSign.spacing,
      children: [
        ?widget.leading,
        if (widget.name case final name?) ...[
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, color: colour),
            ),
          ),
          Text(widget.text, style: CallSign.textStyle.copyWith(color: colour)),
        ] else
          Flexible(
            child: Text(
              widget.text,
              overflow: TextOverflow.ellipsis,
              style: CallSign.textStyle.copyWith(color: colour),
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
                child: _PanelGroup(
                  group: this,
                  child: Builder(
                    builder: (context) => widget.builder(context, _close),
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

class _PanelGroup extends InheritedWidget {
  const _PanelGroup({required this.group, required super.child});

  final Object group;

  @override
  bool updateShouldNotify(_PanelGroup old) => false;
}
