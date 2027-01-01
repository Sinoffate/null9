import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// Switches between the parts of a page or a window.
class PageTab extends StatelessWidget {
  const PageTab({
    super.key,
    required this.text,
    required this.isOpen,
    required this.onTap,
  });

  final String text;
  final bool isOpen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      container: true,
      button: true,
      selected: isOpen,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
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
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: isOpen ? FontWeight.bold : null,
                  color: isOpen ? palette.text : palette.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
