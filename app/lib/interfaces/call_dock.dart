import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../quick_switcher/call_spots.dart';
import '../screens/call_bar.dart';
import '../theme/palette.dart';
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
  });

  final InterfaceHost host;

  /// What the button to leave says on this scene. Its tooltip and a screen reader always
  /// say "Leave call".
  final String leaveWord;
  final TextStyle? style;

  /// Draws a button in another way. Null for the usual one.
  final Widget Function(CallControl control)? buttonBuilder;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final channel = host.session.callChannel;
    return CallSpot(child: _dock(context, palette, channel));
  }

  Widget _dock(BuildContext context, Palette palette, Channel? channel) =>
      ColoredBox(
        color: palette.bar,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.4,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 350,
                child: SingleChildScrollView(
                  child: host.callBar(hasButtons: false),
                ),
              ),
              Expanded(
                child: channel == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.all(12),
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 10,
                          runSpacing: 8,
                          children: _buttons(context, palette, channel),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
            ],
          ),
        ),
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
        child: buttonBuilder?.call(control) ?? _button(palette, control),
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
      icon: Icon(icon, size: 20),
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
