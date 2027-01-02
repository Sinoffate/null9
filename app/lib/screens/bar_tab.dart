import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'channel_list.dart' show ActionMenu;
import 'menu_parts.dart';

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
    this.menu = const [],
    this.menuButton,
  });

  final String text;

  /// What a screen reader says.
  final String label;
  final IconData? icon;
  final bool isOpen;
  final bool hasUnread;
  final VoidCallback onTap;

  /// Behind a right click, a long press or the menu key.
  final List<List<MenuAction>> menu;

  /// What a button beside the name is called that opens [menu] too. None without it.
  final String? menuButton;

  @override
  Widget build(BuildContext context) {
    if (menu.every((group) => group.isEmpty)) return _tab(context);
    final withMenu = ActionMenu(
      title: text,
      actions: menu,
      hasKeys: true,
      builder: _tab,
    );
    final menuButton = this.menuButton;
    if (menuButton == null) return withMenu;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        withMenu,
        Builder(
          builder: (context) => IconButton(
            tooltip: menuButton,
            color: context.palette.listMuted,
            onPressed: () => unawaited(withMenu.openAt(context)),
            icon: const Icon(Icons.expand_more),
          ),
        ),
      ],
    );
  }

  Widget _tab(BuildContext context) {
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
      customSemanticsActions: {
        for (final action in menu.expand((group) => group))
          CustomSemanticsAction(label: action.spoken): action.onPressed,
      },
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
