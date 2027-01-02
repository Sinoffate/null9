import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../quick_switcher/call_spots.dart';
import '../screens/call_bar.dart';
import '../screens/closed_sign.dart';
import '../theme/palette.dart';
import '../theme/reading.dart';
import '../ui/in_reach.dart';
import 'interface_host.dart';

/// The call along the bottom of a scene: the app's own panel about it, and the buttons.
///
/// It stands below the scene and not on it, so that nothing in the scene can cover it.
class CallDock extends StatelessWidget {
  const CallDock({
    super.key,
    required this.host,
    this.leaveWord = 'Leave',
    this.style,
    this.buttonBuilder,
    this.holdsButtonsStill = false,
  });

  final InterfaceHost host;

  /// What the button to leave says on this scene. Its tooltip and a screen reader always
  /// say "Leave call".
  final String leaveWord;
  final TextStyle? style;

  /// Draws a button in another way. Null for the usual one.
  final Widget Function(CallControl control)? buttonBuilder;

  /// Whether the buttons stay where they are when someone starts to share, or a warning
  /// appears. What is shared then stands between them and the panel, or above in a narrow
  /// window.
  final bool holdsButtonsStill;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final channel = host.session.callChannel;
    final most = MediaQuery.sizeOf(context).height * 0.4;
    return CallSpot(
      child: ColoredBox(
        color: palette.bar,
        child: holdsButtonsStill && channel != null
            ? _still(context, palette, channel, most)
            : ConstrainedBox(
                constraints: BoxConstraints(maxHeight: most),
                child: Row(
                  children: [
                    _panel(),
                    Expanded(
                      child: channel == null
                          ? const SizedBox.shrink()
                          : _row(context, palette, channel),
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
              ),
      ),
    );
  }

  static const _panelWidth = 350.0;

  Widget _panel({bool hasShares = true}) => SizedBox(
    width: _panelWidth,
    child: SingleChildScrollView(
      child: host.callBar(hasButtons: false, hasShares: hasShares),
    ),
  );

  Widget _row(BuildContext context, Palette palette, Channel channel) =>
      Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 8,
          children: _buttons(context, palette, channel),
        ),
      );

  /// The buttons keep to the lower right corner, and get their width before what is shared.
  Widget _still(
    BuildContext context,
    Palette palette,
    Channel channel,
    double most,
  ) => LayoutBuilder(
    builder: (context, box) {
      final buttons = callControls(host.call, host.session, channel).length;
      final text = ReadingScope.room(context);
      final room = box.maxWidth - _panelWidth - 12;
      final isWide = room - buttons * 145 * text >= 300 * text;
      Widget shares(double height) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 440 * text, maxHeight: height),
        child: SingleChildScrollView(child: host.callShares()),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isWide) shares(most / 2),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: most),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _panel(hasShares: false),
                Expanded(
                  child: isWide
                      ? Center(heightFactor: 1, child: shares(most))
                      : const SizedBox.shrink(),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: room),
                  child: _row(context, palette, channel),
                ),
                const SizedBox(width: 12),
              ],
            ),
          ),
        ],
      );
    },
  );

  List<Widget> _buttons(
    BuildContext context,
    Palette palette,
    Channel channel,
  ) => [
    for (final control in callControls(host.call, host.session, channel))
      Tooltip(
        message: control.label ?? control.text,
        excludeFromSemantics: true,
        child: InReach(
          child: buttonBuilder?.call(control) ?? _button(palette, control),
        ),
      ),
  ];

  Widget _button(Palette palette, CallControl control) {
    final (
      :icon,
      :text,
      command: _,
      :label,
      :isOn,
      :isLeave,
      :isTaken,
      :onTap,
    ) = control;
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: isLeave
            ? palette.leave
            : isOn
            ? palette.accent
            : palette.selection,
        foregroundColor: isLeave
            ? palette.onLeave
            : isOn
            ? palette.onAccent
            : palette.listText,
        disabledBackgroundColor: Colors.transparent,
        disabledForegroundColor: isTaken
            ? palette.listDanger
            : palette.listMuted,
        side: onTap == null ? BorderSide(color: palette.selection) : null,
        shape: const StadiumBorder(),
        minimumSize: const Size(48, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20),
      ),
      onPressed: onTap,
      icon: isTaken
          ? TakenIcon(icon, size: 20, colour: palette.listDanger)
          : Icon(icon, size: 20),
      label: Text(
        isLeave && text == 'Leave' ? leaveWord : text,
        semanticsLabel: label,
        style: (style ?? const TextStyle()).copyWith(
          fontSize: 17,
          color: isTaken
              ? palette.listDanger
              : onTap == null
              ? palette.listMuted
              : isLeave
              ? palette.onLeave
              : isOn
              ? palette.onAccent
              : palette.listText,
        ),
      ),
    );
  }
}
