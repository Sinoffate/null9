import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';

/// How much of a ring or bar is filled where it stands still.
const _still = 0.75;

bool _isStill(BuildContext context, double? value) =>
    value == null && MediaQuery.disableAnimationsOf(context);

/// A screen reader hears the same as of one that moves, and not [_still] as how far it is.
Widget _unsaid(String? label, Widget child) => Semantics(
  label: label,
  role: SemanticsRole.loadingSpinner,
  child: ExcludeSemantics(child: child),
);

/// A ring for something that takes a moment. Without a [value] it turns, unless nothing may
/// move.
class WaitingRing extends StatelessWidget {
  const WaitingRing({
    super.key,
    this.value,
    this.strokeWidth,
    this.color,
    this.semanticsLabel,
  });

  final double? value;
  final double? strokeWidth;
  final Color? color;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => _isStill(context, value)
      ? _unsaid(
          semanticsLabel,
          CircularProgressIndicator(
            value: _still,
            strokeWidth: strokeWidth,
            color: color,
          ),
        )
      : CircularProgressIndicator(
          value: value,
          strokeWidth: strokeWidth,
          color: color,
          semanticsLabel: semanticsLabel,
        );
}

/// The same as a bar.
class WaitingBar extends StatelessWidget {
  const WaitingBar({
    super.key,
    this.value,
    this.semanticsLabel,
    this.semanticsValue,
  });

  final double? value;
  final String? semanticsLabel;
  final String? semanticsValue;

  @override
  Widget build(BuildContext context) => _isStill(context, value)
      ? _unsaid(semanticsLabel, const LinearProgressIndicator(value: _still))
      : LinearProgressIndicator(
          value: value,
          semanticsLabel: semanticsLabel,
          semanticsValue: semanticsValue,
        );
}
