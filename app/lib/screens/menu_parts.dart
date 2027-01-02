import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// Something to do from a menu.
class MenuAction {
  const MenuAction(
    this.icon,
    this.text,
    this.onPressed, {
    String? spoken,
    this.typed,
    this.sign,
  }) : spoken = spoken ?? text;

  final IconData icon;

  /// As the menu shows it, below the name of what it is about.
  final String text;

  /// The same where no menu says what it is about, as screen readers offer it.
  final String spoken;

  /// A word at the end of the line, such as "New".
  final String? sign;
  final VoidCallback onPressed;

  /// What someone can type to do the same.
  final String? typed;
}

/// One line of a menu.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.icon,
    required this.text,
    required this.onPressed,
    this.typed,
    this.sign,
    this.isHarmful = false,
    this.overflowAxis = Axis.horizontal,
  });

  MenuRow.of(
    MenuAction action, {
    super.key,
    VoidCallback? onPressed,
    this.isHarmful = false,
    this.overflowAxis = Axis.horizontal,
  }) : typed = action.typed,
       icon = action.icon,
       text = action.text,
       sign = action.sign,
       onPressed = onPressed ?? action.onPressed;

  final IconData icon;
  final String text;

  /// As in [MenuAction].
  final String? sign;
  final VoidCallback? onPressed;

  /// What someone can type to do the same. Left out where a phone with large text has no room
  /// for it beside [text].
  final String? typed;

  /// Shown in the colour of warnings.
  final bool isHarmful;

  /// As in [MenuItemButton], for a row outside a [MenuAnchor].
  final Axis overflowAxis;

  @override
  Widget build(BuildContext context) {
    final danger = context.palette.danger;
    final hasRoom =
        MediaQuery.sizeOf(context).width /
            MediaQuery.textScalerOf(context).scale(1) >=
        300;
    return MenuItemButton(
      style: isHarmful
          ? MenuItemButton.styleFrom(
              foregroundColor: danger,
              iconColor: danger,
              overlayColor: danger,
            )
          : null,
      overflowAxis: overflowAxis,
      leadingIcon: Icon(icon),
      trailingIcon: switch ((sign, typed)) {
        (final sign?, _) => Text(
          sign,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: context.palette.warning,
          ),
        ),
        (_, final typed?) when hasRoom => Text(
          typed,
          style: TextStyle(fontSize: 13, color: context.palette.muted),
        ),
        _ => null,
      },
      onPressed: onPressed,
      child: Text(text),
    );
  }
}

/// Says at the top of a menu who or what it is about.
class MenuHeading extends StatelessWidget {
  const MenuHeading(this.text, {super.key, this.leading, this.detail});

  final String text;

  /// A smaller line below it.
  final String? detail;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        ?leading,
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: context.palette.text,
                  ),
                ),
                if (detail case final detail?)
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 14,
                      color: context.palette.muted,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// The line between two groups of a menu.
class MenuLine extends StatelessWidget {
  const MenuLine({super.key});

  static const height = 11.0;

  @override
  Widget build(BuildContext context) => const Divider(height: height);
}

/// [groups] with a line between each two of them. Leaves out the empty ones.
List<Widget> menuGroups(List<List<Widget>> groups) {
  final filled = groups.where((group) => group.isNotEmpty);
  return [
    for (final (index, group) in filled.indexed) ...[
      if (index > 0) const MenuLine(),
      ...group,
    ],
  ];
}
