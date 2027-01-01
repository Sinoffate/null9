import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme/reading.dart';

/// One line that gets a little smaller where it does not fit, and is cut at its end only
/// after that. Large text would otherwise leave little of a name.
class ShrinkingText extends StatelessWidget {
  const ShrinkingText(this.text, {super.key, required this.style});

  final String text;

  /// With a size.
  final TextStyle style;

  static const _least = 0.65;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      final full = scaler.scale(style.fontSize!) / style.fontSize!;
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: ReadingScope.spaced(
            context,
            DefaultTextStyle.of(context).style.merge(style),
          ),
        ),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      // A dot less, because letters don't shrink evenly.
      final part = (box.maxWidth - 1) / painter.width;
      painter.dispose();
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: style,
        // Never smaller than without large text.
        textScaler: part >= 1
            ? scaler
            : TextScaler.linear(max(full * max(part, _least), min(1, full))),
      );
    },
  );
}
