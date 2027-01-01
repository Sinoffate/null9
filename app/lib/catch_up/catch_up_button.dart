import 'package:material_ui/material_ui.dart';

import '../screens/channel_list.dart' show CountBadge;
import '../state/session.dart';
import '../theme/palette.dart';

String catchUpCount(int count) => count > 99 ? '99+ new' : '$count new';

/// What leads to the page in an interface that has only words for it. Null where there is no
/// such page.
String? catchUpText(Session session) => switch (session.catchUp) {
  final it? when it.isKnown =>
    it.count > 0 ? 'Catch up, ${catchUpCount(it.count)}' : 'Catch up',
  _ => null,
};

/// The tray in the top bar.
class CatchUpButton extends StatelessWidget {
  const CatchUpButton({
    super.key,
    required this.count,
    required this.isOpen,
    required this.onPressed,
  });

  final int count;
  final bool isOpen;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      button: true,
      selected: isOpen,
      label: count > 0 ? 'Catch up, ${catchUpCount(count)}' : 'Catch up',
      excludeSemantics: true,
      onTap: onPressed,
      child: Tooltip(
        message: 'Catch up',
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            iconSize: 24,
            iconColor: palette.listText,
            backgroundColor: isOpen ? palette.selection : null,
          ),
          onPressed: onPressed,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              const Icon(Icons.inbox_outlined),
              if (count > 0) CountBadge(count),
            ],
          ),
        ),
      ),
    );
  }
}
