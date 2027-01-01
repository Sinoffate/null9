import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'parts.dart';

/// Something in the call panel that the person has to decide about.
class PanelQuestion extends StatelessWidget {
  const PanelQuestion({
    super.key,
    required this.title,
    required this.text,
    required this.buttons,
    this.label,
  });

  /// Two buttons fit beside each other in the narrow panel of a computer with this.
  static const tight = ButtonStyle(
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
  );

  final String title;
  final String text;
  final List<Widget> buttons;

  /// What a screen reader says in place of [title] and [text].
  final String? label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.main,
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Semantics(
            container: true,
            liveRegion: true,
            label: label,
            excludeSemantics: label != null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: palette.text,
                  ),
                ),
                Text(
                  text,
                  style: TextStyle(fontSize: 14, color: palette.muted),
                ),
              ],
            ),
          ),
          if (hasLargeText(context))
            ...buttons
          else
            Row(
              spacing: 8,
              children: [for (final button in buttons) Expanded(child: button)],
            ),
        ],
      ),
    );
  }
}
