import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'channel_list.dart' show CountBadge;

/// Switches between the parts of a page or a window.
class PageTab extends StatelessWidget {
  const PageTab({
    super.key,
    required this.text,
    required this.isOpen,
    required this.onTap,
    this.count = 0,
    this.counted,
    this.focusNode,
  });

  final String text;
  final bool isOpen;
  final VoidCallback onTap;

  /// How many things in it wait, and the words for that. Shows nothing for none.
  final int count;
  final String? counted;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      button: true,
      selected: isOpen,
      label: count > 0 ? counted : null,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          focusNode: focusNode,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 3,
                  color: isOpen ? palette.warning : Colors.transparent,
                ),
              ),
            ),
            child: Center(
              widthFactor: 1,
              child: ExcludeSemantics(
                excluding: count > 0 && counted != null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    Text(
                      text,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: isOpen ? FontWeight.bold : null,
                        color: isOpen ? palette.text : palette.muted,
                      ),
                    ),
                    if (count > 0) ExcludeSemantics(child: CountBadge(count)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
