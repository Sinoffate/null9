import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// One of the tabs at the top of the window: a server, or the call of a guest.
class BarTab extends StatelessWidget {
  const BarTab({
    super.key,
    required this.text,
    required this.label,
    required this.onTap,
    this.icon,
    this.isOpen = false,
    this.hasUnread = false,
  });

  final String text;

  /// What a screen reader says.
  final String label;
  final IconData? icon;
  final bool isOpen;
  final bool hasUnread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final corner = palette.corners.topLeft;
    final shape = BorderRadius.only(topLeft: corner, topRight: corner);
    final isStrong = isOpen || hasUnread;
    final colour = isStrong ? palette.listText : palette.listMuted;
    return Semantics(
      button: true,
      selected: isOpen,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: isOpen ? palette.list : Colors.transparent,
        borderRadius: shape,
        child: InkWell(
          borderRadius: shape,
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(
              minHeight: palette.tabHeight,
              maxWidth: 260,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (icon != null) Icon(icon, size: 18, color: colour),
                Flexible(
                  child: Text(
                    text,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      color: colour,
                      fontWeight: isStrong ? FontWeight.bold : null,
                    ),
                  ),
                ),
                if (hasUnread)
                  Icon(Icons.circle, size: 8, color: palette.listAccent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
