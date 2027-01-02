import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/reading.dart';

/// A few words beside each other, one of which is chosen. Where they don't fit, they go below
/// each other, so that none is broken in two.
class Segments<T extends Object> extends StatelessWidget {
  const Segments({
    super.key,
    required this.value,
    required this.choices,
    required this.onChanged,
    this.fills = false,
    this.stacks = true,
  });

  final T value;
  final Map<T, String> choices;

  /// Null where nothing can be chosen now.
  final ValueChanged<T>? onChanged;

  /// Whether they take the whole width.
  final bool fills;

  /// Whether they may go below each other.
  final bool stacks;

  static const _padding = 8.0;

  bool _fits(BuildContext context, double width) {
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final style = ReadingScope.spaced(
      context,
      Theme.of(context).textTheme.labelLarge!,
    );
    var widest = 0.0;
    for (final word in choices.values) {
      painter
        ..text = TextSpan(text: word, style: style)
        ..layout();
      widest = max(widest, painter.width);
    }
    painter.dispose();
    return (widest + 2 * _padding + 2) * choices.length <= width;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final palette = context.palette;
      final isStacked = stacks && !_fits(context, box.maxWidth);
      return SegmentedButton<T>(
        // Going from one to the other, it would keep filling an endless height.
        key: ValueKey(isStacked),
        direction: isStacked ? Axis.vertical : Axis.horizontal,
        expandedInsets: fills && !isStacked ? EdgeInsets.zero : null,
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          backgroundColor: palette.panel,
          foregroundColor: palette.text,
          selectedBackgroundColor: palette.text,
          selectedForegroundColor: palette.main,
          side: BorderSide(color: palette.muted),
          shape: RoundedRectangleBorder(borderRadius: palette.corners),
          minimumSize: const Size(48, 48),
          padding: isStacked || fills
              ? const EdgeInsets.symmetric(horizontal: _padding, vertical: 6)
              : null,
        ),
        segments: [
          for (final MapEntry(:key, value: text) in choices.entries)
            ButtonSegment(value: key, label: Text(text)),
        ],
        selected: {value},
        onSelectionChanged: switch (onChanged) {
          final onChanged? => (picked) => onChanged(picked.single),
          null => null,
        },
      );
    },
  );
}
