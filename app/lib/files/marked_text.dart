import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'shown_text.dart';

/// Where a search found something, in the line.
typedef Found = ({int start, int end, bool isCurrent});

/// The part of [line] from [start] to [end], with its marks and with what a search found.
List<TextSpan> markedSpans(
  Palette palette,
  String line, {
  required int start,
  required int end,
  List<Mark> marks = const [],
  List<Found> found = const [],
}) {
  if (marks.isEmpty && found.isEmpty) {
    return [TextSpan(text: line.substring(start, end))];
  }
  final cuts = {
    start,
    end,
    for (final mark in marks) ...[mark.start, mark.end],
    for (final one in found) ...[one.start, one.end],
  }.where((at) => at >= start && at <= end).toList()..sort();
  return [
    for (var at = 0; at + 1 < cuts.length; at++)
      TextSpan(
        text: line.substring(cuts[at], cuts[at + 1]),
        style: _style(
          palette,
          isMark: marks.any(
            (mark) => mark.start <= cuts[at] && cuts[at] < mark.end,
          ),
          found: found
              .where((one) => one.start <= cuts[at] && cuts[at] < one.end)
              .firstOrNull,
        ),
      ),
  ];
}

TextStyle? _style(Palette palette, {required bool isMark, Found? found}) =>
    !isMark && found == null
    ? null
    : TextStyle(
        color: isMark ? palette.danger : null,
        // Nobody has to tell the colours behind the letters apart.
        decoration: isMark || found!.isCurrent
            ? TextDecoration.underline
            : null,
        decorationStyle: isMark ? TextDecorationStyle.dotted : null,
        backgroundColor: found == null
            ? palette.danger.withValues(alpha: 0.16)
            : palette.warning.withValues(alpha: found.isCurrent ? 0.6 : 0.3),
      );
